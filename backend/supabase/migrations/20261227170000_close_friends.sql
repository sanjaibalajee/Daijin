-- Daijin places server, part 12: a line about oneself, and close friends.
--
-- Everyone may write one line about themselves. It goes wherever their name,
-- handle and picture go.
--
-- And everyone has a private list of close friends. A visit is for all friends
-- or for those on the list ("Only me" never leaves the phone). Nobody but its
-- owner can learn that the list exists or who is on it:
--
--   * a visit someone may not see isn't there for them: no row, no file, no
--     place, no paw, no reply, and no tombstone if they never could read it;
--   * who is taken off the list gets the same tombstones a delete sends, and
--     their paws and replies go the way they go with a delete;
--   * no answer to anyone but the owner says who else sees a visit. That
--     column can't even be selected, or asked about in a filter.

-- ===========================================================================
-- One line about oneself
-- ===========================================================================
alter table public.profiles
  add column about text not null default '',
  add constraint profiles_about_shape check (char_length(about) <= 80);

grant insert (about), update (about) on public.profiles to authenticated;

-- As in part 9, with the line: one line of words, checked like a note.
create or replace function private.profiles_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.handle := lower(new.handle::text);
  if tg_op = 'INSERT' or new.handle::text is distinct from old.handle::text then
    if private.has_banned_word(new.handle::text, 'handle') then
      raise exception 'handle_not_allowed' using errcode = '23514';
    end if;
    if private.handle_is_held(new.handle::text, new.id) then
      raise exception 'handle_taken' using errcode = '23505';
    end if;
  end if;
  if tg_op = 'INSERT' or new.display_name is distinct from old.display_name then
    if private.has_banned_word(new.display_name, 'name') then
      raise exception 'display_name_not_allowed' using errcode = '23514';
    end if;
  end if;
  new.about := btrim(regexp_replace(coalesce(new.about, ''), '\s+', ' ', 'g'));
  if tg_op = 'INSERT' or new.about is distinct from old.about then
    if private.has_banned_word(new.about, 'text') then
      raise exception 'about_not_allowed' using errcode = '23514';
    end if;
  end if;
  if tg_op = 'UPDATE' then
    if new.id <> old.id then
      raise exception 'profile_id_is_fixed' using errcode = '23514';
    end if;
    if new.handle::text is distinct from old.handle::text and private.handle_must_wait(new.id) then
      raise exception 'handle_changed_recently' using errcode = '54000';
    end if;
    new.created_at := old.created_at;
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

-- What others may see of a person is five fields now.
drop function private.cards_for(uuid[]);
create function private.cards_for(wanted uuid[])
returns table (id uuid, handle text, display_name text, avatar_path text, about text)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.handle::text, p.display_name, p.avatar_path, p.about
  from public.profiles p
  where (select auth.uid()) is not null
    and p.id = any (wanted)
    and (p.id = (select auth.uid()) or private.connected_to(p.id));
$$;

create or replace function private.card_json(person uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p.id, 'handle', p.handle::text, 'display_name', p.display_name, 'avatar_path', p.avatar_path, 'about', p.about
  )
  from public.profiles p
  where p.id = person;
$$;

