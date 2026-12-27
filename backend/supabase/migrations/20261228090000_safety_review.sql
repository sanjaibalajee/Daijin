-- Daijin places server, part 15: what the review of safety found.
--
--   A  A note waits two hours before its reader hears of it, and so do thanks
--      before the writer does: either would say "they are there now". Who
--      blocked somebody is told when that person is in the same plan.
--   B  The handle of a deleted account is held like one that was changed.
--   C  A report can't be escaped by blocking first or by taking the words back.
--   D  Searching lists fewer people, and says less of them.
--   E  Limits for what had none.
--   F  Sync: a picture taken again is taken back from friends at once, a clock
--      that runs ahead does no harm, an own place can change its kind and spot.
--   G  Ending a friendship forgets that one had asked.
--   H  The daily clean-up, with all of that.

-- Set again, or new. A value here is the one in force.
insert into private.limits (name, value) values
  ('profile_searches_per_day', 100),
  ('visits_per_day', 3000),
  ('reactions_per_day', 500),
  ('blocks_per_day', 200),
  ('saves_per_day', 1000),
  ('plan_notices_per_day', 60),
  ('removed_line_days', 30)
on conflict (name) do update set value = excluded.value;

-- ===========================================================================
-- A. Two hours for notes, and a blocked person in a plan
-- ===========================================================================
create or replace function private.tell_note()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform private.tell(new.reader_id, new.author_id, 'note', new.id, interval '2 hours');
  elsif old.thanked_at is null and new.thanked_at is not null then
    perform private.tell(new.author_id, new.reader_id, 'note_thanked', new.id, interval '2 hours');
  end if;
  return null;
end
$$;

-- As in part 13. A line that is due takes others of its kind along, and must
-- not take a note or thanks whose two hours aren't over.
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
      where p.id = o.subject and p.status = 'open' and p.starts_at > now() and x.answer is null and x.left_at is null
    )
    when o.kind in ('plan_in', 'plan_out') then exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.actor_id
      where p.id = o.subject and p.status <> 'cancelled' and p.starts_at > now() and 'plan_' || x.answer = o.kind and x.left_at is null
    )
    else exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.reader_id
      where p.id = o.subject and 'plan_' || p.status = o.kind and p.starts_at > now() and x.left_at is null
    )
  end;
end
$$;

-- As in part 12, with the two hours, and plans_with_blocked: the plans in which
-- somebody the caller blocked is too. That person is told nothing.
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

-- ===========================================================================
-- B. The handle of a deleted account
-- ===========================================================================
-- A handle and a date, and nothing that says whose it was. So nobody can take
-- it for handle_hold_days, not even the person who had it.
create table private.retired_handles (
  handle text primary key,
  released_at timestamptz not null default now()
);
alter table private.retired_handles enable row level security;
revoke all on private.retired_handles from public, anon, authenticated;
grant select, insert, update, delete on private.retired_handles to service_role;

-- As in part 7, and the handles are held.
create or replace function private.profiles_after_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  held_since timestamptz := now() - make_interval(days => coalesce(private.cap('handle_hold_days'), 0));
begin
  insert into private.retired_handles as h (handle, released_at)
  select lower(old.handle::text), now()
  union all
  select lower(o.handle::text), o.released_at
  from private.old_handles o
  where o.user_id = old.id and o.handle <> old.handle and o.released_at > held_since
  on conflict on constraint retired_handles_pkey do update set released_at = greatest(h.released_at, excluded.released_at);
  delete from public.reports r where r.target_user = old.id;
  update public.reports r set reporter = null where r.reporter = old.id;
  delete from private.daily_counts c where c.user_id = old.id;
  return null;
end
$$;

create or replace function private.handle_is_held(wanted text, me uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.old_handles o
    where o.handle = lower(wanted)::extensions.citext
      and o.user_id <> me
      and o.released_at > now() - make_interval(days => coalesce(private.cap('handle_hold_days'), 0))
  ) or exists (
    select 1 from private.retired_handles r
    where r.handle = lower(wanted)
      and r.released_at > now() - make_interval(days => coalesce(private.cap('handle_hold_days'), 0))
  );
$$;

