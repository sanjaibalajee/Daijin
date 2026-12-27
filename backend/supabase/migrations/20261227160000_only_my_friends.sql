-- Daijin places server, part 11: start from my friends.
--
-- The same answers as before, found another way. changes_since() and together()
-- asked "may I see this?" of every row on the server: every friendship, every
-- deleted visit, every reply, everybody's favourites. That grows with everyone
-- who uses Daijin. Now they first find who my friends are, once, and read only
-- what belongs to them.
--
-- Who may see what is unchanged: the visits themselves still go through
-- visits_read, and my_friends() is can_see() for all of them together.

-- Finds what changed or became visible since, for one person.
create index visits_user_changed_idx on public.visits (user_id, (greatest(updated_at, visible_at)));
-- Deleted and hidden ones are few.
create index visits_user_gone_idx on public.visits (user_id, updated_at)
  where deleted_at is not null or hidden_at is not null;

-- can_see(), asked once for everybody but me. Answers about the caller alone.
create function private.my_friends()
returns table (friend_id uuid, accepted_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select f.user_b as friend_id, f.accepted_at
    from public.friendships f
    where f.user_a = (select auth.uid()) and f.status = 'accepted'
    union all
    select f.user_a, f.accepted_at
    from public.friendships f
    where f.user_b = (select auth.uid()) and f.status = 'accepted'
  )
  select m.friend_id, m.accepted_at
  from mine m
  where not exists (select 1 from public.blocks k where k.blocker = (select auth.uid()) and k.blocked = m.friend_id)
    and not exists (select 1 from public.blocks k where k.blocker = m.friend_id and k.blocked = (select auth.uid()))
    and not exists (select 1 from private.suspended s where s.user_id = m.friend_id)
    and not exists (select 1 from private.suspended s where s.user_id = (select auth.uid()));
$$;

create or replace function private.friend_tombstones(since timestamptz)
returns table (id uuid, changed_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select v.id, v.updated_at
  from private.my_friends() fr
  join public.visits v on v.user_id = fr.friend_id
  where v.updated_at >= since
    and (v.deleted_at is not null or v.hidden_at is not null)
    and (v.was_visible or v.visible_at <= coalesce(v.deleted_at, v.hidden_at));
$$;

-- One page of what changed for the caller: ids and times, oldest first.
-- plpgsql, so that a first sync and an everyday one are each planned for
-- their own cursor.
create function private.feed_page(cursor_at timestamptz, cursor_id uuid, horizon timestamptz, page_size integer)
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
    select fr.friend_id, fr.accepted_at from private.my_friends() fr
  ),
  feed as (
    -- mine, deleted ones as tombstones
    select v.id, v.updated_at as changed_at, (v.deleted_at is not null) as gone
    from public.visits v
    where v.user_id = me
      and greatest(v.updated_at, v.visible_at) >= feed_page.cursor_at
    union all
    -- all of a friend who is new since
    select v.id, greatest(v.updated_at, v.visible_at, fr.accepted_at), false
    from friends fr
    join public.visits v on v.user_id = fr.friend_id
    where fr.accepted_at >= feed_page.cursor_at
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
    union all
    -- of the others, what changed or became visible since
    select v.id, greatest(v.updated_at, v.visible_at), false
    from friends fr
    join public.visits v on v.user_id = fr.friend_id
    where fr.accepted_at < feed_page.cursor_at
      and greatest(v.updated_at, v.visible_at) >= feed_page.cursor_at
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
    union all
    -- friends' deleted or hidden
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

-- A visit there of mine or of a friend. A busy café has thousands of others'.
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
    where v.place_id = place
      and v.hidden_at is null and v.deleted_at is null and v.visible_at <= statement_timestamp()
      and v.user_id in (select fr.friend_id from private.my_friends() fr)
  );
$$;

-- As in part 7, with the page from feed_page().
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
    select v.*, pg.changed_at
    from page pg
    join public.visits v on v.id = pg.id
    where not pg.gone
  ),
  seen_reactions as (
    select r.visit_id, r.user_id, r.kind, r.created_at
    from public.reactions r
    where r.visit_id in (select l.id from live l)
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
          'avatar_path', pr.avatar_path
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
    'server_time', clock_timestamp()
  )
  into answer;

  return answer;
end
$$;

-- As in part 10, by way of the indexes.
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
        and private.visit_readable(v.user_id, v.visible_at, v.hidden_at, v.deleted_at)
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

revoke all on function
  private.my_friends(), private.feed_page(timestamptz, uuid, timestamptz, integer)
from public, anon, authenticated;
-- changes_since() runs as the caller. Both answer about the caller alone.
grant execute on function
  private.my_friends(), private.feed_page(timestamptz, uuid, timestamptz, integer)
to authenticated;
