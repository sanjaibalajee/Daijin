-- Daijin places server, part 16: what the first test on real phones needs.
--
--   A  A visit has a revision. A phone that hasn't heard of a delete, or that a
--      visit is for close friends now, can't bring it back to more people,
--      however long ago that was.
--   B  A visit that was already a day old when it was first sent doesn't wait.
--   C  Plans: somebody who left can be asked again, a settled one can be moved,
--      another place is told like another time, and short lines on it.
--   D  That a plan was called off is told also after quiet hours.
--   E  A picture that was reported stays until the report is closed.
--   F  Which version of the agreement somebody said yes to.
--   G  Everything the server holds about the caller, in one answer.
--   H  Files in the bucket that nothing points at.

insert into private.limits (name, value) values
  ('plan_lines_per_day', 200)
on conflict (name) do nothing;

-- ===========================================================================
-- A. A stale phone never widens who sees a visit
-- ===========================================================================
-- Counts how often it was decided who sees the visit. Like `audience` it is in
-- no grant to read: a friend could tell from it that something was changed.
alter table public.visits add column revision integer not null default 1;

-- What is left of a visit once purge_expired() has removed its row: that it was
-- deleted holds as long as the account. A phone that was away for months, or
-- comes from a backup, may still have it and send it. Not kept in `visits`,
-- whose row has more to say (when it was first sent, for whom it was), and
-- where every rule for friends, reports and limits would have to pass it over.
create table private.gone_visits (
  id uuid primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  revision integer not null,
  -- The last change of the row, so that it keeps its turn in what the owner reads.
  gone_at timestamptz not null
);
create index gone_visits_user_idx on private.gone_visits (user_id, gone_at);
alter table private.gone_visits enable row level security;
revoke all on private.gone_visits from public, anon, authenticated;

create function private.visits_revision()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  last integer;
begin
  if tg_op = 'INSERT' then
    -- One that comes back goes on counting.
    delete from private.gone_visits g where g.id = new.id and g.user_id = new.user_id returning g.revision into last;
    new.revision := coalesce(last, 0) + 1;
  elsif new.audience is distinct from old.audience or new.deleted_at is distinct from old.deleted_at then
    new.revision := old.revision + 1;
  else
    new.revision := old.revision;
  end if;
  return new;
end
$$;
-- Triggers run in the order of their names: this one after those that decide
-- what is in `audience` and `deleted_at`.
create trigger visits_revision
before insert or update on public.visits
for each row execute function private.visits_revision();

-- What only the owner of a visit may know of it, for the caller's own.
create function private.my_visit_states(wanted uuid[])
returns table (id uuid, audience text, revision integer)
language sql
stable
security definer
set search_path = ''
as $$
  select v.id, v.audience, v.revision
  from public.visits v
  where v.id = any (wanted) and v.user_id = (select auth.uid())
  union all
  select g.id, null, g.revision
  from private.gone_visits g
  where g.id = any (wanted) and g.user_id = (select auth.uid());
$$;

-- The caller's own visit as it is, held until the call is done, so that two
-- phones are answered one after the other. One whose row was purged is still
-- deleted. No row when there never was one.
create function private.hold_own_visit(p_visit uuid)
returns table (audience text, revision integer, is_deleted boolean)
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.hold(p_visit);
  return query
    select v.audience, v.revision, v.deleted_at is not null
    from public.visits v
    where v.id = p_visit and v.user_id = (select auth.uid())
    for update;
  -- A statement of its own, so that it sees what a purge has just moved.
  if not found then
    return query
      select null::text, g.revision, true
      from private.gone_visits g
      where g.id = p_visit and g.user_id = (select auth.uid());
  end if;
end
$$;

-- As in part 12, and it answers with the visit's revision.
--
--   p_revision  The newest one this phone has read, or null.
--   p_again     The user chose on this phone, just now, to share the visit
--               again or with more people.
--
-- Bringing back a deleted visit, or opening one for close friends to all, takes
-- one of the two. Otherwise: visit_changed, and nothing is changed. That error
-- isn't 40001, which would fit: PostgREST takes it for a passing conflict and
-- repeats the call without end.
drop function public.save_visit(jsonb, text);
create function public.save_visit(p_visit jsonb, p_audience text, p_revision integer default null, p_again boolean default false)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  this uuid := (p_visit ->> 'id')::uuid;
  known record;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if p_audience is null or p_audience not in ('friends', 'close') then
    raise exception 'audience_not_valid' using errcode = '22023';
  end if;
  select * into known from private.hold_own_visit(this);
  if found
    and (known.is_deleted or (known.audience = 'close' and p_audience = 'friends'))
    and p_again is not true
    and p_revision is distinct from known.revision then
    raise exception 'visit_changed' using errcode = 'P0001';
  end if;
  insert into public.visits as v (
    id, user_id, place_id, visited_at, note, photo_path, thumb_path, lat, lng, place_label, deleted_at, audience
  ) values (
    this, me, (p_visit ->> 'place_id')::uuid, (p_visit ->> 'visited_at')::timestamptz, p_visit ->> 'note',
    p_visit ->> 'photo_path', p_visit ->> 'thumb_path', (p_visit ->> 'lat')::double precision, (p_visit ->> 'lng')::double precision,
    p_visit ->> 'place_label', null, p_audience
  )
  on conflict (id) do update set
    place_id = excluded.place_id, visited_at = excluded.visited_at, note = excluded.note, photo_path = excluded.photo_path,
    thumb_path = excluded.thumb_path, lat = excluded.lat, lng = excluded.lng, place_label = excluded.place_label,
    deleted_at = null, audience = p_audience;
  return (select s.revision from private.my_visit_states(array[this]) s);
end
$$;

-- As in part 12, and the caller is told of their own deleted visits for good.
-- Friends are told for thirty days, while there is a row.
create or replace function private.feed_page(cursor_at timestamptz, cursor_id uuid, horizon timestamptz, page_size integer)
returns table (id uuid, changed_at timestamptz, gone boolean)
language plpgsql
stable
security definer
set search_path = ''
set plan_cache_mode = force_custom_plan
as $$
#variable_conflict use_column
declare
  me uuid := auth.uid();
begin
  return query
  with friends as materialized (
    select fr.friend_id, fr.accepted_at, fr.close_at from private.my_circle() fr
  ),
  feed as (
    -- mine, deleted ones as tombstones
    select v.id, v.updated_at as changed_at, (v.deleted_at is not null) as gone
    from public.visits v
    where v.user_id = me
      and greatest(v.updated_at, v.visible_at) >= feed_page.cursor_at
    union all
    -- and those whose row is gone since
    select g.id, g.gone_at, true
    from private.gone_visits g
    where g.user_id = me and g.gone_at >= feed_page.cursor_at
    union all
    -- all of a friend who is new since
    select v.id, greatest(v.updated_at, v.visible_at, fr.accepted_at, case when v.audience = 'close' then fr.close_at end), false
    from friends fr
    join public.visits v on v.user_id = fr.friend_id
    where fr.accepted_at >= feed_page.cursor_at
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
      and (v.audience = 'friends' or fr.close_at is not null)
    union all
    -- all that is for close friends, of one who put me on the list since
    select v.id, greatest(v.updated_at, v.visible_at, fr.close_at), false
    from friends fr
    join public.visits v on v.user_id = fr.friend_id
    where fr.accepted_at < feed_page.cursor_at
      and fr.close_at >= feed_page.cursor_at
      and v.audience = 'close'
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
    union all
    -- of the others, what changed or became visible since
    select v.id, greatest(v.updated_at, v.visible_at), false
    from friends fr
    join public.visits v on v.user_id = fr.friend_id
    where fr.accepted_at < feed_page.cursor_at
      and greatest(v.updated_at, v.visible_at) >= feed_page.cursor_at
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
      and (v.audience = 'friends' or fr.close_at < feed_page.cursor_at)
    union all
    -- friends' deleted or hidden, and what was taken back from me
    select t.id, t.changed_at, true
    from private.friend_tombstones(feed_page.cursor_at) t
  )
  select fe.id, fe.changed_at, fe.gone
  from feed fe
  where (fe.changed_at, fe.id) > (feed_page.cursor_at, feed_page.cursor_id)
    and fe.changed_at <= feed_page.horizon
  order by fe.changed_at, fe.id
  limit feed_page.page_size;