drop function public.find_profiles(text);
create function public.find_profiles(handle_prefix text)
returns table (id uuid, handle text, display_name text, avatar_path text, about text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  wanted text := regexp_replace(lower(coalesce(handle_prefix, '')), '[^a-z0-9_]', '', 'g');
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if char_length(wanted) < 2 then
    return;
  end if;
  perform private.spend('profile_searches');
  return query
    select p.id, p.handle::text, p.display_name, p.avatar_path, p.about
    from public.profiles p
    where p.id <> me
      and p.handle::text like replace(wanted, '_', '\_') || '%'
      and not private.blocked_between(me, p.id)
    order by (p.handle::text = wanted) desc, p.handle::text
    limit 20;
end
$$;

-- ===========================================================================
-- The list, and what a visit is for
-- ===========================================================================
create table public.close_friends (
  owner_id uuid not null references public.profiles (id) on delete cascade,
  friend_id uuid not null references public.profiles (id) on delete cascade,
  -- Being put on the list brings the older visits, as a new friendship does.
  added_at timestamptz not null default clock_timestamp(),
  primary key (owner_id, friend_id),
  constraint close_friends_not_self check (owner_id <> friend_id)
);
create index close_friends_friend_idx on public.close_friends (friend_id);

-- Visits somebody could read and can't any more, though they are still there
-- for others. Their phone is told once, with an ordinary tombstone.
create table private.taken_back (
  viewer_id uuid not null references public.profiles (id) on delete cascade,
  visit_id uuid not null references public.visits (id) on delete cascade,
  at timestamptz not null default clock_timestamp(),
  primary key (viewer_id, visit_id)
);
create index taken_back_visit_idx on private.taken_back (visit_id);
create index taken_back_viewer_idx on private.taken_back (viewer_id, at);

alter table public.close_friends enable row level security;
alter table private.taken_back enable row level security;
-- The functions are the only door.
revoke all on public.close_friends from public, anon, authenticated;
revoke all on private.taken_back from public, anon, authenticated;
grant all on public.close_friends to service_role;

create trigger a_refuse_suspended before insert or update or delete on public.close_friends
for each statement execute function private.refuse_suspended();

alter table public.visits
  add column audience text not null default 'friends',
  add constraint visits_audience_known check (audience in ('friends', 'close'));

-- Every column but `audience` stays readable. That one is written and never
-- read: a friend could otherwise ask for it, or filter by it.
revoke select on public.visits from authenticated;
grant select (
  id, user_id, place_id, visited_at, visible_at, note, photo_path, thumb_path, lat, lng, place_label,
  created_at, updated_at, deleted_at, hidden_at, photo_changed_at, was_visible
) on public.visits to authenticated;
grant insert (audience), update (audience) on public.visits to authenticated;

create function private.visits_audience()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.audience := coalesce(new.audience, 'friends');
  elsif new.audience is null or new.deleted_at is not null then
    -- A deleted visit keeps it: only those who could read it hear that it is gone.
    new.audience := old.audience;
  end if;
  return new;
end
$$;

create trigger visits_audience
before insert or update on public.visits
for each row execute function private.visits_audience();

-- For close friends only from now on. Those who are not on the list and could
-- read it are told that it is gone, and leave nothing on it.
create function private.visits_narrowed()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.taken_back (viewer_id, visit_id)
  select x.id, new.id
  from (
    select case when f.user_a = new.user_id then f.user_b else f.user_a end as id
    from public.friendships f
    where new.user_id in (f.user_a, f.user_b) and f.status = 'accepted'
  ) x
  where (new.was_visible or new.visible_at <= clock_timestamp())
    and not exists (select 1 from public.close_friends c where c.owner_id = new.user_id and c.friend_id = x.id)
  on conflict on constraint taken_back_pkey do update set at = excluded.at;

  delete from public.reactions r
  where r.visit_id = new.id
    and r.user_id <> new.user_id
    and not exists (select 1 from public.close_friends c where c.owner_id = new.user_id and c.friend_id = r.user_id);
  delete from public.replies r
  where r.visit_id = new.id
    and not exists (select 1 from public.close_friends c where c.owner_id = new.user_id and c.friend_id = r.guest_id);
  return null;
end
$$;

create trigger visits_narrowed
after update on public.visits
for each row when (old.audience = 'friends' and new.audience = 'close')
execute function private.visits_narrowed();

-- Puts a friend on the caller's list, or takes them off. Again is fine.
create function public.set_close_friend(p_friend uuid, p_is_close boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  since timestamptz;
begin
  if p_is_close is null then
    raise exception 'answer_not_valid' using errcode = '22023';
  end if;
  if p_is_close then
    if cardinality(private.friends_among(array[p_friend])) = 0 then
      raise exception 'friend_not_found' using errcode = 'P0002';
    end if;
    insert into public.close_friends (owner_id, friend_id) values (me, p_friend)
    on conflict on constraint close_friends_pkey do nothing;
    return;
  end if;

  delete from public.close_friends c
  where c.owner_id = me and c.friend_id = p_friend
  returning c.added_at into since;
  if not found then
    return;
  end if;
  -- What they could read while they were on it. One that went before that, or
  -- has been waiting since before that, they never had.
  insert into private.taken_back (viewer_id, visit_id)
  select p_friend, v.id
  from public.visits v
  where v.user_id = me
    and v.audience = 'close'
    and (v.visible_at <= clock_timestamp() or (v.was_visible and v.visible_at - interval '2 hours' > since))
    and ((v.deleted_at is null and v.hidden_at is null) or v.updated_at >= since)
  on conflict on constraint taken_back_pkey do update set at = excluded.at;

  delete from public.reactions r
  using public.visits v
  where v.id = r.visit_id and v.user_id = me and v.audience = 'close' and r.user_id = p_friend;
  delete from public.replies r
  using public.visits v
  where v.id = r.visit_id and v.user_id = me and v.audience = 'close' and r.guest_id = p_friend;
end
$$;

-- The caller's own list, and which of the caller's own visits are for it.
create function private.my_close_friends()
returns table (id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select c.friend_id from public.close_friends c where c.owner_id = (select auth.uid());
$$;

create function private.my_close_visits(wanted uuid[])
returns table (id uuid)
language sql
stable
security definer
set search_path = ''
as $$
  select v.id
  from public.visits v
  where v.id = any (wanted) and v.user_id = (select auth.uid()) and v.audience = 'close';
$$;

-- A visit of the caller's own, whole, and who it is for. The same as writing
-- the row, by the same rules: an upsert from the phone would have to read
-- `audience`, and nobody can.
create function public.save_visit(p_visit jsonb, p_audience text)
returns void
language plpgsql
set search_path = ''
as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if p_audience is null or p_audience not in ('friends', 'close') then
    raise exception 'audience_not_valid' using errcode = '22023';
  end if;
  insert into public.visits as v (
    id, user_id, place_id, visited_at, note, photo_path, thumb_path, lat, lng, place_label, deleted_at, audience
  ) values (
    (p_visit ->> 'id')::uuid, me, (p_visit ->> 'place_id')::uuid, (p_visit ->> 'visited_at')::timestamptz, p_visit ->> 'note',
    p_visit ->> 'photo_path', p_visit ->> 'thumb_path', (p_visit ->> 'lat')::double precision, (p_visit ->> 'lng')::double precision,
    p_visit ->> 'place_label', null, p_audience
  )
  on conflict (id) do update set
    place_id = excluded.place_id, visited_at = excluded.visited_at, note = excluded.note, photo_path = excluded.photo_path,
    thumb_path = excluded.thumb_path, lat = excluded.lat, lng = excluded.lng, place_label = excluded.place_label,
    deleted_at = null, audience = p_audience;
end
$$;

-- ===========================================================================
-- Who may read a visit
-- ===========================================================================
-- The rule, in one place. The one without an audience is gone, so nothing can
-- ask it by mistake.
create function private.visit_readable(
  owner uuid, audience text, visible_at timestamptz, hidden_at timestamptz, deleted_at timestamptz
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and (
      owner = (select auth.uid())
      or (
        hidden_at is null
        and deleted_at is null
        and visible_at <= statement_timestamp()
        and (
          audience = 'friends'
          or exists (
            select 1 from public.close_friends c
            where c.owner_id = visit_readable.owner and c.friend_id = (select auth.uid())
          )
        )
        and private.can_see(owner)
      )
    );
$$;
-- The rules below run as the caller.
grant execute on function private.visit_readable(uuid, text, timestamptz, timestamptz, timestamptz) to authenticated;

drop policy visits_read on public.visits;
create policy visits_read on public.visits
for select to authenticated
using (private.visit_readable(user_id, audience, visible_at, hidden_at, deleted_at));

-- As in part 7.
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
        coalesce(stored_at, 'infinity'::timestamptz) <= statement_timestamp() - interval '2 hours'
        and exists (
          select 1
          from public.visits v
          where (v.photo_path = object_name or v.thumb_path = object_name)
            and v.user_id::text = split_part(object_name, '/', 1)
            and private.visit_readable(v.user_id, v.audience, v.visible_at, v.hidden_at, v.deleted_at)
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
drop function private.visit_readable(uuid, timestamptz, timestamptz, timestamptz);

-- my_friends(), and since when each has the caller on their list, if they do.
create function private.my_circle()
returns table (friend_id uuid, accepted_at timestamptz, close_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select fr.friend_id, fr.accepted_at, c.added_at
  from private.my_friends() fr
  left join public.close_friends c on c.owner_id = fr.friend_id and c.friend_id = (select auth.uid());
$$;

create or replace function private.place_has_readable_visit(place uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.visits v
    where v.place_id = place and v.user_id = (select auth.uid())
  ) or exists (
    select 1
    from public.visits v
    join private.my_circle() fr on fr.friend_id = v.user_id
    where v.place_id = place
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
      and (v.audience = 'friends' or fr.close_at is not null)
  );
$$;

-- ===========================================================================
-- Sync
-- ===========================================================================
create or replace function private.friend_tombstones(since timestamptz)
returns table (id uuid, changed_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select v.id, v.updated_at
  from private.my_circle() fr
  join public.visits v on v.user_id = fr.friend_id
  where v.updated_at >= since
    and (v.deleted_at is not null or v.hidden_at is not null)
    and (v.was_visible or v.visible_at <= coalesce(v.deleted_at, v.hidden_at))
    -- Nobody else is told: they never had it, or heard when they lost it.
    and (v.audience = 'friends' or fr.close_at is not null)
  union all
  select k.visit_id, k.at
  from private.taken_back k
  join public.visits v on v.id = k.visit_id
  join private.my_circle() fr on fr.friend_id = v.user_id
  where k.viewer_id = (select auth.uid())
    and k.at >= since
    -- Not if it came back to them since.
    and v.audience = 'close' and fr.close_at is null;
$$;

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

-- As in part 11, with who a visit is for (to its owner), the owner's list,
-- everybody's line, and whether the caller is suspended.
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
  close_ones as (
    select c.id from private.my_close_visits(array(select l.id from live l where l.user_id = me)) c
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
        || case when l.user_id = me then jsonb_build_object(
          'audience', case when l.id in (select c.id from close_ones c) then 'close' else 'friends' end
        ) else '{}'::jsonb end
        order by l.changed_at, l.id
      )
      from live l
    ), '[]'::jsonb),
    'tombstones', coalesce((
      select jsonb_agg(jsonb_build_object('id', pg.id) order by pg.changed_at, pg.id)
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

-- As in part 11: a reply is there for whoever can read the visit it is under.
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
          )
        )
        order by p.starts_at, p.id
      )
      from public.plans p
      join public.plan_people mine on mine.plan_id = p.id and mine.user_id = me and mine.left_at is null
      where p.starts_at > now() - interval '1 day'
        and private.can_see(p.owner_id)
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
          'thanked_at', n.thanked_at
        )
        order by n.created_at, n.id
      )
      from public.left_notes n
      where (n.author_id = me or n.reader_id = me)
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
    select p.id into owner
    from public.profiles p
    where p.id = target_id
      and not private.blocked_between(me, p.id);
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
  else
    raise exception 'unknown_target_type' using errcode = '22023';
  end if;
  if owner is null then
    raise exception 'target_not_found' using errcode = 'P0002';
  end if;

  if owner = me then
    raise exception 'cannot_report_self' using errcode = '22023';
  end if;
  perform private.spend('reports');

  insert into public.reports (reporter, target_type, target_id, target_user, reason)
  values (me, report.target_type, report.target_id, owner, clean_reason)
  on conflict on constraint reports_once_per_reporter do nothing;
end
$$;

-- As in part 10. A friend the visit isn't for gets the answer a stranger
-- gets, and the owner can't write to them about it either.
create or replace function public.send_reply(p_reply uuid, p_visit uuid, p_guest uuid, p_text text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  line text;
  known uuid;
  visit public.visits%rowtype;
  on_list boolean;
begin
  perform private.hold(p_reply);
  select r.sender_id into known from public.replies r where r.id = p_reply;
  if found then
    if known <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    return;
  end if;
  line := private.clean_line(p_text, 200);
  -- Held, so that a visit being deleted takes this line along.
  select v.* into visit from public.visits v where v.id = p_visit for share;
  -- Held as well: being taken off the list waits, and then takes this line along.
  perform 1 from public.close_friends c where c.owner_id = visit.user_id and c.friend_id = p_guest for share;
  on_list := found;
  if visit.id is null
    or (visit.audience = 'close' and not on_list)
    or visit.deleted_at is not null
    or visit.hidden_at is not null
    or visit.visible_at > statement_timestamp()
    or p_guest is null
    or p_guest = visit.user_id
    or me not in (visit.user_id, p_guest)
    or cardinality(private.friends_among(array[visit.user_id, p_guest])) = 0 then
    raise exception 'visit_not_found' using errcode = 'P0002';
  end if;
  perform private.spend('replies');
  insert into public.replies (id, visit_id, guest_id, sender_id, text) values (p_reply, p_visit, p_guest, me, line);
end
$$;

-- As in part 10, and the list both ways.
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
  -- Each one's part in a plan the other made. In a third person's plan both
  -- stay; after a block together() shows neither to the other.
  delete from public.plan_people x
  using public.plans p
  where p.id = x.plan_id
    and ((p.owner_id = a and x.user_id = b) or (p.owner_id = b and x.user_id = a));
end
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
revoke all on function
  private.visits_audience(), private.visits_narrowed(), private.my_circle(), private.cards_for(uuid[]),
  private.my_close_friends(), private.my_close_visits(uuid[]),
  private.visit_readable(uuid, text, timestamptz, timestamptz, timestamptz),
  public.find_profiles(text), public.set_close_friend(uuid, boolean), public.save_visit(jsonb, text)
from public, anon, authenticated;
grant execute on function
  private.cards_for(uuid[]), private.my_close_friends(), private.my_close_visits(uuid[]),
  private.visit_readable(uuid, text, timestamptz, timestamptz, timestamptz),
  public.find_profiles(text), public.set_close_friend(uuid, boolean), public.save_visit(jsonb, text)
to authenticated;
