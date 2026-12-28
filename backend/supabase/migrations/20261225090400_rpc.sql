-- Daijin places server, part 5: the functions the app calls.
--
-- Functions that only need what the caller may already do run as the caller,
-- so the row rules stay the one source of truth. The few that must cross a
-- rule (upsert_place, report, blocked_profiles) are security definer, check
-- auth.uid() themselves and are closed to anon.

-- ---------------------------------------------------------------------------
-- Places
-- ---------------------------------------------------------------------------

-- The only way a place is written. Provider rows are deduplicated by
-- (provider, provider_place_id), first writer wins. A manual place is
-- deduplicated against the caller's own manual places only (same name within
-- 75 m), so one person's private place never shows through another's call.
--
-- For 'apple', send the place identifier, the user's own name for the place
-- and the coordinate of their photo. Never Apple's name, address or category.
create function public.upsert_place(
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
  clean_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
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
  if p_lat is null or p_lng is null then
    raise exception 'coordinate_required' using errcode = '22023';
  end if;

  if p_provider = 'manual' then
    if p_provider_place_id is not null then
      raise exception 'manual_place_has_no_provider_id' using errcode = '22023';
    end if;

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

  insert into public.places (provider, provider_place_id, name, lat, lng, city, category, created_by)
  values (p_provider, p_provider_place_id, clean_name, p_lat, p_lng, clean_city, clean_category, me)
  on conflict (provider, provider_place_id) do nothing
  returning id into found_id;

  if found_id is null then
    select p.id into found_id
    from public.places p
    where p.provider = p_provider
      and p.provider_place_id = p_provider_place_id;
  end if;
  return found_id;
end
$$;

-- After an account is deleted: manual places nobody owns, visits or has saved.
-- Service role only (the delete-account function calls it).
create function public.purge_orphan_places()
returns integer
language plpgsql
set search_path = ''
as $$
declare
  removed integer;
begin
  delete from public.places p
  where p.provider = 'manual'
    and p.created_by is null
    and not exists (select 1 from public.visits v where v.place_id = p.id)
    and not exists (select 1 from public.saved_places s where s.place_id = p.id);
  get diagnostics removed = row_count;
  return removed;
end
$$;

-- ---------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------

-- Handles starting with the given text, at most 20, an exact match first.
-- Runs as the caller: blocked people (either way) are simply not there.
create function public.find_profiles(handle_prefix text)
returns table (id uuid, handle text, display_name text, avatar_path text)
language sql
stable
set search_path = ''
as $$
  with q as (
    select regexp_replace(lower(coalesce(handle_prefix, '')), '[^a-z0-9_]', '', 'g') as wanted
  )
  select p.id, p.handle::text, p.display_name, p.avatar_path
  from public.profiles p, q
  where (select auth.uid()) is not null
    and p.id <> (select auth.uid())
    and char_length(q.wanted) >= 2
    and p.handle::text like replace(q.wanted, '_', '\_') || '%'
  order by (p.handle::text = q.wanted) desc, p.handle::text
  limit 20;
$$;

-- Ask someone to be a friend. If they already asked me, this accepts.
-- Returns 'pending' or 'accepted'.
create function public.request_friend(target uuid)
returns text
language plpgsql
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  a uuid;
  b uuid;
  existing public.friendships%rowtype;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if target is null or target = me then
    raise exception 'cannot_friend_self' using errcode = '22023';
  end if;
  if not exists (select 1 from public.profiles p where p.id = me) then
    raise exception 'profile_required' using errcode = '42501';
  end if;
  -- A blocked profile cannot be read, so it is "not found" like any other.
  if not exists (select 1 from public.profiles p where p.id = target) then
    raise exception 'profile_not_found' using errcode = 'P0002';
  end if;

  a := least(me, target);
  b := greatest(me, target);

  select * into existing
  from public.friendships f
  where f.user_a = a and f.user_b = b;

  if found then
    if existing.status = 'accepted' or existing.requested_by = me then
      return existing.status;
    end if;
    update public.friendships f
    set status = 'accepted'
    where f.user_a = a and f.user_b = b and f.status = 'pending';
    return 'accepted';
  end if;

  insert into public.friendships (user_a, user_b, requested_by)
  values (a, b, me);
  return 'pending';
end
$$;

-- Accept a request that the other person sent. Only the addressee can.
create function public.accept_friend(other uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  changed integer;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  update public.friendships f
  set status = 'accepted'
  where f.user_a = least(me, other)
    and f.user_b = greatest(me, other)
    and f.status = 'pending'
    and f.requested_by = other;
  get diagnostics changed = row_count;
  if changed = 0 then
    raise exception 'request_not_found' using errcode = 'P0002';
  end if;
end
$$;

-- Unfriend, decline or take back a request. True when a row was removed.
create function public.remove_friend(other uuid)
returns boolean
language plpgsql
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  changed integer;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  delete from public.friendships f
  where f.user_a = least(me, other)
    and f.user_b = greatest(me, other);
  get diagnostics changed = row_count;
  return changed > 0;
end
$$;

-- Block someone. The trigger on blocks ends the friendship.
create function public.block_user(target uuid)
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
  if target is null or target = me then
    raise exception 'cannot_block_self' using errcode = '22023';
  end if;
  insert into public.blocks (blocker, blocked)
  values (me, target)
  on conflict (blocker, blocked) do nothing;
end
$$;

create function public.unblock_user(target uuid)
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
  delete from public.blocks k
  where k.blocker = me and k.blocked = target;
end
$$;

-- A blocked profile cannot be read in either direction, so the "Blocked"
-- list needs its own door: only the people I blocked, only what a row shows.
create function public.blocked_profiles()
returns table (id uuid, handle text, display_name text, blocked_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.handle::text, p.display_name, k.created_at
  from public.blocks k
  join public.profiles p on p.id = k.blocked
  where (select auth.uid()) is not null
    and k.blocker = (select auth.uid())
  order by k.created_at desc;
$$;

-- ---------------------------------------------------------------------------
-- Reports
-- ---------------------------------------------------------------------------

-- Report a visit or a profile the caller can see. One report per person per
-- target; a second call changes nothing.
create function public.report(target_type text, target_id uuid, reason text)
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
      or not private.visit_readable(v.user_id, v.visible_at, v.hidden_at, v.deleted_at) then
      raise exception 'target_not_found' using errcode = 'P0002';
    end if;
    owner := v.user_id;
  elsif target_type = 'profile' then
    select p.id into owner
    from public.profiles p
    where p.id = target_id
      and not private.blocked_between(me, p.id);
    if owner is null then
      raise exception 'target_not_found' using errcode = 'P0002';
    end if;
  else
    raise exception 'unknown_target_type' using errcode = '22023';
  end if;

  if owner = me then
    raise exception 'cannot_report_self' using errcode = '22023';
  end if;

  insert into public.reports (reporter, target_type, target_id, target_user, reason)
  values (me, report.target_type, report.target_id, owner, clean_reason)
  on conflict on constraint reports_once_per_reporter do nothing;
end
$$;

-- ---------------------------------------------------------------------------
-- Sync
-- ---------------------------------------------------------------------------

-- Tombstones for friends' visits that were deleted or hidden after they had
-- become visible. Ids only: the row rule no longer lets the caller read them.
create function private.friend_tombstones(since timestamptz)
returns table (id uuid, changed_at timestamptz)
language sql
stable
security definer
set search_path = ''
as $$
  select v.id, v.updated_at
  from public.visits v
  where (select auth.uid()) is not null
    and v.user_id <> (select auth.uid())
    and v.updated_at >= since
    and (v.deleted_at is not null or v.hidden_at is not null)
    and v.visible_at <= coalesce(v.deleted_at, v.hidden_at)
    and private.can_see(v.user_id);
$$;

-- Everything that changed for the caller since the cursor, oldest first.
--
--   p_cursor  null on the first call, then the next_cursor of the last answer.
--   p_limit   visits and tombstones per page, 1 to 500.
--
-- Answer: { visits, tombstones, places, profiles, friendships, next_cursor,
--           has_more, server_time }.
--
-- Order is (changed_at, id). For my own visit changed_at is updated_at. For a
-- friend's visit it is the latest of updated_at, visible_at and the moment we
-- became friends, so a visit that turns visible two hours after it was written,
-- or belongs to a friendship accepted today, is never behind the cursor.
-- Rows changed in the last two seconds wait for the next call, so a write that
-- is still committing is not skipped.
--
-- friendships and profiles are whole snapshots, not changes: when a friend
-- disappears from the list (removed, blocked, account deleted) the phone drops
-- what it holds of theirs.
--
-- Runs as the caller. Friends' visits come through the visits row rule.
create function public.changes_since(p_cursor jsonb default null, p_limit integer default 200)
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

  with friends as (
    select
      case when f.user_a = me then f.user_b else f.user_a end as friend_id,
      f.accepted_at
    from public.friendships f
    where f.status = 'accepted'
      and me in (f.user_a, f.user_b)
  ),
  feed as (
    -- mine, deleted ones as tombstones
    select v.id, v.updated_at as changed_at, (v.deleted_at is not null) as gone
    from public.visits v
    where v.user_id = me
    union all
    -- friends', as far as the row rule lets me read
    select v.id, greatest(v.updated_at, v.visible_at, fr.accepted_at), false
    from public.visits v
    join friends fr on fr.friend_id = v.user_id
    union all
    -- friends' deleted or hidden
    select t.id, t.changed_at, true
    from private.friend_tombstones(cursor_at) t
  ),
  page as (
    select fe.id, fe.changed_at, fe.gone
    from feed fe
    where (fe.changed_at, fe.id) > (cursor_at, cursor_id)
      and fe.changed_at <= horizon
    order by fe.changed_at, fe.id
    limit page_size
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
    where me in (f.user_a, f.user_b)
    union
    select l.user_id from live l
    union
    select sr.user_id from seen_reactions sr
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
          'handle', pr.handle::text,
          'display_name', pr.display_name,
          'avatar_path', pr.avatar_path
        )
        order by pr.id
      )
      from public.profiles pr
      where pr.id in (select pe.id from people pe)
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
      where me in (f.user_a, f.user_b)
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

-- ---------------------------------------------------------------------------
-- Who may call what
-- ---------------------------------------------------------------------------
revoke all on all functions in schema private from public, anon, authenticated;
grant execute on all functions in schema private to service_role;
-- Only the helpers a row rule or a caller-rights function reaches.
grant execute on function private.blocked_between(uuid, uuid) to authenticated;
grant execute on function private.can_see(uuid) to authenticated;
grant execute on function private.visit_readable(uuid, timestamptz, timestamptz, timestamptz) to authenticated;
grant execute on function private.place_has_readable_visit(uuid) to authenticated;
grant execute on function private.friend_tombstones(timestamptz) to authenticated;

revoke all on function
  public.upsert_place(text, text, text, double precision, double precision, text, text),
  public.purge_orphan_places(),
  public.find_profiles(text),
  public.request_friend(uuid),
  public.accept_friend(uuid),
  public.remove_friend(uuid),
  public.block_user(uuid),
  public.unblock_user(uuid),
  public.blocked_profiles(),
  public.report(text, uuid, text),
  public.changes_since(jsonb, integer)
from public, anon, authenticated;

grant execute on function
  public.upsert_place(text, text, text, double precision, double precision, text, text),
  public.find_profiles(text),
  public.request_friend(uuid),
  public.accept_friend(uuid),
  public.remove_friend(uuid),
  public.block_user(uuid),
  public.unblock_user(uuid),
  public.blocked_profiles(),
  public.report(text, uuid, text),
  public.changes_since(jsonb, integer)
to authenticated, service_role;

grant execute on function public.purge_orphan_places() to service_role;