end
$$;

-- As in part 12, and the caller's own visits come with their revision, also as
-- tombstones.
create or replace function public.changes_since(p_cursor jsonb default null, p_limit integer default 200)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  cursor_at timestamptz := coalesce((p_cursor ->> 'at')::timestamptz, '-infinity'::timestamptz);
  cursor_id uuid := coalesce((p_cursor ->> 'id')::uuid, '00000000-0000-0000-0000-000000000000'::uuid);
  horizon timestamptz := clock_timestamp() - interval '2 seconds';
  page_size integer := least(greatest(coalesce(p_limit, 200), 1), 500);
  answer jsonb;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;

  with page as materialized (
    select fp.id, fp.changed_at, fp.gone
    from private.feed_page(cursor_at, cursor_id, horizon, page_size) fp
  ),
  live as (
    select v.id, v.user_id, v.place_id, v.visited_at, v.visible_at, v.note, v.photo_path, v.thumb_path, v.lat, v.lng,
      v.place_label, v.updated_at, v.hidden_at, pg.changed_at
    from page pg
    join public.visits v on v.id = pg.id
    where not pg.gone
  ),
  seen_reactions as (
    select r.visit_id, r.user_id, r.kind, r.created_at
    from public.reactions r
    where r.visit_id in (select l.id from live l)
  ),
  -- Mine alone. A friend's visit says nothing about who else sees it.
  mine as (
    select s.id, s.audience, s.revision from private.my_visit_states(array(select pg.id from page pg)) s
  ),
  people as (
    select me as id
    union
    select case when f.user_a = me then f.user_b else f.user_a end
    from public.friendships f
    where f.user_a = me or f.user_b = me
  )
  select jsonb_build_object(
    'visits', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', l.id,
          'user_id', l.user_id,
          'place_id', l.place_id,
          'visited_at', l.visited_at,
          'visible_at', l.visible_at,
          'note', l.note,
          'photo_path', l.photo_path,
          'thumb_path', l.thumb_path,
          'lat', l.lat,
          'lng', l.lng,
          'place_label', l.place_label,
          'updated_at', l.updated_at,
          'hidden', l.hidden_at is not null,
          'reactions', coalesce((
            select jsonb_agg(
              jsonb_build_object('user_id', sr.user_id, 'kind', sr.kind, 'created_at', sr.created_at)
              order by sr.created_at, sr.user_id
            )
            from seen_reactions sr
            where sr.visit_id = l.id
          ), '[]'::jsonb)
        )
        || coalesce((
          select jsonb_build_object('audience', m.audience, 'revision', m.revision) from mine m where m.id = l.id
        ), '{}'::jsonb)
        order by l.changed_at, l.id
      )
      from live l
    ), '[]'::jsonb),
    'tombstones', coalesce((
      select jsonb_agg(
        jsonb_build_object('id', pg.id)
        || coalesce((select jsonb_build_object('revision', m.revision) from mine m where m.id = pg.id), '{}'::jsonb)
        order by pg.changed_at, pg.id
      )
      from page pg
      where pg.gone
    ), '[]'::jsonb),
    'places', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', pl.id,
          'provider', pl.provider,
          'provider_place_id', pl.provider_place_id,
          'name', pl.name,
          'lat', pl.lat,
          'lng', pl.lng,
          'city', pl.city,
          'category', pl.category
        )
        order by pl.id
      )
      from public.places pl
      where pl.id in (select l.place_id from live l)
    ), '[]'::jsonb),
    'profiles', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', pr.id,
          'handle', pr.handle,
          'display_name', pr.display_name,
          'avatar_path', pr.avatar_path,
          'about', pr.about
        )
        order by pr.id
      )
      from private.cards_for(array(select pe.id from people pe)) pr
    ), '[]'::jsonb),
    'friendships', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'user_id', case when f.user_a = me then f.user_b else f.user_a end,
          'status', f.status,
          'requested_by_me', f.requested_by = me,
          'created_at', f.created_at,
          'accepted_at', f.accepted_at
        )
        order by f.created_at, f.user_a, f.user_b
      )
      from public.friendships f
      where f.user_a = me or f.user_b = me
    ), '[]'::jsonb),
    'close_friends', (select coalesce(jsonb_agg(c.id order by c.id), '[]'::jsonb) from private.my_close_friends() c),
    'next_cursor', coalesce(
      (
        select jsonb_build_object('at', pg.changed_at, 'id', pg.id)
        from page pg
        order by pg.changed_at desc, pg.id desc
        limit 1
      ),
      p_cursor
    ),
    'has_more', (select count(*) from page) = page_size,
    -- To the suspended person alone: their app says so, instead of an empty page.
    'suspended', private.is_suspended(),
    'server_time', clock_timestamp()
  )
  into answer;

  return answer;
end
$$;
drop function private.my_close_visits(uuid[]);

-- ===========================================================================
-- B. Old visits don't wait
-- ===========================================================================
-- The two hours keep where somebody is now to themselves. A visit that was over
-- for a day when the server first heard of it says nothing of that.

create or replace function private.visits_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  moment timestamptz := clock_timestamp();
  spot text;
  gone_of uuid;
begin
  if tg_op = 'INSERT' then
    select g.user_id into gone_of from private.gone_visits g where g.id = new.id;
    -- As if its row were still there.
    if gone_of <> new.user_id then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
  end if;
  if tg_op = 'UPDATE' then
    if new.id <> old.id or new.user_id <> old.user_id then
      raise exception 'visit_owner_is_fixed' using errcode = '23514';
    end if;
    new.created_at := old.created_at;
    new.photo_changed_at := old.photo_changed_at;
  end if;

  -- G. A deleted visit is blanked at once: no place, no note, no paths, no
  -- coordinate, and no time but that of the delete. visible_at keeps the one
  -- thing sync needs: whether friends could ever have read it (then they are
  -- sent a tombstone) or not (then they never hear of it).
  if new.deleted_at is not null then
    if tg_op = 'UPDATE' and old.deleted_at is not null then
      new.deleted_at := old.deleted_at;
      new.visited_at := old.visited_at;
      new.visible_at := old.visible_at;
    else
      new.deleted_at := moment;
      new.visited_at := moment;
      new.visible_at := case
        when tg_op = 'UPDATE' and old.visible_at <= moment then moment
        else 'infinity'::timestamptz
      end;
    end if;
    new.place_id := null;
    new.note := null;
    new.photo_path := null;
    new.thumb_path := null;
    new.lat := null;
    new.lng := null;
    new.place_label := null;
    new.updated_at := moment;
    return new;
  end if;

  new.note := nullif(btrim(new.note), '');
  new.place_label := nullif(btrim(regexp_replace(coalesce(new.place_label, ''), '\s+', ' ', 'g')), '');

  -- Past visits only. A phone whose clock runs ahead means now.
  if new.visited_at > now() + interval '1 day' then
    raise exception 'visited_at_in_future' using errcode = '23514';
  end if;
  new.visited_at := least(new.visited_at, now());

  -- B. A coordinate and a label belong to a visit at an Apple place, where the
  -- shared row has neither. Anywhere else they are dropped.
  select p.provider into spot from public.places p where p.id = new.place_id;
  if spot is distinct from 'apple' then
    new.lat := null;
    new.lng := null;
    new.place_label := null;
  end if;

  -- D. Friends see a visit two hours after the latest of: when it happened,
  -- when the server first had it, and when its photo last changed. One that was
  -- more than a day old when it was first sent is there at once. Only then:
  -- another date later on doesn't open a visit that waits.
  if tg_op = 'INSERT' then
    new.visible_at := case
      -- One that was deleted and comes back waits, however old.
      when gone_of is null and new.visited_at < new.created_at - interval '24 hours' then new.created_at
      else greatest(new.visited_at, new.created_at, new.photo_changed_at) + interval '2 hours'
    end;
  elsif old.deleted_at is not null
    or new.photo_path is distinct from old.photo_path
    or new.thumb_path is distinct from old.thumb_path then
    new.photo_changed_at := moment;
    new.visible_at := greatest(new.visited_at, new.created_at, new.photo_changed_at) + interval '2 hours';
  elsif new.visited_at is not distinct from old.visited_at then
    new.visible_at := old.visible_at;
  elsif old.visible_at <= moment then
    -- Friends have it already. It goes only if it is said to be from just now.
    new.visible_at := greatest(old.visible_at, new.visited_at + interval '2 hours');
  else
    new.visible_at := greatest(new.visited_at, new.created_at, new.photo_changed_at) + interval '2 hours';
  end if;

  if tg_op = 'INSERT' or new.note is distinct from old.note then
    if private.has_banned_word(new.note, 'text') then
      raise exception 'note_not_allowed' using errcode = '23514';
    end if;
  end if;
  if tg_op = 'INSERT' or new.place_label is distinct from old.place_label then
    if private.has_banned_word(new.place_label, 'text') then
      raise exception 'name_not_allowed' using errcode = '23514';
    end if;
  end if;

  new.updated_at := moment;
  return new;
