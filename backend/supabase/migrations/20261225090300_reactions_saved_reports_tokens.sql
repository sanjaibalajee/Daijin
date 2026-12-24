-- Daijin places server, part 4: reactions, saved places, reports, device and Apple tokens.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.reactions (
  visit_id uuid not null references public.visits (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null default 'paw' check (kind = 'paw'),
  created_at timestamptz not null default now(),
  primary key (visit_id, user_id)
);
create index reactions_user_idx on public.reactions (user_id);

create table public.saved_places (
  user_id uuid not null references public.profiles (id) on delete cascade,
  place_id uuid not null references public.places (id) on delete cascade,
  note text check (char_length(note) <= 280),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, place_id)
);

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter uuid references auth.users (id) on delete set null,
  target_type text not null check (target_type in ('visit', 'profile')),
  target_id uuid not null,
  target_user uuid,                          -- whose visit or profile it is
  reason text not null check (char_length(reason) between 1 and 500),
  status text not null default 'open' check (status in ('open', 'reviewed', 'dismissed')),
  created_at timestamptz not null default now(),
  notified_at timestamptz,
  constraint reports_once_per_reporter unique (reporter, target_type, target_id)
);
create index reports_target_idx on public.reports (target_type, target_id);

create table public.push_tokens (
  user_id uuid not null references auth.users (id) on delete cascade,
  device_id text not null check (device_id ~ '^[A-Za-z0-9-]{8,64}$'),
  apns_token text not null check (apns_token ~ '^[0-9a-f]{64,200}$'),
  environment text not null check (environment in ('sandbox', 'production')),
  updated_at timestamptz not null default now(),
  primary key (user_id, device_id)
);

-- Sign in with Apple refresh tokens, kept only so the account can be revoked
-- at Apple when it is deleted. Service role only.
create table public.apple_tokens (
  user_id uuid primary key references auth.users (id) on delete cascade,
  refresh_token text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create function private.touch_updated_at()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end
$$;

create trigger saved_places_touch before insert or update on public.saved_places
for each row execute function private.touch_updated_at();
create trigger push_tokens_touch before insert or update on public.push_tokens
for each row execute function private.touch_updated_at();
create trigger apple_tokens_touch before insert or update on public.apple_tokens
for each row execute function private.touch_updated_at();

-- A reaction coming or going moves the visit forward in everyone's sync.
create function private.reactions_after_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  changed uuid;
begin
  if tg_op = 'DELETE' then
    changed := old.visit_id;
  else
    changed := new.visit_id;
  end if;
  update public.visits v
  set updated_at = clock_timestamp()
  where v.id = changed;
  return null;
end
$$;

create trigger reactions_after_change
after insert or delete on public.reactions
for each row execute function private.reactions_after_change();

-- When a friendship ends (removed, or by a block), the two people's reactions
-- on each other's visits go with it.
create function private.friendships_after_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.reactions r
  using public.visits v
  where v.id = r.visit_id
    and (
      (r.user_id = old.user_a and v.user_id = old.user_b)
      or (r.user_id = old.user_b and v.user_id = old.user_a)
    );
  return null;
end
$$;

create trigger friendships_after_delete
after delete on public.friendships
for each row execute function private.friendships_after_delete();

-- Three different people reporting a visit hide it until the moderator looks.
create function private.reports_after_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.target_type = 'visit' then
    if (
      select count(distinct r.reporter)
      from public.reports r
      where r.target_type = 'visit'
        and r.target_id = new.target_id
        and r.status <> 'dismissed'
        and r.reporter is not null
    ) >= 3 then
      update public.visits v
      set hidden_at = clock_timestamp()
      where v.id = new.target_id
        and v.hidden_at is null;
    end if;
  end if;
  return null;
end
$$;

create trigger reports_after_insert
after insert on public.reports
for each row execute function private.reports_after_insert();

-- ---------------------------------------------------------------------------
-- Row rules
-- ---------------------------------------------------------------------------
alter table public.reactions enable row level security;
alter table public.saved_places enable row level security;
alter table public.reports enable row level security;
alter table public.push_tokens enable row level security;
alter table public.apple_tokens enable row level security;

revoke all on public.reactions, public.saved_places, public.reports,
  public.push_tokens, public.apple_tokens from public, anon, authenticated;
grant all on public.reactions, public.saved_places, public.reports,
  public.push_tokens, public.apple_tokens to service_role;

-- reactions: read by whoever can read the visit (the visits rule applies inside
-- the sub-select); your own row, on visits you can read.
grant select, delete on public.reactions to authenticated;
grant insert (visit_id, user_id, kind) on public.reactions to authenticated;

create policy reactions_read on public.reactions
for select to authenticated
using (
  exists (select 1 from public.visits v where v.id = reactions.visit_id)
  and (
    user_id = (select auth.uid())
    or not private.blocked_between((select auth.uid()), user_id)
  )
);

create policy reactions_insert_own on public.reactions
for insert to authenticated
with check (
  user_id = (select auth.uid())
  and exists (
    select 1
    from public.visits v
    where v.id = reactions.visit_id
      and v.deleted_at is null
      and v.hidden_at is null
  )
);

create policy reactions_delete_own on public.reactions
for delete to authenticated
using (user_id = (select auth.uid()));

-- saved_places: the owner only.
grant select, delete on public.saved_places to authenticated;
grant insert (user_id, place_id, note) on public.saved_places to authenticated;
grant update (user_id, place_id, note) on public.saved_places to authenticated;

create policy saved_places_read on public.saved_places
for select to authenticated
using (user_id = (select auth.uid()));

create policy saved_places_insert on public.saved_places
for insert to authenticated
with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.places p where p.id = saved_places.place_id)
);

create policy saved_places_update on public.saved_places
for update to authenticated
using (user_id = (select auth.uid()))
with check (
  user_id = (select auth.uid())
  and exists (select 1 from public.places p where p.id = saved_places.place_id)
);

create policy saved_places_delete on public.saved_places
for delete to authenticated
using (user_id = (select auth.uid()));

-- push_tokens: the owner only.
grant select, delete on public.push_tokens to authenticated;
grant insert (user_id, device_id, apns_token, environment) on public.push_tokens to authenticated;
grant update (user_id, device_id, apns_token, environment) on public.push_tokens to authenticated;

create policy push_tokens_read on public.push_tokens
for select to authenticated
using (user_id = (select auth.uid()));

create policy push_tokens_insert on public.push_tokens
for insert to authenticated
with check (user_id = (select auth.uid()));

create policy push_tokens_update on public.push_tokens
for update to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

create policy push_tokens_delete on public.push_tokens
for delete to authenticated
using (user_id = (select auth.uid()));

-- reports and apple_tokens: row security on, no policy, no grant. The app
-- writes a report through report(); only the service role reads either table.