-- ===========================================================================
-- C. Reports
-- ===========================================================================
-- Notes and replies that were taken back, for removed_line_days, so that they
-- can still be reported. Nobody reads them but the owner. The same identifier
-- can be here twice: a phone may use one again.
create table private.removed_lines (
  id bigint generated always as identity primary key,
  line_id uuid not null,
  kind text not null check (kind in ('note', 'reply')),
  author_id uuid not null references public.profiles (id) on delete cascade,
  reader_id uuid not null references public.profiles (id) on delete cascade,
  text text not null,
  written_at timestamptz not null,
  removed_at timestamptz not null default clock_timestamp()
);
create index removed_lines_author_idx on private.removed_lines (author_id, reader_id);
create index removed_lines_reader_idx on private.removed_lines (reader_id);
create index removed_lines_line_idx on private.removed_lines (line_id);
alter table private.removed_lines enable row level security;
revoke all on private.removed_lines from public, anon, authenticated;
grant select, insert, update, delete on private.removed_lines to service_role;

-- Nothing is kept when one of the two deletes their account: that profile is
-- gone by now.
create function private.keep_removed_line()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  author uuid;
  reader uuid;
begin
  if tg_argv[0] = 'note' then
    author := old.author_id;
    reader := old.reader_id;
  else
    author := old.sender_id;
    reader := case when old.sender_id = old.guest_id
      then (select v.user_id from public.visits v where v.id = old.visit_id) else old.guest_id end;
  end if;
  insert into private.removed_lines (line_id, kind, author_id, reader_id, text, written_at)
  select old.id, tg_argv[0], author, reader, old.text, old.created_at
  where exists (select 1 from public.profiles p where p.id = author)
    and exists (select 1 from public.profiles p where p.id = reader);
  return null;
end
$$;
-- A sealed note was read by nobody.
create trigger keep_removed_line after delete on public.left_notes
for each row when (old.opened_at is not null) execute function private.keep_removed_line('note');
create trigger keep_removed_line after delete on public.replies
for each row execute function private.keep_removed_line('reply');

-- What was reported, as it was then.
alter table public.reports add column evidence text check (char_length(evidence) <= 2000);

create or replace function private.reports_before_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.reporter is not null and new.reporter is null then
    new.reason := '[removed with the reporter''s account]';
    -- It may hold what was written to them.
    new.evidence := null;
  end if;
  return new;
end
$$;

-- For a person: how they show themselves, and the newest lines they wrote to
-- the one who reports, as far as those could be read.
create function private.report_evidence(kind text, target uuid, reader uuid)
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
        order by written_at desc
        limit 10
      ) x
    ), '')
    else coalesce(
      (select n.text from public.left_notes n where report_evidence.kind = 'note' and n.id = target),
      (select r.text from public.replies r where report_evidence.kind = 'reply' and r.id = target),
      (
        select l.text from private.removed_lines l
        where l.line_id = target and l.kind = report_evidence.kind and l.reader_id = reader
        order by l.removed_at desc
        limit 1
      )
    )
  end, 2000);
$$;

-- As in part 12, with a copy of what was reported. A person can be reported
-- after a block, whoever blocked, and a line after it was taken back.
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
  else
    raise exception 'unknown_target_type' using errcode = '22023';
  end if;
  if owner is null and target_type in ('note', 'reply') then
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
-- D. Searching for people
-- ===========================================================================
-- As in part 14: three letters, a profile of one's own, and the line about
-- somebody only to who knows them or typed their whole handle.
create or replace function public.find_profiles(handle_prefix text)
returns table (id uuid, handle text, display_name text, avatar_path text, about text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  wanted text := regexp_replace(lower(coalesce(handle_prefix, '')), '[^a-z0-9_]', '', 'g');
begin
  if char_length(wanted) < 3 then
    return;
  end if;
  perform private.spend('profile_searches');
  return query
    select p.id, p.handle::text, p.display_name, p.avatar_path,
      case when p.handle::text = wanted or private.connected_to(p.id) then p.about else '' end
    from public.profiles p
    where p.id <> me
      and p.handle::text like replace(wanted, '_', '\_') || '%'
      and not private.blocked_between(me, p.id)
      and (p.findable or private.connected_to(p.id))
    order by (p.handle::text = wanted) desc, p.handle::text
    limit 20;
end
$$;

-- ===========================================================================
-- E. Limits that were missing
-- ===========================================================================
-- Nobody is signed in when the owner or a clean-up writes.
create function private.count_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is not null then
    perform private.spend(tg_argv[0]);
  end if;
  return null;
end
$$;

-- After the row, so that writing over one that is there isn't counted, and
-- taking a visit back is never refused.
create trigger z_count after insert on public.visits
for each row execute function private.count_write('visits');
create trigger z_count after insert on public.reactions
for each row execute function private.count_write('reactions');
create trigger z_count after insert on public.blocks
for each row execute function private.count_write('blocks');
create trigger z_count after insert on public.saved_places
for each row execute function private.count_write('saves');

-- What tells others of a plan again and again: another time, another answer,
-- and somebody asked, who may have been taken out just before.
create trigger z_count_move after update of starts_at on public.plans
for each row when (old.starts_at is distinct from new.starts_at) execute function private.count_write('plan_notices');
create trigger z_count_answer after update of answer on public.plan_people
for each row when (new.answer is not null and old.answer is distinct from new.answer)
execute function private.count_write('plan_notices');

create function private.count_asked()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from asked a where a.user_id <> auth.uid()) then
    perform private.spend('plan_notices');
  end if;
  return null;