end
$$;

-- As in part 12. The file of a visit that didn't wait doesn't either, unless it
-- was put there after the visit.
create or replace function private.can_read_object(object_name text, stored_at timestamptz)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and (
      (
        exists (
          select 1
          from public.visits v
          where (v.photo_path = object_name or v.thumb_path = object_name)
            and v.user_id::text = split_part(object_name, '/', 1)
            and private.visit_readable(v.user_id, v.audience, v.visible_at, v.hidden_at, v.deleted_at)
            and (
              stored_at <= statement_timestamp() - interval '2 hours'
              -- One that didn't have to wait, with the file it came with.
              or (v.visible_at < v.created_at + interval '2 hours' and stored_at <= v.visible_at)
            )
        )
      )
      or exists (
        select 1
        from public.profiles p
        where p.avatar_path = object_name
          and p.id::text = split_part(object_name, '/', 1)
          and not private.blocked_between((select auth.uid()), p.id)
      )
    );
$$;

-- ===========================================================================
-- C. Plans
-- ===========================================================================
-- Short lines for everybody on the plan ("running late"). They go with it.
create table public.plan_lines (
  id uuid primary key,
  plan_id uuid not null references public.plans (id) on delete cascade,
  author_id uuid not null references public.profiles (id) on delete cascade,
  text text not null check (char_length(text) between 1 and 200),
  created_at timestamptz not null default clock_timestamp()
);
create index plan_lines_plan_idx on public.plan_lines (plan_id, created_at);
create index plan_lines_author_idx on public.plan_lines (author_id);
alter table public.plan_lines enable row level security;
-- The functions are the only door.
revoke all on public.plan_lines from public, anon, authenticated;
grant all on public.plan_lines to service_role;
create trigger a_refuse_suspended before insert or update or delete on public.plan_lines
for each statement execute function private.refuse_suspended();

