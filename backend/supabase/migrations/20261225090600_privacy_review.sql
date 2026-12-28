-- Daijin places server, part 7: what the security and privacy review found.
--
-- Parts 1 to 6 stay as they were written. This part tightens them, one
-- finding at a time, so the history reads as: the first design, then why and
-- how it changed. tests/rules_test.sql has a check for each letter.
--
--   A  Shared place rows no longer say who made them or when, and an Apple row
--      is read only by someone with a readable visit there.
--   B  Starter rows are loaded by the service role. An Apple row holds the
--      identifier and a city, never a name or a coordinate: those are Apple's
--      and may not be stored. What is the user's own travels with the visit.
--   D  The two-hour wait counts from when the server first saw the visit and
--      its photo, not from the time the phone claims.
--   E  A profile row is read by its owner alone. Others get the four card
--      fields, through changes_since, find_profiles and blocked_profiles.
--   F  Deleting an account leaves nothing behind, and nothing can be uploaded
--      once the profile is gone.
--   G  A deleted visit is blanked at once and removed after thirty days.
--   H  Daily limits per person, a limit on stored files, and one request to
--      the same person a week.
--   I  Reserved and blocked words are found anywhere, through digits and
--      separators.

-- ===========================================================================
-- H. Limits and the counters behind them
-- ===========================================================================

-- Owner: change a number from the SQL editor, e.g.
--   update private.limits set value = 40 where name = 'reports_per_day';
create table private.limits (
  name text primary key check (name ~ '^[a-z][a-z_]{2,40}$'),
  value integer not null check (value >= 0)
);
alter table private.limits enable row level security;
revoke all on private.limits from public, anon, authenticated;
grant select, insert, update, delete on private.limits to service_role;

insert into private.limits (name, value) values
  ('reports_per_day', 20),
  ('friend_requests_per_day', 30),
  ('place_upserts_per_day', 500),
  ('profile_searches_per_day', 300),
  ('friend_request_wait_days', 7),
  ('stored_objects', 4000),
  ('tombstone_days', 30);

-- How often each person did each limited thing today (UTC).
create table private.daily_counts (
  user_id uuid not null references auth.users (id) on delete cascade,
  what text not null,
  day date not null,
  n integer not null default 0,
  primary key (user_id, what, day)
);
alter table private.daily_counts enable row level security;
revoke all on private.daily_counts from public, anon, authenticated;
grant select, insert, update, delete on private.daily_counts to service_role;

create function private.cap(wanted text)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select l.value from private.limits l where l.name = wanted;
$$;