end
$$;
create trigger z_count_asked after insert on public.plan_people
referencing new table as asked
for each statement execute function private.count_asked();

-- ===========================================================================
-- F. Sync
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
  -- Another picture, or a visit brought back: it waits two hours again, and the
  -- version friends hold goes now. Afterwards it comes to them by itself.
  select v.id, v.updated_at
  from private.my_circle() fr
  join public.visits v on v.user_id = fr.friend_id
  where v.updated_at >= since
    and v.visible_at > statement_timestamp()
    -- Says nothing the line above doesn't, but has an index.
    and greatest(v.updated_at, v.visible_at) > statement_timestamp()
    and v.was_visible and v.deleted_at is null and v.hidden_at is null
    -- Who came later never had it.
    and fr.accepted_at < v.visible_at - interval '2 hours'
    and (v.audience = 'friends' or fr.close_at < v.visible_at - interval '2 hours')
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

create or replace function private.visits_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  moment timestamptz := clock_timestamp();
  spot text;
begin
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
  -- when the server first had it, and when its photo last changed. The phone's
  -- word for when it happened is never enough by itself.
  if tg_op = 'UPDATE' and (
    old.deleted_at is not null
    or new.photo_path is distinct from old.photo_path
    or new.thumb_path is distinct from old.thumb_path
  ) then
    new.photo_changed_at := moment;
  end if;
  new.visible_at := greatest(new.visited_at, new.created_at, new.photo_changed_at) + interval '2 hours';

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