create function public.say_in_plan(p_plan uuid, p_id uuid, p_text text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  known uuid;
  plan public.plans%rowtype;
begin
  perform private.hold(p_id);
  select l.author_id into known from public.plan_lines l where l.id = p_id;
  if found then
    if known <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    return;
  end if;
  if private.has_banned_word(p_text, 'text') then
    raise exception 'note_not_allowed' using errcode = '23514';
  end if;
  -- Held, so that a plan being removed takes this line along.
  select p.* into plan from public.plans p where p.id = p_plan for share;
  if not found or not private.can_see(plan.owner_id)
    or not exists (select 1 from public.plan_people x where x.plan_id = p_plan and x.user_id = me and x.left_at is null) then
    raise exception 'plan_not_found' using errcode = 'P0002';
  end if;
  -- As long as together() shows it. Also when it was called off: "next week then".
  if plan.starts_at <= now() - interval '1 day' then
    raise exception 'plan_closed' using errcode = '22023';
  end if;
  perform private.spend('plan_lines');
  insert into public.plan_lines (id, plan_id, author_id, text) values (p_id, p_plan, me, private.clean_line(p_text, 200));
end
$$;

-- Taken back by whoever said it.
create function public.remove_plan_line(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
begin
  delete from public.plan_lines l where l.id = p_id and l.author_id = me;
end
$$;

-- Those of `people` who had left are on the plan again: asked now, not answered.
create function private.ask_again(p_plan uuid, people uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.plan_people x
  set left_at = null, answer = null, answered_at = null, asked_at = clock_timestamp()
  where x.plan_id = p_plan and x.user_id = any (people) and x.left_at is not null;
  if found then
    perform private.spend('plan_notices');
  end if;
end
$$;

-- As in part 10, with these changes:
--
--   * Another place asks the others again, as another time does. Leaving one out
--     while the plan is open doesn't.
--   * A settled plan with another time or other places is open again, and
--     everybody but the maker is asked again.
--   * p_again: people who had left and whom the maker asks once more. Without
--     it an older copy of the plan never puts them back.
drop function public.save_plan(uuid, timestamptz, jsonb, uuid[]);
create function public.save_plan(p_plan uuid, p_starts_at timestamptz, p_options jsonb, p_people uuid[], p_again uuid[] default '{}')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  asked uuid[] := array(select distinct x from unnest(p_people || p_again) x where x is not null and x <> me);
  friends uuid[];
  ids uuid[];
  spots uuid[];
  spots_before uuid[];
  existing public.plans%rowtype;
  is_new boolean;
  is_same boolean;
  is_moved boolean := false;
  asks_again boolean := false;
  before jsonb;
  after jsonb;
  item record;
  spot record;
begin
  perform private.hold(p_plan);
  if p_starts_at is null or p_options is null or jsonb_typeof(p_options) <> 'array'
    or jsonb_array_length(p_options) not between 1 and 3 then
    raise exception 'plan_not_valid' using errcode = '22023';
  end if;
  ids := array(select (o.value ->> 'id')::uuid from jsonb_array_elements(p_options) with ordinality o (value, n) order by o.n);
  spots := array(select (o.value ->> 'place_id')::uuid from jsonb_array_elements(p_options) with ordinality o (value, n) order by o.n);
  if array_position(ids, null) is not null or (select count(distinct x) from unnest(ids) x) <> cardinality(ids) then
    raise exception 'plan_not_valid' using errcode = '22023';
  end if;
  if cardinality(asked) not between 1 and 11 then
    raise exception 'plan_people' using errcode = '22023';
  end if;

  select * into existing from public.plans p where p.id = p_plan for update;
  is_new := not found;
  if not is_new then
    if existing.owner_id <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    is_same := existing.starts_at = p_starts_at
      and ids = array(select o.id from public.plan_options o where o.plan_id = p_plan order by o.position)
      and spots = array(select o.place_id from public.plan_options o where o.plan_id = p_plan order by o.position);
    -- Sent again after its answer was lost, and settled or begun meanwhile. Or
    -- only to ask one more friend, to take one off, or to ask somebody again.
    if is_same and (existing.status <> 'open' or existing.starts_at <= now()) then
      if existing.status = 'settled' and existing.starts_at > now() then
        friends := private.friends_among(asked);
        if cardinality(friends) = 0 then
          raise exception 'friend_not_found' using errcode = 'P0002';
        end if;
        -- As on an open plan: who isn't named any more is taken off, which
        -- leaves no more than the eleven of `asked`.
        delete from public.plan_people p
        where p.plan_id = p_plan and p.user_id <> me and p.left_at is null and p.user_id <> all (friends);
        -- A friend who was never asked is asked now. Who left has a row, and
        -- stays away. By the running clock: still_so() wants it later than the settling.
        insert into public.plan_people (plan_id, user_id, asked_at)
        select p_plan, x, clock_timestamp() from unnest(friends) x
        on conflict on constraint plan_people_pkey do nothing;
        perform private.ask_again(p_plan, private.friends_among(p_again));
      end if;
      return;
    end if;
    if existing.status = 'cancelled' then
      raise exception 'plan_closed' using errcode = '22023';
    end if;
  end if;
  if p_starts_at <= now() or p_starts_at > now() + interval '90 days' then
    raise exception 'plan_time' using errcode = '22023';
  end if;
  if exists (select 1 from public.plan_options o where o.id = any (ids) and o.plan_id <> p_plan) then
    raise exception 'plan_not_valid' using errcode = '22023';
  end if;
  friends := private.friends_among(asked);
  if cardinality(friends) = 0 then
    raise exception 'friend_not_found' using errcode = 'P0002';
  end if;

  if is_new then
    perform private.spend('plans');
    insert into public.plans (id, owner_id, starts_at) values (p_plan, me, p_starts_at);
    insert into public.plan_people (plan_id, user_id, answer, answered_at) values (p_plan, me, 'in', now());
  end if;
  spots_before := array(select o.place_id from public.plan_options o where o.plan_id = p_plan);
  if not is_new then
    is_moved := existing.starts_at <> p_starts_at;
    asks_again := is_moved or existing.status = 'settled' or not spots <@ spots_before;
  end if;

  select jsonb_agg(to_jsonb(o) order by o.position) into before from public.plan_options o where o.plan_id = p_plan;
  delete from public.plan_options o where o.plan_id = p_plan and o.id <> all (ids);
  for item in select o.value, o.n from jsonb_array_elements(p_options) with ordinality o (value, n) loop
    select * into spot from private.clean_spot(
      (item.value ->> 'place_id')::uuid, item.value ->> 'place_label',
      (item.value ->> 'lat')::double precision, (item.value ->> 'lng')::double precision
    );
    insert into public.plan_options as o (id, plan_id, position, place_id, place_label, lat, lng)
    values ((item.value ->> 'id')::uuid, p_plan, item.n - 1, spot.place_id, spot.place_label, spot.lat, spot.lng)
    on conflict on constraint plan_options_pkey do update
      set position = excluded.position, place_id = excluded.place_id, place_label = excluded.place_label, lat = excluded.lat, lng = excluded.lng;
  end loop;
  select jsonb_agg(to_jsonb(o) order by o.position) into after from public.plan_options o where o.plan_id = p_plan;

  delete from public.plan_people p
  where p.plan_id = p_plan and p.user_id <> me and p.left_at is null and p.user_id <> all (friends);
  if asks_again then
    delete from public.plan_votes v where v.plan_id = p_plan and v.user_id <> me;
    update public.plan_people p
    set answer = null, answered_at = null, asked_at = clock_timestamp()
    where p.plan_id = p_plan and p.user_id <> me and p.left_at is null;
    -- Another time is counted where it is written.
    if found and not is_moved then
      perform private.spend('plan_notices');
    end if;
  end if;
  insert into public.plan_people (plan_id, user_id)
  select p_plan, x from unnest(friends) x
  on conflict on constraint plan_people_pkey do nothing;
  perform private.ask_again(p_plan, array(select x from unnest(friends) x where x = any (p_again)));

  if not is_new and (asks_again or before is distinct from after) then
    update public.plans p
    set starts_at = p_starts_at, status = 'open', settled_option_id = null, updated_at = clock_timestamp()
    where p.id = p_plan;
  end if;
end
$$;

-- As in part 13. A plan can be settled a second time now, and that is news too.
create or replace function private.tell_plan()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.tell(x.user_id, new.owner_id, 'plan_' || new.status, new.id, again => true)
  from public.plan_people x
  where x.plan_id = new.id and x.left_at is null;
  return null;
end
$$;

-- A new line is told to everybody on the plan. Several of one person are one
-- notice, of the newest.
create function private.tell_plan_line()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.tell(x.user_id, new.author_id, 'plan_line', new.plan_id, again => true, line => new.id)
  from public.plan_people x
  where x.plan_id = new.plan_id and x.left_at is null;
  return null;
end
$$;
create trigger tell_plan_line after insert on public.plan_lines
for each row execute function private.tell_plan_line();

alter table private.push_outbox drop constraint push_outbox_kind_check;
alter table private.push_outbox add constraint push_outbox_kind_check check (kind in (
  'request', 'friend', 'paw', 'want', 'plan_asked', 'plan_in', 'plan_out', 'plan_settled', 'plan_cancelled', 'plan_line',
  'note', 'note_thanked', 'reply', 'visit'
));

-- ===========================================================================
-- C, D. A muted friend's plan
-- ===========================================================================
-- Nothing a muted friend does is told, but that a plan one is on has another
-- time or place, or is off. Otherwise one would go there alone.
alter table private.push_outbox add column is_move boolean not null default false;

-- As in part 13, and marks what is asked of somebody who was on the plan already.
create or replace function private.tell_plan_person()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  maker uuid := (select p.owner_id from public.plans p where p.id = new.plan_id);
  moves boolean := false;
begin
  if tg_op = 'INSERT' or new.asked_at is distinct from old.asked_at then
    perform private.tell(new.user_id, maker, 'plan_asked', new.plan_id, again => true);
    if tg_op = 'UPDATE' then
      -- Who had left is asked afresh.
      moves := old.left_at is null;
    end if;
    update private.push_outbox o set is_move = moves
    where o.reader_id = new.user_id and o.actor_id = maker and o.kind = 'plan_asked' and o.subject = new.plan_id;
  elsif new.answer is not null and new.answer is distinct from old.answer then
    perform private.tell(maker, new.user_id, 'plan_' || new.answer, new.plan_id, again => true);
  end if;
  return null;
end
$$;

-- As in part 13. A kind that is off stays off, also for these two.
drop function private.is_wanted(uuid, text, uuid);
create function private.is_wanted(reader uuid, what text, actor uuid, is_move boolean default false)
returns boolean
language sql
stable
set search_path = ''
as $$
  select not exists (
    select 1 from public.notice_choices c
    where c.user_id = reader and (
      (actor = any (c.silent) and what <> 'plan_cancelled' and not is_move)
      or (private.notice_group(what) = any (c.off) and not (what = 'visit' and actor = any (c.bells)))
    )
  )
$$;

-- As in part 13, with that.
create or replace function public.claim_pushes(p_limit integer default 200)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  answer jsonb;
begin
  -- One at a time: two would each take half of ten paws.
  if not pg_try_advisory_xact_lock(hashtextextended('claim_pushes', 13)) then
    return '[]'::jsonb;
  end if;
  perform private.announce_visits();

  delete from private.push_outbox o
  where o.sent_at < now() - interval '30 days'
    or (o.sent_at is null and (o.created_at < now() - interval '2 days' or o.tries >= 5));
  -- What nobody wants to hear, or has no phone to hear it on.
  delete from private.push_outbox o
  where o.sent_at is null and o.due_at <= clock_timestamp()
    and (
      not exists (select 1 from public.push_tokens p where p.user_id = o.reader_id)
      or not private.is_wanted(o.reader_id, o.kind, o.actor_id, o.is_move)
      or not private.still_so(o)
    );

  with due as (
    -- With one of a kind due, the others of that kind go along.
    select o.reader_id, o.kind
    from private.push_outbox o
    where o.sent_at is null
      and o.due_at <= clock_timestamp()
      and (o.claimed_at is null or o.claimed_at < clock_timestamp() - interval '5 minutes')
    group by o.reader_id, o.kind
    having not private.is_quiet(o.reader_id, clock_timestamp())
    order by min(o.due_at)
    limit least(greatest(coalesce(p_limit, 200), 1), 500)
  ),
  taken as (
    update private.push_outbox o
    set claimed_at = clock_timestamp(), tries = o.tries + 1
    from due d
    where o.reader_id = d.reader_id and o.kind = d.kind and o.sent_at is null
      and (o.claimed_at is null or o.claimed_at < clock_timestamp() - interval '5 minutes')
      and (o.due_at <= clock_timestamp() or (
        private.still_so(o)
        and private.is_wanted(o.reader_id, o.kind, o.actor_id, o.is_move)
      ))
    returning o.*
  ),
  people as (
    select t.reader_id, t.kind, t.actor_id, min(t.created_at) as first_at
    from taken t group by t.reader_id, t.kind, t.actor_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'ids', g.ids,
    'kind', g.kind,
    'count', g.n,
    'people', (select count(*) from people p where p.reader_id = g.reader_id and p.kind = g.kind),
    'names', (
      select jsonb_agg(x.display_name order by x.first_at, x.actor_id)
      from (
        select p.actor_id, p.first_at, pr.display_name
        from people p join public.profiles pr on pr.id = p.actor_id
        where p.reader_id = g.reader_id and p.kind = g.kind
        order by p.first_at, p.actor_id
        limit 3
      ) x
    ),
    'about', case when g.n = 1 then g.about end,
    'tokens', (
      select jsonb_agg(jsonb_build_object('token', p.apns_token, 'environment', p.environment) order by p.device_id)
      from public.push_tokens p where p.user_id = g.reader_id
    )
  )), '[]'::jsonb)
  into answer
  from (
    select t.reader_id, t.kind, count(*) as n, jsonb_agg(t.id order by t.id) as ids,
      min(case t.kind
        when 'request' then 'ask.' || t.subject
        when 'visit' then 'visit.' || t.subject
        when 'friend' then 'friend.' || t.subject
        when 'paw' then 'paw.' || t.subject || '.' || t.actor_id
        when 'want' then 'want.' || t.subject || '.' || t.actor_id
        when 'reply' then 'reply.' || t.line
        when 'note' then 'note.' || t.subject
        when 'note_thanked' then 'note.thanks.' || t.subject
        when 'plan_in' then 'plan.answer.' || t.subject || '.' || t.actor_id || '.in'
        when 'plan_out' then 'plan.answer.' || t.subject || '.' || t.actor_id || '.out'
        else replace(t.kind, '_', '.') || '.' || t.subject
      end) as about
    from taken t
    group by t.reader_id, t.kind
  ) g;
  return answer;
end
$$;

-- ===========================================================================
-- C, D. What is still so, when it is due
-- ===========================================================================
-- As in part 15, with lines on a plan, somebody asked again to a settled plan,
-- and a plan called off, which is told until twelve hours after its time: quiet
-- hours are over by then, and whoever slept through it hears why nobody came.
create or replace function private.still_so(o private.push_outbox)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if o.kind = 'request' then
    return exists (
      select 1 from public.friendships f
      where f.user_a = least(o.reader_id, o.actor_id) and f.user_b = greatest(o.reader_id, o.actor_id)
        and f.status = 'pending' and f.requested_by = o.actor_id
    ) and not exists (select 1 from private.suspended s where s.user_id in (o.reader_id, o.actor_id));
  end if;
  if o.kind = 'plan_line' then
    -- People on a plan needn't be friends with each other, only with its maker.
    return exists (
      select 1
      from public.plan_lines l
      join public.plans p on p.id = l.plan_id
      join public.plan_people x on x.plan_id = p.id and x.user_id = o.reader_id and x.left_at is null
      where l.id = o.line
        and p.status <> 'cancelled'
        -- "Running late" is said when it has begun.
        and p.starts_at > now() - interval '6 hours'
        and (p.owner_id = o.reader_id or private.are_friends(o.reader_id, p.owner_id))
    )
    and not exists (
      select 1 from public.blocks k
      where (k.blocker = o.reader_id and k.blocked = o.actor_id) or (k.blocker = o.actor_id and k.blocked = o.reader_id)
    )
    and not exists (select 1 from private.suspended s where s.user_id in (o.reader_id, o.actor_id))
    and not exists (select 1 from public.reports r where r.reporter = o.reader_id and r.target_type = 'plan_line' and r.target_id = o.line);
  end if;
  if not private.are_friends(o.reader_id, o.actor_id) then
    return false;
  end if;
  return case
    when o.kind = 'friend' then true
    when o.kind in ('paw', 'want') then
      exists (select 1 from public.reactions r where r.visit_id = o.subject and r.user_id = o.actor_id and r.kind = o.kind)
    when o.kind = 'visit' then private.visit_readable_by(o.reader_id, o.subject)
    when o.kind = 'reply' then
      exists (select 1 from public.replies r where r.id = o.line) and private.visit_readable_by(o.reader_id, o.subject)
        and private.visit_readable_by(o.actor_id, o.subject)
    when o.kind = 'note' then
      exists (select 1 from public.left_notes n where n.id = o.subject and n.opened_at is null and n.created_at <= clock_timestamp() - interval '2 hours')
        and not exists (select 1 from public.reports r where r.reporter = o.reader_id and r.target_type = 'note' and r.target_id = o.subject)
    when o.kind = 'note_thanked' then
      exists (select 1 from public.left_notes n where n.id = o.subject and n.thanked_at <= clock_timestamp() - interval '2 hours')
    when o.kind = 'plan_asked' then exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.reader_id
      where p.id = o.subject and p.starts_at > now() and x.answer is null and x.left_at is null
        and (p.status = 'open' or (p.status = 'settled' and x.asked_at > p.updated_at))
    )
    when o.kind in ('plan_in', 'plan_out') then exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.actor_id
      where p.id = o.subject and p.status <> 'cancelled' and p.starts_at > now() and 'plan_' || x.answer = o.kind and x.left_at is null
    )
    else exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.reader_id
      where p.id = o.subject and 'plan_' || p.status = o.kind and x.left_at is null
        and p.starts_at > now() - case when o.kind = 'plan_cancelled' then interval '12 hours' else interval '0' end
    )
  end;
