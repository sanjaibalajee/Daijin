-- Daijin places server, part 3: the shared place catalogue and visits.
--
-- A visit is a place, a time, one line and at most one photo. There is no
-- coordinate on a visit and no audience column: "Only me" visits never upload.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.places (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (provider in ('seed', 'apple', 'manual')),
  -- seed: the starter catalogue's id. apple: the Apple Maps place identifier,
  -- the only thing Apple's terms let us keep. manual: none.
  provider_place_id text check (char_length(provider_place_id) between 1 and 200),
  -- For apple and manual rows this is the user's own name for the place.
  name text not null check (char_length(name) between 1 and 80 and name = btrim(name)),
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  geog extensions.geography
    generated always as (extensions.st_point(lng, lat)::extensions.geography) stored,
  city text check (city ~ '^[a-z][a-z ]{1,39}$'),
  category text check (category ~ '^[a-z][a-z_]{1,39}$'),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint places_provider_id check ((provider = 'manual') = (provider_place_id is null)),
  constraint places_provider_key unique (provider, provider_place_id)
);
create index places_geog_idx on public.places using gist (geog);
create index places_manual_owner_idx on public.places (created_by) where provider = 'manual';

create table public.visits (
  id uuid primary key,                       -- made on the phone
  user_id uuid not null references public.profiles (id) on delete cascade,
  place_id uuid not null references public.places (id) on delete restrict,
  visited_at timestamptz not null,
  visible_at timestamptz not null,           -- set by the server, never by the phone
  note text check (char_length(note) <= 280),
  photo_path text,
  thumb_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  hidden_at timestamptz,                     -- set by reports or the moderator only
  -- {user_id}/{visit_id}-{random}.jpg and ...-t.jpg, lowercase ids.
  constraint visits_photo_shape check (
    photo_path is null
    or photo_path ~ ('^' || user_id::text || '/' || id::text || '-[A-Za-z0-9]{6,32}\.jpg$')
  ),
  constraint visits_thumb_shape check (
    thumb_path is null
    or thumb_path ~ ('^' || user_id::text || '/' || id::text || '-[A-Za-z0-9]{6,32}-t\.jpg$')
  )
);
create index visits_user_visited_idx on public.visits (user_id, visited_at desc);
create index visits_updated_idx on public.visits (updated_at, id);
create index visits_place_idx on public.visits (place_id);
create unique index visits_photo_path_key on public.visits (photo_path) where photo_path is not null;
create unique index visits_thumb_path_key on public.visits (thumb_path) where thumb_path is not null;

-- ---------------------------------------------------------------------------
-- Who may read a visit. The one definition, used by the row rule, by photo
-- downloads, by reports and by the place rule.
-- ---------------------------------------------------------------------------
create function private.visit_readable(
  owner uuid,
  visible_at timestamptz,
  hidden_at timestamptz,
  deleted_at timestamptz
)
returns boolean
language sql
stable
set search_path = ''
as $$
  select owner = (select auth.uid())
    or (
      hidden_at is null
      and deleted_at is null
      -- statement time, not transaction time: the same inside one request,
      -- and it lets one test transaction watch a visit become visible.
      and visible_at <= statement_timestamp()
      and private.can_see(owner)
    );
$$;

create function private.place_has_readable_visit(place uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.visits v
    where v.place_id = place
      and private.visit_readable(v.user_id, v.visible_at, v.hidden_at, v.deleted_at)
  );
$$;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create function private.places_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.name is distinct from old.name then
    if private.has_banned_word(new.name, 'text') then
      raise exception 'name_not_allowed' using errcode = '23514';
    end if;
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

create trigger places_before_write
before insert or update on public.places
for each row execute function private.places_before_write();

create function private.visits_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if new.id <> old.id or new.user_id <> old.user_id then
      raise exception 'visit_owner_is_fixed' using errcode = '23514';
    end if;
    new.created_at := old.created_at;
  end if;

  new.note := nullif(btrim(new.note), '');

  -- Past visits only. Five minutes of slack for a phone whose clock runs fast.
  if tg_op = 'INSERT' or new.visited_at is distinct from old.visited_at then
    if new.visited_at > now() + interval '5 minutes' then
      raise exception 'visited_at_in_future' using errcode = '23514';
    end if;
  end if;

  -- Friends see a visit two hours after it started. Always recomputed here.
  new.visible_at := new.visited_at + interval '2 hours';

  if tg_op = 'INSERT' or new.note is distinct from old.note then
    if private.has_banned_word(new.note, 'text') then
      raise exception 'note_not_allowed' using errcode = '23514';
    end if;
  end if;

  if new.deleted_at is not null then
    if tg_op = 'INSERT' or old.deleted_at is null then
      new.deleted_at := clock_timestamp();
    else
      new.deleted_at := old.deleted_at;
    end if;
    -- A deleted visit keeps only what is needed to remove its files.
    new.note := null;
  end if;

  new.updated_at := clock_timestamp();
  return new;
end
$$;

create trigger visits_before_write
before insert or update on public.visits
for each row execute function private.visits_before_write();

-- ---------------------------------------------------------------------------
-- Row rules
-- ---------------------------------------------------------------------------
alter table public.places enable row level security;
alter table public.visits enable row level security;

revoke all on public.places, public.visits from public, anon, authenticated;
grant all on public.places, public.visits to service_role;

-- places: read only. Written through upsert_place().
grant select on public.places to authenticated;

create policy places_read on public.places
for select to authenticated
using (
  provider <> 'manual'
  or created_by = (select auth.uid())
  or private.place_has_readable_visit(id)
);

-- visits: the owner always reads and writes; others read what can_see allows
-- once it is visible. Deleting is a tombstone (deleted_at), never a row delete.
grant select on public.visits to authenticated;
grant insert (id, user_id, place_id, visited_at, note, photo_path, thumb_path, deleted_at)
  on public.visits to authenticated;
-- id and user_id are in the update list only so that the outbox can upsert;
-- the trigger refuses any change to them.
grant update (id, user_id, place_id, visited_at, note, photo_path, thumb_path, deleted_at)
  on public.visits to authenticated;

create policy visits_read on public.visits
for select to authenticated
using (private.visit_readable(user_id, visible_at, hidden_at, deleted_at));

create policy visits_insert_own on public.visits
for insert to authenticated
with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.places p where p.id = visits.place_id)
);

create policy visits_update_own on public.visits
for update to authenticated
using (user_id = (select auth.uid()))
with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.places p where p.id = visits.place_id)
);