-- As in part 7. An own place found again takes the kind and the spot it is
-- sent with.
create or replace function public.upsert_place(
  p_provider text,
  p_provider_place_id text,
  p_name text,
  p_lat double precision,
  p_lng double precision,
  p_city text default null,
  p_category text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  clean_name text := nullif(btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g')), '');
  clean_city text := nullif(lower(btrim(coalesce(p_city, ''))), '');
  clean_category text := nullif(lower(btrim(coalesce(p_category, ''))), '');
  found_id uuid;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if not exists (select 1 from public.profiles p where p.id = me) then
    raise exception 'profile_required' using errcode = '42501';
  end if;
  if p_provider is null or p_provider not in ('seed', 'apple', 'manual') then
    raise exception 'unknown_provider' using errcode = '22023';
  end if;

  if p_provider = 'manual' then
    if p_provider_place_id is not null then
      raise exception 'manual_place_has_no_provider_id' using errcode = '22023';
    end if;
    if clean_name is null then
      raise exception 'name_required' using errcode = '22023';
    end if;
    if p_lat is null or p_lng is null then
      raise exception 'coordinate_required' using errcode = '22023';
    end if;
    perform private.spend('place_upserts');

    select p.id into found_id
    from public.places p
    where p.provider = 'manual'
      and p.created_by = me
      and lower(p.name) = lower(clean_name)
      and extensions.st_dwithin(
        p.geog,
        extensions.st_point(p_lng, p_lat)::extensions.geography,
        75::double precision
      )
    order by p.created_at
    limit 1;

    if found_id is not null then
      update public.places p
      set lat = p_lat, lng = p_lng, city = coalesce(clean_city, p.city), category = coalesce(clean_category, p.category)
      where p.id = found_id
        and (p.lat, p.lng, p.city, p.category)
          is distinct from (p_lat, p_lng, coalesce(clean_city, p.city), coalesce(clean_category, p.category));
      if found then
        -- A place reaches friends with the visits there.
        update public.visits v
        set updated_at = clock_timestamp()
        where v.user_id = me and v.place_id = found_id and v.deleted_at is null;
      end if;
      return found_id;
    end if;

    insert into public.places (provider, name, lat, lng, city, category, created_by)
    values ('manual', clean_name, p_lat, p_lng, clean_city, clean_category, me)
    returning id into found_id;
    return found_id;
  end if;

  if p_provider_place_id is null or btrim(p_provider_place_id) = '' then
    raise exception 'provider_place_id_required' using errcode = '22023';
  end if;
  if clean_name is not null or p_lat is not null or p_lng is not null or clean_category is not null then
    raise exception 'provider_place_takes_only_its_id' using errcode = '22023';
  end if;

  if p_provider = 'seed' then
    if clean_city is not null then
      raise exception 'provider_place_takes_only_its_id' using errcode = '22023';
    end if;
    select p.id into found_id
    from public.places p
    where p.provider = 'seed'
      and p.provider_place_id = p_provider_place_id;
    if found_id is null then
      raise exception 'place_not_found' using errcode = 'P0002';
    end if;
    return found_id;
  end if;

  -- Every call counts, found or made, so the limit cannot be used to learn
  -- whether somebody has been to a place yet.
  perform private.spend('place_upserts');

  if clean_city is not null and not exists (
    select 1 from public.places p where p.provider = 'seed' and p.city = clean_city
  ) then
    clean_city := null;
  end if;

  insert into public.places (provider, provider_place_id, city)
  values ('apple', p_provider_place_id, clean_city)
  on conflict on constraint places_provider_key do nothing
  returning id into found_id;

  if found_id is null then
    select p.id into found_id
    from public.places p
    where p.provider = 'apple'
      and p.provider_place_id = p_provider_place_id;
  end if;
  return found_id;
end
$$;

-- ===========================================================================
-- G. Ending a friendship
-- ===========================================================================
-- Forgets that the caller asked, when they take back a request or end a
-- friendship. Who said no, or was left, is not asked again so soon.
create or replace function private.forget_ask(other uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from private.friend_asks k
  using public.friendships f
  where k.requester = (select auth.uid())
    and k.asked = forget_ask.other
    and f.user_a = least((select auth.uid()), forget_ask.other)
    and f.user_b = greatest((select auth.uid()), forget_ask.other)
    and (f.status = 'accepted' or f.requested_by = (select auth.uid()));
$$;

-- ===========================================================================
-- H. The daily clean-up
-- ===========================================================================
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
  delete from public.visits v where v.deleted_at < line;
  get diagnostics visits_removed = row_count;

  delete from public.plans p where p.starts_at < now() - interval '1 day';
  -- An open one waits for the owner. It has the words itself.
  delete from public.reports r
  where r.status <> 'open'
    and ((r.target_type = 'visit' and not exists (select 1 from public.visits v where v.id = r.target_id))
      or (r.target_type = 'note' and not exists (select 1 from public.left_notes n where n.id = r.target_id))
      or (r.target_type = 'reply' and not exists (select 1 from public.replies x where x.id = r.target_id)));

  delete from private.removed_lines l
  where l.removed_at < now() - make_interval(days => coalesce(private.cap('removed_line_days'), 30));
  delete from private.retired_handles h
  where h.released_at < now() - make_interval(days => coalesce(private.cap('handle_hold_days'), 0));

  delete from private.daily_counts c where c.day < (now() at time zone 'utc')::date;
  delete from private.friend_asks k where k.asked_at < now() - interval '90 days';

  places_removed := public.purge_orphan_places();
  return jsonb_build_object('visits', visits_removed, 'places', places_removed);
end
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
-- What was replaced above keeps its rights.
revoke all on function
  private.keep_removed_line(), private.report_evidence(text, uuid, uuid), private.count_write(), private.count_asked()
from public, anon, authenticated;