end
$$;

-- As in part 15, and the newest hundred lines on each plan.
create or replace function public.together()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  return jsonb_build_object(
    'plans', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'owner_id', p.owner_id,
          'starts_at', p.starts_at,
          'status', p.status,
          'settled_option_id', p.settled_option_id,
          'updated_at', p.updated_at,
          'options', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'id', o.id, 'place', private.place_json(o.place_id), 'place_label', o.place_label, 'lat', o.lat, 'lng', o.lng
              )
              order by o.position
            )
            from public.plan_options o
            where o.plan_id = p.id
          ), '[]'::jsonb),
          'people', (
            select jsonb_agg(
              jsonb_build_object(
                'profile', private.card_json(x.user_id),
                'answer', x.answer,
                'votes', coalesce((
                  select jsonb_agg(o.id order by o.position)
                  from public.plan_votes w
                  join public.plan_options o on o.id = w.option_id
                  where w.plan_id = p.id and w.user_id = x.user_id
                ), '[]'::jsonb),
                'asked_at', x.asked_at,
                'answered_at', x.answered_at
              )
              order by x.asked_at, x.user_id
            )
            from public.plan_people x
            where x.plan_id = p.id
              and x.left_at is null
              and (x.user_id = me or not private.blocked_between(me, x.user_id))
          ),
          'lines', coalesce((
            select jsonb_agg(
              jsonb_build_object('id', l.id, 'author_id', l.author_id, 'text', l.text, 'at', l.created_at)
              order by l.created_at, l.id
            )
            from (
              select s.id, s.author_id, s.text, s.created_at
              from public.plan_lines s
              where s.plan_id = p.id
                and (s.author_id = me or not private.blocked_between(me, s.author_id))
                and not exists (
                  select 1 from public.reports r where r.reporter = me and r.target_type = 'plan_line' and r.target_id = s.id
                )
              order by s.created_at desc, s.id desc
              limit 100
            ) l
          ), '[]'::jsonb)
        )
        order by p.starts_at, p.id
      )
      from public.plans p
      join public.plan_people mine on mine.plan_id = p.id and mine.user_id = me and mine.left_at is null
      where p.starts_at > now() - interval '1 day'
        and private.can_see(p.owner_id)
    ), '[]'::jsonb),
    -- To the one who blocked, and to nobody else.
    'plans_with_blocked', coalesce((
      select jsonb_agg(p.id order by p.starts_at, p.id)
      from public.plans p
      join public.plan_people mine on mine.plan_id = p.id and mine.user_id = me and mine.left_at is null
      where p.starts_at > now() - interval '1 day'
        and private.can_see(p.owner_id)
        and exists (
          select 1
          from public.plan_people x
          join public.blocks k on k.blocker = me and k.blocked = x.user_id
          where x.plan_id = p.id and x.left_at is null
        )
    ), '[]'::jsonb),
    'notes', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', n.id,
          'author', private.card_json(n.author_id),
          'reader', private.card_json(n.reader_id),
          'place', private.place_json(n.place_id),
          'place_label', n.place_label,
          'lat', n.lat,
          'lng', n.lng,
          'text', case when n.author_id = me or n.opened_at is not null then n.text end,
          'created_at', n.created_at,
          'opened_at', case when n.reader_id = me then n.opened_at end,
          'thanked_at', case when n.reader_id = me or n.thanked_at <= now() - interval '2 hours' then n.thanked_at end
        )
        order by n.created_at, n.id
      )
      from public.left_notes n
      where (n.author_id = me or (n.reader_id = me and n.created_at <= now() - interval '2 hours'))
        and not private.blocked_between(n.author_id, n.reader_id)
        and not exists (
          select 1 from public.reports r where r.reporter = me and r.target_type = 'note' and r.target_id = n.id
        )
    ), '[]'::jsonb),
    'replies', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', r.id, 'visit_id', r.visit_id, 'guest_id', r.guest_id, 'sender_id', r.sender_id, 'text', r.text, 'created_at', r.created_at
        )
        order by r.created_at, r.id
      )
      from (
        select g.* from public.replies g where g.guest_id = me
        union
        select o.* from public.visits w join public.replies o on o.visit_id = w.id where w.user_id = me
      ) r
      join public.visits v on v.id = r.visit_id
      where not private.blocked_between(v.user_id, r.guest_id)
        and private.visit_readable(v.user_id, v.audience, v.visible_at, v.hidden_at, v.deleted_at)
        and not exists (
          select 1 from public.reports x where x.reporter = me and x.target_type = 'reply' and x.target_id = r.id
        )
    ), '[]'::jsonb),
    'favourites', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'user_id', f.user_id, 'position', f.position, 'place', private.place_json(f.place_id),
          'place_label', f.place_label, 'lat', f.lat, 'lng', f.lng
        )
        order by f.user_id, f.position
      )
      from public.favourites f
      where f.user_id = me or f.user_id in (select fr.friend_id from private.my_friends() fr)
    ), '[]'::jsonb),
    'server_time', clock_timestamp()
  );
