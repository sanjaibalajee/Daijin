-- TEST ONLY. Never run this against a Supabase project or the Supabase local stack.
--
-- Stand-ins for the parts of Supabase the migrations lean on, so that they can
-- be applied to a plain throwaway Postgres (see run.sh in this folder):
-- the anon / authenticated / service_role roles, auth.users, auth.identities, auth.uid(),
-- auth.role(), auth.jwt(), storage.buckets, storage.objects, storage.foldername
-- and, when PostGIS is not installed, just enough of it for the places table.
--
-- `supabase test db` walks tests/ recursively, so this file answers "skip" and
-- stops when it finds itself inside real Supabase.

select exists (select 1 from pg_roles where rolname = 'supabase_admin') as on_supabase \gset
\if :on_supabase
  \echo '1..0 # SKIP local shim, not for a Supabase database'
  \quit
\endif

\set ON_ERROR_STOP 1

-- Roles -----------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin noinherit bypassrls;
  end if;
end
$$;

grant usage on schema public to anon, authenticated, service_role;

-- Older Supabase projects hand every new table and function in public to all
-- three roles. Do the same here, so the tests prove the migrations take it back.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;

-- Extensions schema -------------------------------------------------------------
create schema extensions;
grant usage on schema extensions to public;

-- Auth --------------------------------------------------------------------------
create schema auth;
grant usage on schema auth to anon, authenticated, service_role;

create table auth.users (
  id uuid primary key,
  email text,
  created_at timestamptz not null default now()
);

-- Who somebody is at Apple. Gone with the user, before anything of ours is.
create table auth.identities (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  provider text not null,
  provider_id text not null,
  created_at timestamptz default now(),
  unique (provider_id, provider)
);

create function auth.jwt() returns jsonb
language sql stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')
  )::jsonb;
$$;

create function auth.uid() returns uuid
language sql stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.sub', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub'
  )::uuid;
$$;

create function auth.role() returns text
language sql stable
as $$
  select coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'
  );
$$;

grant execute on function auth.jwt(), auth.uid(), auth.role() to public;

-- Storage -----------------------------------------------------------------------
create schema storage;
grant usage on schema storage to anon, authenticated, service_role;

create table storage.buckets (
  id text primary key,
  name text not null unique,
  owner uuid,
  owner_id text,
  public boolean not null default false,
  file_size_limit bigint,
  allowed_mime_types text[],
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create table storage.objects (
  id uuid primary key default gen_random_uuid(),
  bucket_id text references storage.buckets (id),
  name text,
  owner uuid,
  owner_id text,
  metadata jsonb,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  unique (bucket_id, name)
);

alter table storage.buckets enable row level security;
alter table storage.objects enable row level security;
-- As on Supabase: the roles hold the table rights, the policies decide.
grant all on storage.buckets, storage.objects to anon, authenticated, service_role;

create function storage.foldername(name text) returns text[]
language plpgsql immutable
as $$
declare
  parts text[];
begin
  select string_to_array(name, '/') into parts;
  return parts[1 : array_length(parts, 1) - 1];
end
$$;

create function storage.filename(name text) returns text
language sql immutable
as $$
  select (string_to_array(name, '/'))[array_length(string_to_array(name, '/'), 1)];
$$;

grant execute on function storage.foldername(text), storage.filename(text) to public;

-- PostGIS -----------------------------------------------------------------------
-- The real thing when this machine has it; otherwise a stand-in on the built-in
-- point type, good for a generated column, a GiST index and "within N metres".
select exists (select 1 from pg_available_extensions where name = 'postgis') as has_postgis \gset
\if :has_postgis
  create extension postgis with schema extensions;
  \echo 'shim: using the installed PostGIS'
\else
  \echo 'shim: PostGIS is not installed here, using the point stand-in'
  create domain extensions.geometry as point;
  create domain extensions.geography as point;

  -- x is longitude, y is latitude, as in PostGIS.
  create function extensions.st_point(x double precision, y double precision)
  returns extensions.geometry
  language sql immutable
  as $$ select point(x, y)::extensions.geometry; $$;

  create function extensions.st_distance(a extensions.geography, b extensions.geography)
  returns double precision
  language sql immutable
  as $$
    select 2 * 6371008.8 * asin(sqrt(
      power(sin(radians(((b::point)[1] - (a::point)[1]) / 2)), 2)
      + cos(radians((a::point)[1])) * cos(radians((b::point)[1]))
        * power(sin(radians(((b::point)[0] - (a::point)[0]) / 2)), 2)
    ));
  $$;

  create function extensions.st_dwithin(
    a extensions.geography,
    b extensions.geography,
    metres double precision
  )
  returns boolean
  language sql immutable
  as $$ select extensions.st_distance(a, b) <= metres; $$;

  grant execute on all functions in schema extensions to public;
\endif