-- Counts one more of `p_what` for the caller today, and refuses the one that
-- goes past `<p_what>_per_day`. The refusal undoes the count with everything
-- else the call did.
create function private.spend(p_what text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  used integer;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  insert into private.daily_counts as c (user_id, what, day, n)
  values (me, p_what, (now() at time zone 'utc')::date, 1)
  on conflict on constraint daily_counts_pkey do update set n = c.n + 1
  returning c.n into used;
  if used > coalesce(private.cap(p_what || '_per_day'), 0) then
    raise exception 'too_many_today' using errcode = '54000';
  end if;
end
$$;

-- ===========================================================================
-- I. Words
-- ===========================================================================
-- 'reserved': may not appear anywhere in a handle or a display name.
-- 'exact'   : a handle may not be exactly this word. For short words that sit
--             inside ordinary names ("help" is in "Phelps").
-- 'blocked' : may not appear anywhere in a handle, a display name, a note or
--             a place name or label the user typed.
-- 'allowed' : an ordinary word that happens to hold a reserved one ("Padmini"
--             holds "admin"). It is set aside before reserved words are looked
--             for. Owner: add a name here when someone is wrongly refused.
-- Words here are letters only: text is compared after capitals are lowered,
-- digits and signs that stand in for letters are put back (0 o, 1 i or l, 3 e,
-- 4 a, 5 s, 7 t, 8 b, @ a, $ s, ! i) and everything that is not a to z is
-- dropped. Letters from other alphabets that only look alike are not caught.
alter table private.banned_words drop constraint banned_words_kind_check;
alter table private.banned_words
  add constraint banned_words_kind_check check (kind in ('reserved', 'exact', 'blocked', 'allowed'));

update private.banned_words set kind = 'exact' where word = 'help';
insert into private.banned_words (word, kind) values
  ('customercare', 'reserved'),
  ('helpdesk', 'reserved'),
  ('helpline', 'reserved'),
  ('verified', 'reserved'),
  ('mod', 'exact'),
  ('mods', 'exact'),
  ('owner', 'exact'),
  ('root', 'exact'),
  ('team', 'exact'),
  ('badminton', 'allowed'),
  ('padmini', 'allowed')
on conflict (word) do nothing;

create function private.fold_text(value text, one text)
returns text
language sql
immutable
set search_path = ''
as $$
  select regexp_replace(
    translate(
      coalesce(value, ''),
      'ABCDEFGHIJKLMNOPQRSTUVWXYZ0134578@$!',
      'abcdefghijklmnopqrstuvwxyz' || 'o' || one || 'eastbasi'
    ),
    '[^a-z]', '', 'g'
  );
$$;

-- Folded text with every allowed word taken out, longest first.
create function private.without_allowed(folded text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  rest text := folded;
  w record;
begin
  for w in
    select b.word from private.banned_words b
    where b.kind = 'allowed'
    order by char_length(b.word) desc, b.word
  loop
    rest := replace(rest, w.word, ' ');
  end loop;
  return rest;
end
$$;

-- usage: 'handle', 'name' (a display name) or 'text' (a note, a place name).
create or replace function private.has_banned_word(value text, usage text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select value is not null and exists (
    select 1
    from private.banned_words w
    cross join (values (private.fold_text(value, 'i')), (private.fold_text(value, 'l'))) f (folded)
    where case
      when w.kind = 'blocked' then position(w.word in f.folded) > 0
      when w.kind = 'reserved'
        then usage in ('handle', 'name') and position(w.word in private.without_allowed(f.folded)) > 0
      when w.kind = 'exact' then usage = 'handle' and f.folded = w.word
      else false
    end
  );
$$;

-- As part 2, with the display name checked as a name.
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
  end if;
  if tg_op = 'INSERT' or new.display_name is distinct from old.display_name then
    if private.has_banned_word(new.display_name, 'name') then
      raise exception 'display_name_not_allowed' using errcode = '23514';
    end if;
  end if;
  if tg_op = 'UPDATE' then
    if new.id <> old.id then
      raise exception 'profile_id_is_fixed' using errcode = '23514';
    end if;
    new.created_at := old.created_at;
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

-- ===========================================================================
-- E. Profiles
-- ===========================================================================
-- The row, with the two confirmation times, is its owner's alone. (Column
-- grants would not do: an upsert reads every column it writes.)
drop policy profiles_read on public.profiles;
create policy profiles_read on public.profiles
for select to authenticated
using (id = (select auth.uid()));

-- A request either way, or a friendship, and no block.
create function private.connected_to(other uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and other is not null
    and exists (
      select 1
      from public.friendships f
      where f.user_a = least(other, (select auth.uid()))
        and f.user_b = greatest(other, (select auth.uid()))
    )
    and not private.blocked_between(other, (select auth.uid()));
$$;

-- The four fields others may see, for the caller and the people the caller is
-- connected to. Asked about anyone else it answers nothing.
create function private.cards_for(wanted uuid[])
returns table (id uuid, handle text, display_name text, avatar_path text)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.handle::text, p.display_name, p.avatar_path
  from public.profiles p
  where (select auth.uid()) is not null
    and p.id = any (wanted)
    and (p.id = (select auth.uid()) or private.connected_to(p.id));
$$;

-- ===========================================================================
-- H. Friend requests go through request_friend() only
-- ===========================================================================
revoke insert on public.friendships from authenticated;
revoke insert (user_a, user_b, requested_by) on public.friendships from authenticated;
drop policy friendships_request on public.friendships;

-- When each person last asked each other person.
create table private.friend_asks (
  requester uuid not null references public.profiles (id) on delete cascade,
  asked uuid not null references public.profiles (id) on delete cascade,
  asked_at timestamptz not null default now(),
  primary key (requester, asked)
);
alter table private.friend_asks enable row level security;
revoke all on private.friend_asks from public, anon, authenticated;
grant select, insert, update, delete on private.friend_asks to service_role;

-- ===========================================================================
-- A, B. Places
-- ===========================================================================
update public.places set created_by = null where provider in ('seed', 'apple');
alter table public.places
  alter column name drop not null,
  alter column lat drop not null,
  alter column lng drop not null;
update public.places set name = null, lat = null, lng = null, category = null where provider = 'apple';

alter table public.places
  -- Apple's name, coordinate and kind are Apple's. Nobody is recorded as
  -- having been first at a shared place.
  add constraint places_apple_is_bare check (
    provider <> 'apple'
    or (name is null and lat is null and lng is null and category is null and created_by is null)
  ),
  add constraint places_seed_has_no_maker check (provider <> 'seed' or created_by is null),
  add constraint places_named_and_placed check (
    provider = 'apple' or (name is not null and lat is not null and lng is not null)
  );

-- Only a name somebody typed is held against the word list; the starter
-- catalogue is the owner's.
create or replace function private.places_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.provider = 'manual' and (tg_op = 'INSERT' or new.name is distinct from old.name) then
    if private.has_banned_word(new.name, 'text') then
      raise exception 'name_not_allowed' using errcode = '23514';
    end if;
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

-- Never created_by, created_at or updated_at.
revoke select on public.places from authenticated;
grant select (id, provider, provider_place_id, name, lat, lng, city, category)
  on public.places to authenticated;

-- A starter place is public knowledge. An Apple row appears the moment
-- somebody first goes there, so it is read like a manual one: by whoever has
-- a visit there that they may read.
drop policy places_read on public.places;
create policy places_read on public.places
for select to authenticated
using (
  provider = 'seed'
  or (provider = 'manual' and created_by = (select auth.uid()))
  or private.place_has_readable_visit(id)
);

-- Whether the caller may attach a visit or a saved place to this row. The
-- identifier of an Apple row comes only from upsert_place() or a readable visit.
create function private.place_usable(place uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.places p
    where p.id = place
      and (
        p.provider in ('seed', 'apple')
        or p.created_by = (select auth.uid())
        or private.place_has_readable_visit(p.id)
      )
  );
$$;

drop policy saved_places_insert on public.saved_places;
create policy saved_places_insert on public.saved_places
for insert to authenticated
with check (user_id = (select auth.uid()) and private.place_usable(place_id));

drop policy saved_places_update on public.saved_places;
create policy saved_places_update on public.saved_places
for update to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()) and private.place_usable(place_id));

-- The starter catalogue, one of Daijin/Resources/Places/places-*.json as it
-- is: { "city": ..., "places": [{ "id", "name", "category", "lat", "lon" }] }.
-- Service role and the database owner only (see load_seed_places.sh). Loading
-- a file again renames and moves its places; none is ever removed here.
create function public.load_seed_places(p_file jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  loaded integer;
begin
  insert into public.places as pl (provider, provider_place_id, name, lat, lng, city, category)
  select
    'seed',
    e ->> 'id',
    btrim(regexp_replace(e ->> 'name', '\s+', ' ', 'g')),
    (e ->> 'lat')::double precision,
    coalesce(e ->> 'lng', e ->> 'lon')::double precision,
    lower(p_file ->> 'city'),
    lower(e ->> 'category')
  from jsonb_array_elements(p_file -> 'places') e
  on conflict on constraint places_provider_key do update
  set name = excluded.name,
      lat = excluded.lat,
      lng = excluded.lng,
      city = excluded.city,
      category = excluded.category
  where (pl.name, pl.lat, pl.lng, pl.city, pl.category)
    is distinct from (excluded.name, excluded.lat, excluded.lng, excluded.city, excluded.category);
  get diagnostics loaded = row_count;
  return loaded;
end
$$;

-- The only way a place is written by the app.
--
--   seed    The identifier alone. The row must have been loaded already: a
--           phone can point at a starter place, never make or rename one.
--   apple   The identifier and, if it is one of the catalogue's cities, the
--           city. One row per identifier, with nothing else on it.
--   manual  The user's own name and spot, as before: found again only among
--           the caller's own places (same name within 75 m).
--
-- A name, coordinate or kind sent with a seed or Apple identifier is refused
-- outright, so a phone that sends Apple's own data is noticed at once.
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

-- Places nothing points at any more: a manual one whose maker is gone, at
-- once; any other manual or Apple one after a day, which is longer than the
-- moment between upsert_place() and the visit that follows it.
create or replace function public.purge_orphan_places()
returns integer
language plpgsql
set search_path = ''
as $$
declare
  removed integer;
begin
  delete from public.places p
  where (
      (p.provider = 'manual' and p.created_by is null)
      or (p.provider in ('manual', 'apple') and p.created_at < now() - interval '1 day')
    )
    and not exists (select 1 from public.visits v where v.place_id = p.id)
    and not exists (select 1 from public.saved_places s where s.place_id = p.id);
  get diagnostics removed = row_count;
  return removed;
end
$$;

-- ===========================================================================
-- B, D, G. Visits
-- ===========================================================================
alter table public.visits
  -- For a visit at an Apple place only, what is the user's own: where their
  -- photo was taken and, if they typed one, their name for the place. Friends'
  -- phones look the place itself up from its identifier.
  add column lat double precision check (lat between -90 and 90),
  add column lng double precision check (lng between -180 and 180),
  add column place_label text check (char_length(place_label) between 1 and 80),
  -- When the row's photo was last put there or changed, by the server's clock.
  add column photo_changed_at timestamptz not null default now(),
  -- A deleted visit keeps no place.
  alter column place_id drop not null,
  add constraint visits_live_has_place check (deleted_at is not null or place_id is not null),
  add constraint visits_coordinate_whole check ((lat is null) = (lng is null));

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

  -- Past visits only. Five minutes of slack for a phone whose clock runs fast.
  if tg_op = 'INSERT' or new.visited_at is distinct from old.visited_at then
    if new.visited_at > now() + interval '5 minutes' then
      raise exception 'visited_at_in_future' using errcode = '23514';
    end if;
  end if;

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

-- A deleted visit keeps no paws either.
create function private.visits_after_delete_mark()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.reactions r where r.visit_id = new.id;
  return null;
end
$$;

create trigger visits_after_delete_mark
after insert or update on public.visits
for each row when (new.deleted_at is not null)
execute function private.visits_after_delete_mark();

-- Blank what was deleted before this part. Written out here because the
-- trigger leaves an existing tombstone's times alone.
alter table public.visits disable trigger visits_before_write;
update public.visits
set visible_at = case when visible_at <= deleted_at then deleted_at else 'infinity'::timestamptz end,
    visited_at = deleted_at,
    place_id = null,
    note = null,
    photo_path = null,
    thumb_path = null
where deleted_at is not null;
alter table public.visits enable trigger visits_before_write;

grant insert (id, user_id, place_id, visited_at, note, photo_path, thumb_path, deleted_at, lat, lng, place_label)
  on public.visits to authenticated;
grant update (id, user_id, place_id, visited_at, note, photo_path, thumb_path, deleted_at, lat, lng, place_label)
  on public.visits to authenticated;

drop policy visits_insert_own on public.visits;
create policy visits_insert_own on public.visits
for insert to authenticated
with check (
  user_id = (select auth.uid())
  and (deleted_at is not null or private.place_usable(place_id))
);

drop policy visits_update_own on public.visits;
create policy visits_update_own on public.visits
for update to authenticated
using (user_id = (select auth.uid()))
with check (
  user_id = (select auth.uid())
  and (deleted_at is not null or private.place_usable(place_id))
);

-- ===========================================================================
-- F. What an account leaves behind
-- ===========================================================================

-- A report outlives its reporter as a count only: their words go with them.
create function private.reports_before_update()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.reporter is not null and new.reporter is null then
    new.reason := '[removed with the reporter''s account]';
  end if;
  return new;
end
$$;

create trigger reports_before_update
before update on public.reports
for each row execute function private.reports_before_update();

-- When a profile goes (with the account, or just before it): reports about
-- that person and their visits have nothing left to point at, and reports by
-- them lose the name and the words.
create function private.profiles_after_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.reports r where r.target_user = old.id;
  update public.reports r set reporter = null where r.reporter = old.id;
  delete from private.daily_counts c where c.user_id = old.id;
  return null;
end
$$;

create trigger profiles_after_delete
after delete on public.profiles
for each row execute function private.profiles_after_delete();

-- ===========================================================================
-- D, F, H. Photos
-- ===========================================================================

-- As part 6, and for a visit's photo the file itself must be two hours old:
-- removing a file and uploading another under the same name does not put a
-- new picture in front of friends at once.
drop policy moments_read on storage.objects;
drop function private.can_read_object(text);

create function private.can_read_object(object_name text, stored_at timestamptz)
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
            and private.visit_readable(v.user_id, v.visible_at, v.hidden_at, v.deleted_at)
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

create policy moments_read on storage.objects
for select to authenticated
using (
  bucket_id = 'moments'
  and (
    (storage.foldername(name))[1] = (select auth.uid())::text
    or private.can_read_object(name, created_at)
  )
);

-- How many files the caller holds. Runs as the caller, who reads their own
-- folder, and is a function because a rule on storage.objects cannot itself
-- query storage.objects.
create function private.stored_objects()
returns bigint
language plpgsql
stable
set search_path = ''
as $$
declare
  held bigint;
begin
  select count(*) into held
  from storage.objects o
  where o.bucket_id = 'moments'
    and o.name like (select auth.uid())::text || '/%';
  return held;
end
$$;

-- Upload: as part 6, and only while the profile exists (a session can outlive
-- a deleted account by an hour), and only up to the limit on stored files.
drop policy moments_upload_own on storage.objects;
create policy moments_upload_own on storage.objects
for insert to authenticated
with check (
  bucket_id = 'moments'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and private.valid_moment_path(name, (select auth.uid()))
  and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
  and private.stored_objects() < private.cap('stored_objects')
);

-- ===========================================================================
-- E, H. People
-- ===========================================================================

-- Handles starting with the given text, at most 20, an exact match first.
-- The only way to learn of someone the caller is not connected to. Blocked
-- people (either way) are simply not there. Each search counts.
create or replace function public.find_profiles(handle_prefix text)
returns table (id uuid, handle text, display_name text, avatar_path text)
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
    select p.id, p.handle::text, p.display_name, p.avatar_path
    from public.profiles p
    where p.id <> me
      and p.handle::text like replace(wanted, '_', '\_') || '%'
      and not private.blocked_between(me, p.id)
    order by (p.handle::text = wanted) desc, p.handle::text
    limit 20;
end
$$;

-- Ask someone to be a friend. If they already asked me, this accepts.
-- Returns 'pending' or 'accepted'. A new request counts against the day's
-- limit, and the same person can be asked once in friend_request_wait_days,
-- so a request that was declined cannot simply be sent again.
create or replace function public.request_friend(target uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  a uuid;
  b uuid;
  existing public.friendships%rowtype;
  last_asked timestamptz;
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
  -- Someone who blocked me, or whom I blocked, is "not found" like anyone
  -- who is not there.
  if not exists (select 1 from public.profiles p where p.id = request_friend.target)
    or private.blocked_between(me, request_friend.target) then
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

  select k.asked_at into last_asked
  from private.friend_asks k
  where k.requester = me and k.asked = request_friend.target;
  if last_asked is not null
    and last_asked > now() - make_interval(days => coalesce(private.cap('friend_request_wait_days'), 0)) then
    raise exception 'asked_recently' using errcode = '54000';
  end if;
  perform private.spend('friend_requests');

  insert into public.friendships (user_a, user_b, requested_by)
  values (a, b, me);
  insert into private.friend_asks as k (requester, asked, asked_at)
  values (me, request_friend.target, now())
  on conflict on constraint friend_asks_pkey do update set asked_at = excluded.asked_at;
  return 'pending';
end
$$;

-- Report a visit or a profile the caller can see. One report per person per
-- target; a second call changes nothing. Each call counts against the day's
-- limit.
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
  perform private.spend('reports');

  insert into public.reports (reporter, target_type, target_id, target_user, reason)
  values (me, report.target_type, report.target_id, owner, clean_reason)
  on conflict on constraint reports_once_per_reporter do nothing;
end
$$;

-- ===========================================================================
-- Sync
-- ===========================================================================

-- As part 5, with two changes: a visit carries its own coordinate and label
-- (set only at an Apple place), and profiles are the caller's own and those
-- of people the caller is connected to. Someone else who gave a paw to a
-- friend's visit is an id in that visit's reactions and nothing more.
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

-- ===========================================================================
-- G. Housekeeping, for the owner to schedule once a day (see README.md)
-- ===========================================================================
-- Removes for good: visits deleted more than tombstone_days ago (and reports
-- about them), yesterday's counters, old records of who asked whom, and
-- places nothing points at. Answers what it removed.
create function public.purge_expired()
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
  delete from public.reports r
  using public.visits v
  where r.target_type = 'visit'
    and r.target_id = v.id
    and v.deleted_at < line;

  delete from public.visits v where v.deleted_at < line;
  get diagnostics visits_removed = row_count;

  delete from private.daily_counts c where c.day < (now() at time zone 'utc')::date;
  delete from private.friend_asks k where k.asked_at < now() - interval '90 days';

  places_removed := public.purge_orphan_places();
  return jsonb_build_object('visits', visits_removed, 'places', places_removed);
end
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
revoke all on all functions in schema private from public, anon, authenticated;
grant execute on all functions in schema private to service_role;
-- Only the helpers a row rule or a caller-rights function reaches.
grant execute on function private.blocked_between(uuid, uuid) to authenticated;
grant execute on function private.can_see(uuid) to authenticated;
grant execute on function private.visit_readable(uuid, timestamptz, timestamptz, timestamptz) to authenticated;
grant execute on function private.place_has_readable_visit(uuid) to authenticated;
grant execute on function private.friend_tombstones(timestamptz) to authenticated;
grant execute on function private.valid_moment_path(text, uuid) to authenticated;
grant execute on function private.can_read_object(text, timestamptz) to authenticated;
grant execute on function private.place_usable(uuid) to authenticated;
grant execute on function private.cards_for(uuid[]) to authenticated;
grant execute on function private.cap(text) to authenticated;
grant execute on function private.stored_objects() to authenticated;

revoke all on function
  public.load_seed_places(jsonb),
  public.purge_expired()
from public, anon, authenticated;

grant execute on function
  public.load_seed_places(jsonb),
  public.purge_expired()
to service_role;