end
$$;

-- As in part 12, and what each said in a plan the other made.
create or replace function private.remove_between(a uuid, b uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.left_notes n
  where (n.author_id = a and n.reader_id = b) or (n.author_id = b and n.reader_id = a);
  delete from public.replies r
  using public.visits v
  where v.id = r.visit_id
    and ((v.user_id = a and r.guest_id = b) or (v.user_id = b and r.guest_id = a));
  -- Their phones drop everything of the other's, so nothing is left to take back.
  delete from public.close_friends c
  where (c.owner_id = a and c.friend_id = b) or (c.owner_id = b and c.friend_id = a);
  delete from private.taken_back k
  using public.visits v
  where v.id = k.visit_id
    and ((v.user_id = a and k.viewer_id = b) or (v.user_id = b and k.viewer_id = a));
  delete from public.plan_lines l
  using public.plans p
  where p.id = l.plan_id
    and ((p.owner_id = a and l.author_id = b) or (p.owner_id = b and l.author_id = a));
  -- Each one's part in a plan the other made. In a third person's plan both
  -- stay; after a block together() shows neither to the other.
  delete from public.plan_people x
  using public.plans p
  where p.id = x.plan_id
    and ((p.owner_id = a and x.user_id = b) or (p.owner_id = b and x.user_id = a));
end
$$;

-- Reports --------------------------------------------------------------------
alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('visit', 'profile', 'note', 'reply', 'plan_line'));
alter table private.removed_lines drop constraint removed_lines_kind_check;
alter table private.removed_lines add constraint removed_lines_kind_check check (kind in ('note', 'reply', 'plan_line'));

-- A line taken back, once for each who could have read it. Nothing is kept
-- when the plan goes, or its writer's account.
create function private.keep_removed_plan_line()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.removed_lines (line_id, kind, author_id, reader_id, text, written_at)
  select old.id, 'plan_line', old.author_id, x.user_id, old.text, old.created_at
  from public.plan_people x
  where x.plan_id = old.plan_id
    and x.user_id <> old.author_id
    and (x.left_at is null or x.left_at > old.created_at)
    and exists (select 1 from public.plans p where p.id = old.plan_id)
    and exists (select 1 from public.profiles p where p.id = old.author_id);
  return null;
end
$$;
create trigger keep_removed_line after delete on public.plan_lines
for each row execute function private.keep_removed_plan_line();

-- As in part 15, with lines on a plan.
create or replace function private.report_evidence(kind text, target uuid, reader uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select left(case report_evidence.kind
    when 'visit' then (
      select concat_ws(E'\n', coalesce(v.place_label, p.name), v.note, v.photo_path)
      from public.visits v left join public.places p on p.id = v.place_id
      where v.id = target
    )
    when 'profile' then (
      select concat_ws(E'\n', p.handle::text, p.display_name, nullif(p.about, ''), p.avatar_path) from public.profiles p where p.id = target
    ) || coalesce(E'\n\nWritten to whoever reports:\n' || (
      select string_agg(x.text, E'\n' order by x.written_at desc)
      from (
        select l.text, l.written_at from private.removed_lines l where l.author_id = target and l.reader_id = reader
        union all
        select n.text, n.created_at from public.left_notes n
        where n.author_id = target and n.reader_id = reader and n.opened_at is not null
        union all
        select r.text, r.created_at from public.replies r join public.visits v on v.id = r.visit_id
        where r.sender_id = target and reader in (v.user_id, r.guest_id)
        union all
        select l.text, l.created_at from public.plan_lines l join public.plan_people x on x.plan_id = l.plan_id and x.user_id = reader
        where l.author_id = target and (x.left_at is null or x.left_at > l.created_at)
        order by written_at desc
        limit 10
      ) x
    ), '')
    else coalesce(
      (select n.text from public.left_notes n where report_evidence.kind = 'note' and n.id = target),
      (select r.text from public.replies r where report_evidence.kind = 'reply' and r.id = target),
      (select s.text from public.plan_lines s where report_evidence.kind = 'plan_line' and s.id = target),
      (
        select l.text from private.removed_lines l
        where l.line_id = target and l.kind = report_evidence.kind and l.reader_id = reader
        order by l.removed_at desc
        limit 1
      )
    )
  end, 2000);
$$;
create or replace function public.report(target_type text, target_id uuid, reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  clean_reason text := btrim(coalesce(reason, ''));
  owner uuid;
  v public.visits%rowtype;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if char_length(clean_reason) not between 1 and 500 then
    raise exception 'reason_required' using errcode = '22023';
  end if;

  if target_type = 'visit' then
    select * into v from public.visits x where x.id = target_id;
    if not found
      or not private.visit_readable(v.user_id, v.audience, v.visible_at, v.hidden_at, v.deleted_at) then
      raise exception 'target_not_found' using errcode = 'P0002';
    end if;
    owner := v.user_id;
  elsif target_type = 'profile' then
    select p.id into owner from public.profiles p where p.id = target_id;
    if owner is null then
      -- Said the way it is said when somebody is there. Otherwise this would
      -- tell a blocked person that the other hasn't left, but blocked them.
      perform private.spend('reports');
      return;
    end if;
  elsif target_type = 'note' then
    select n.author_id into owner
    from public.left_notes n
    where n.id = target_id
      and me in (n.author_id, n.reader_id)
      and not private.blocked_between(n.author_id, n.reader_id);
  elsif target_type = 'reply' then
    select r.sender_id into owner
    from public.replies r
    join public.visits x on x.id = r.visit_id
    where r.id = target_id
      and me in (x.user_id, r.guest_id)
      and private.visit_readable(x.user_id, x.audience, x.visible_at, x.hidden_at, x.deleted_at)
      and not private.blocked_between(x.user_id, r.guest_id);
  elsif target_type = 'plan_line' then
    -- Also when one of the two has blocked the other since.
    select l.author_id into owner
    from public.plan_lines l
    join public.plan_people x on x.plan_id = l.plan_id and x.user_id = me
    where l.id = target_id
      and (x.left_at is null or x.left_at > l.created_at);
  else
    raise exception 'unknown_target_type' using errcode = '22023';
  end if;
  if owner is null and target_type in ('note', 'reply', 'plan_line') then
    -- Its writer took it back, or a block did. The caller had read it.
    select l.author_id into owner
    from private.removed_lines l
    where l.line_id = target_id and l.kind = target_type and l.reader_id = me
    order by l.removed_at desc
    limit 1;
  end if;
  if owner is null then
    raise exception 'target_not_found' using errcode = 'P0002';
  end if;

  if owner = me then
    raise exception 'cannot_report_self' using errcode = '22023';
  end if;
  perform private.spend('reports');

  insert into public.reports (reporter, target_type, target_id, target_user, reason, evidence)
  values (me, report.target_type, report.target_id, owner, clean_reason, private.report_evidence(report.target_type, report.target_id, me))
  on conflict on constraint reports_once_per_reporter do nothing;
end
$$;

-- ===========================================================================
-- E. Reported pictures stay
-- ===========================================================================
-- Whether an open report is about this file. Only a report about the person
-- whose file it is: otherwise its path, written into some note that is then
-- reported, would keep somebody else's picture. A caller is told of their own
-- files alone.
create function private.is_evidence(object_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.reports r
    where r.status = 'open'
      and r.target_user::text = split_part(object_name, '/', 1)
      and position(object_name in r.evidence) > 0
      and ((select auth.uid()) is null or r.target_user = (select auth.uid()))
  );
$$;
create index reports_open_idx on public.reports (target_user) where status = 'open';

-- The phone isn't told. `sweep` removes the file once the report is closed.
drop policy moments_delete_own on storage.objects;
create policy moments_delete_own on storage.objects
for delete to authenticated
using (
  bucket_id = 'moments'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and not private.is_evidence(name)
);

-- ===========================================================================
-- F. The agreement
-- ===========================================================================
-- Which version of what is shared somebody said yes to. The phone knows the
-- newest and asks again when this is lower. Written by agree() alone.
alter table public.profiles add column consent_version integer not null default 1 check (consent_version between 1 and 10000);

create function public.agree(p_version integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
begin
  if p_version is null or p_version not between 1 and 10000 then
    raise exception 'version_not_valid' using errcode = '22023';
  end if;
  -- Said again, or by a phone with an older Daijin, it changes nothing.
  update public.profiles p
  set consent_version = p_version, consent_at = now()
  where p.id = me and p.consent_version < p_version;
end
$$;

-- ===========================================================================
-- G. A copy of one's own
-- ===========================================================================
-- Whoever the caller is connected to, as they show themselves. Nobody else.
create function private.export_person(person uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('handle', p.handle::text, 'name', p.display_name)
  from public.profiles p
  where p.id = person and private.connected_to(p.id);
$$;

create function private.export_place(place uuid, label text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'name', coalesce(label, p.name), 'city', p.city, 'kind', p.category, 'lat', p.lat, 'lng', p.lng,
    'apple_maps_id', case when p.provider = 'apple' then p.provider_place_id end
  ))
  from public.places p
  where p.id = place and private.place_usable(p.id);
$$;

-- A later part that keeps more adds it here, and to purge_more() below.
create function private.export_more()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$ select '{}'::jsonb $$;

-- All the server holds about the caller, under plain names, for the caller to
-- keep. Of others only what the caller can see now. What is held and not in it
-- is said in `left_out`.
create function public.export_me()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  shared jsonb;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  shared := public.together();
  return jsonb_build_object(
    'made_at', now(),
    'sign_in', (
      select jsonb_build_object(
        'your_id', u.id,
        'since', to_jsonb(u) -> 'created_at',
        'last_sign_in', to_jsonb(u) -> 'last_sign_in_at',
        'email', to_jsonb(u) -> 'email',
        'identifiers', coalesce((
          select jsonb_agg(jsonb_build_object('from', i.provider, 'identifier', i.provider_id) order by i.provider)
          from auth.identities i where i.user_id = me
        ), '[]'::jsonb),
        'apple_key_kept_since', (select a.created_at from public.apple_tokens a where a.user_id = me)
      )
      from auth.users u where u.id = me
    ),
    'suspended_since', (select s.suspended_at from private.suspended s where s.user_id = me),
    'profile', (select to_jsonb(p) from public.profiles p where p.id = me),
    'earlier_handles', coalesce((
      select jsonb_agg(jsonb_build_object('handle', o.handle::text, 'given_up_at', o.released_at) order by o.released_at)
      from private.old_handles o where o.user_id = me
    ), '[]'::jsonb),
    'visits', coalesce((
      select jsonb_agg(
        (to_jsonb(v) - 'user_id' - 'place_id' - 'was_visible') || jsonb_build_object(
          'place', private.export_place(v.place_id, v.place_label),
          'reactions', coalesce((
            select jsonb_agg(jsonb_build_object('from', private.export_person(r.user_id), 'kind', r.kind, 'at', r.created_at) order by r.created_at)
            from public.reactions r where r.visit_id = v.id and not private.blocked_between(me, r.user_id)
          ), '[]'::jsonb)
        )
        order by v.visited_at, v.id
      )
      from public.visits v where v.user_id = me
    ), '[]'::jsonb),
    -- Of more than thirty days ago. There is nothing else left of them.
    'visits_deleted_before', coalesce((
      select jsonb_agg(jsonb_build_object('id', g.id, 'deleted_at', g.gone_at, 'revision', g.revision) order by g.gone_at, g.id)
      from private.gone_visits g where g.user_id = me
    ), '[]'::jsonb),
    'pictures', coalesce((
      select jsonb_agg(jsonb_build_object('path', o.name, 'since', o.created_at) order by o.name)
      from storage.objects o where o.bucket_id = 'moments' and o.name like me::text || '/%'
    ), '[]'::jsonb),
    'places_you_added', coalesce((
      select jsonb_agg(private.export_place(p.id, null) || jsonb_build_object('added_at', p.created_at) order by p.created_at, p.id)
      from public.places p where p.created_by = me
    ), '[]'::jsonb),
    'places_you_saved', coalesce((
      select jsonb_agg(jsonb_build_object('place', private.export_place(s.place_id, null), 'note', s.note, 'at', s.created_at) order by s.created_at, s.place_id)
      from public.saved_places s where s.user_id = me
    ), '[]'::jsonb),
    'favourites', coalesce((
      select jsonb_agg(private.export_place(f.place_id, f.place_label) order by f.position)
      from public.favourites f where f.user_id = me
    ), '[]'::jsonb),
    'friends', coalesce((
      select jsonb_agg(
        private.export_person(case when f.user_a = me then f.user_b else f.user_a end) || jsonb_build_object(
          'state', f.status, 'asked_by_you', f.requested_by = me, 'asked_at', f.created_at, 'friends_since', f.accepted_at,
          'on_your_close_list_since', (
            select c.added_at from public.close_friends c
            where c.owner_id = me and c.friend_id = case when f.user_a = me then f.user_b else f.user_a end
          )
        )
        order by f.created_at, f.user_a, f.user_b
      )
      from public.friendships f
      where me in (f.user_a, f.user_b) and not private.blocked_between(f.user_a, f.user_b)
    ), '[]'::jsonb),
    -- Without whom, where they can't be seen: they left, or blocked the caller.
    'requests_you_sent', coalesce((
      select jsonb_agg(jsonb_build_object('to', private.export_person(k.asked), 'at', k.asked_at) order by k.asked_at)
      from private.friend_asks k where k.requester = me
    ), '[]'::jsonb),
    'people_you_blocked', coalesce((
      select jsonb_agg(jsonb_build_object('handle', b.handle, 'name', b.display_name, 'at', b.blocked_at) order by b.blocked_at)
      from public.blocked_profiles() b
    ), '[]'::jsonb),
    'reactions_you_gave', coalesce((
      select jsonb_agg(jsonb_build_object('to', private.export_person(v.user_id), 'kind', r.kind, 'at', r.created_at) order by r.created_at)
      from public.reactions r join public.visits v on v.id = r.visit_id where r.user_id = me
    ), '[]'::jsonb),
    -- As the phone gets them: plans with their lines, notes and replies.
    'plans', shared -> 'plans',
    'notes', shared -> 'notes',
    'replies', shared -> 'replies',
    'answers_to_plans', coalesce((
      select jsonb_agg(jsonb_build_object('answer', x.answer, 'asked_at', x.asked_at, 'answered_at', x.answered_at, 'left_at', x.left_at) order by x.asked_at)
      from public.plan_people x where x.user_id = me
    ), '[]'::jsonb),
    'words_you_wrote', coalesce((
      select jsonb_agg(jsonb_build_object('in', w.kind, 'to', private.export_person(w.reader), 'text', w.text, 'at', w.at, 'taken_back_at', w.gone) order by w.at)
      from (
        select 'note' as kind, n.reader_id as reader, n.text, n.created_at as at, null::timestamptz as gone from public.left_notes n where n.author_id = me
        union all
        select 'reply', case when r.guest_id = me then v.user_id else r.guest_id end, r.text, r.created_at, null
        from public.replies r join public.visits v on v.id = r.visit_id where r.sender_id = me
        union all
        select 'plan', null, l.text, l.created_at, null from public.plan_lines l where l.author_id = me
        union all
        select distinct on (l.line_id, l.removed_at) case l.kind when 'plan_line' then 'plan' else l.kind end,
          case when l.kind <> 'plan_line' then l.reader_id end, l.text, l.written_at, l.removed_at
        from private.removed_lines l where l.author_id = me
      ) w
    ), '[]'::jsonb),
    'reports_you_made', coalesce((
      select jsonb_agg(jsonb_build_object('about_a', r.target_type, 'reason', r.reason, 'at', r.created_at, 'state', r.status) order by r.created_at)
      from public.reports r where r.reporter = me
    ), '[]'::jsonb),
    'notifications', jsonb_build_object(
      'choices', (
        select jsonb_build_object(
          'off', c.off, 'quiet_from_minute', c.quiet_from, 'quiet_to_minute', c.quiet_to, 'time_zone', c.time_zone,
          'always_told_of', array(select e from (select private.export_person(x) as e from unnest(c.bells) x) q where e is not null),
          'muted', array(select e from (select private.export_person(x) as e from unnest(c.silent) x) q where e is not null)
        )
        from public.notice_choices c where c.user_id = me
      ),
      'iphones', coalesce((
        select jsonb_agg(jsonb_build_object('device', p.device_id, 'address', p.apns_token, 'since', p.updated_at) order by p.device_id)
        from public.push_tokens p where p.user_id = me
      ), '[]'::jsonb)
    ),
    'counted_today', coalesce((
      select jsonb_object_agg(c.what, c.n) from private.daily_counts c where c.user_id = me and c.day = (now() at time zone 'utc')::date
    ), '{}'::jsonb),
    'left_out', jsonb_build_array(
      'The key from Apple that signs you out there when you delete your account: it works like a password.',
      'Whether somebody reported you, and what they wrote: it would say who.',
      'The copy of what you reported: it is somebody else''s words or picture.',
      'What somebody else decided and you are not told, such as who has you on a list or has blocked you.',
      'Notices to and from you: who, whom and what kind. They go after 30 days.'
    )
  ) || private.export_more();
end
$$;

-- ===========================================================================
-- H. Files that nothing points at
-- ===========================================================================
-- For the function `sweep`: an upload whose visit never came, a picture whose
-- removal never arrived, one that a closed report had kept. Two days old, so
-- that a visit still on its way finds its picture.
create function public.unused_files(p_limit integer default 500)
returns setof text
language sql
stable
security definer
set search_path = ''
as $$
  select o.name
  from storage.objects o
  where o.bucket_id = 'moments'
    and o.created_at < now() - interval '2 days'
    and not exists (select 1 from public.visits v where v.photo_path = o.name)
    and not exists (select 1 from public.visits v where v.thumb_path = o.name)
    and not exists (select 1 from public.profiles p where p.avatar_path = o.name)
    and not private.is_evidence(o.name)
  order by o.created_at, o.name
  limit least(greatest(coalesce(p_limit, 500), 1), 1000);
$$;

create function private.purge_more()
returns void
language sql
security definer
set search_path = ''
as $$ select $$;

-- As in part 15, with reports about lines on a plan, and a deleted visit leaves
-- its id and its revision.
create or replace function public.purge_expired()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  line timestamptz := now() - make_interval(days => coalesce(private.cap('tombstone_days'), 30));
  visits_removed integer;
  places_removed integer;
begin
  with purged as (
    delete from public.visits v where v.deleted_at < line returning v.id, v.user_id, v.revision, v.updated_at
  )
  insert into private.gone_visits (id, user_id, revision, gone_at)
  select p.id, p.user_id, p.revision, p.updated_at from purged p
  on conflict (id) do update set revision = greatest(excluded.revision, gone_visits.revision), gone_at = excluded.gone_at;
  get diagnostics visits_removed = row_count;

  delete from public.plans p where p.starts_at < now() - interval '1 day';
  -- An open one waits for the owner. It has the words itself.
  delete from public.reports r
  where r.status <> 'open'
    and ((r.target_type = 'visit' and not exists (select 1 from public.visits v where v.id = r.target_id))
      or (r.target_type = 'note' and not exists (select 1 from public.left_notes n where n.id = r.target_id))
      or (r.target_type = 'reply' and not exists (select 1 from public.replies x where x.id = r.target_id))
      or (r.target_type = 'plan_line' and not exists (select 1 from public.plan_lines l where l.id = r.target_id)));

  delete from private.removed_lines l
  where l.removed_at < now() - make_interval(days => coalesce(private.cap('removed_line_days'), 30));
  delete from private.retired_handles h
  where h.released_at < now() - make_interval(days => coalesce(private.cap('handle_hold_days'), 0));

  delete from private.daily_counts c where c.day < (now() at time zone 'utc')::date;
  delete from private.friend_asks k where k.asked_at < now() - interval '90 days';

  perform private.purge_more();
  places_removed := public.purge_orphan_places();
  return jsonb_build_object('visits', visits_removed, 'places', places_removed);
end
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
-- What was replaced above keeps its rights.
revoke all on function
  private.visits_revision(), private.my_visit_states(uuid[]), private.hold_own_visit(uuid), private.ask_again(uuid, uuid[]),
  private.tell_plan_line(), private.is_wanted(uuid, text, uuid, boolean), private.keep_removed_plan_line(), private.is_evidence(text), private.export_person(uuid),
  private.export_place(uuid, text), private.export_more(), private.purge_more(),
  public.save_visit(jsonb, text, integer, boolean), public.save_plan(uuid, timestamptz, jsonb, uuid[], uuid[]),
  public.say_in_plan(uuid, uuid, text), public.remove_plan_line(uuid), public.agree(integer), public.export_me(),
  public.unused_files(integer)
from public, anon, authenticated;
grant execute on function
  -- save_visit(), changes_since() and the rule on files run as the caller. These
  -- three answer about the caller's own.
  private.my_visit_states(uuid[]), private.hold_own_visit(uuid), private.is_evidence(text),
  public.save_visit(jsonb, text, integer, boolean), public.save_plan(uuid, timestamptz, jsonb, uuid[], uuid[]),
  public.say_in_plan(uuid, uuid, text), public.remove_plan_line(uuid), public.agree(integer), public.export_me()
to authenticated;
grant execute on function public.unused_files(integer) to service_role;
