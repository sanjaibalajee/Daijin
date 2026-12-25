-- Daijin places server, part 2: profiles, friendships, blocks.

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  handle extensions.citext not null unique,
  display_name text not null,
  avatar_path text,
  adult_confirmed_at timestamptz not null,
  consent_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint profiles_handle_shape check (handle::text ~ '^[a-z0-9_]{3,20}$'),
  constraint profiles_display_name_shape check (
    char_length(display_name) between 1 and 40
    and display_name = btrim(display_name)
    and display_name !~ '[[:cntrl:]]'
  ),
  -- {user_id}/avatar-{random}.jpg in the "moments" bucket.
  constraint profiles_avatar_shape check (
    avatar_path is null
    or avatar_path ~ ('^' || id::text || '/avatar-[A-Za-z0-9]{6,32}\.jpg$')
  )
);
create index profiles_handle_prefix_idx on public.profiles ((handle::text) text_pattern_ops);

-- Mutual friendships, one row per pair, smaller id first.
create table public.friendships (
  user_a uuid not null references public.profiles (id) on delete cascade,
  user_b uuid not null references public.profiles (id) on delete cascade,
  requested_by uuid not null,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (user_a, user_b),
  constraint friendships_ordered check (user_a < user_b),
  constraint friendships_requester check (requested_by in (user_a, user_b)),
  constraint friendships_accepted_at check ((status = 'accepted') = (accepted_at is not null))
);
create index friendships_user_b_idx on public.friendships (user_b);

create table public.blocks (
  blocker uuid not null references public.profiles (id) on delete cascade,
  blocked uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked),
  constraint blocks_not_self check (blocker <> blocked)
);
create index blocks_blocked_idx on public.blocks (blocked);

-- ---------------------------------------------------------------------------
-- The two questions every rule asks
-- ---------------------------------------------------------------------------
-- Answers only about the caller: asked about two other people it says no,
-- so it can never be used to learn who blocked whom.
create function private.blocked_between(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) in (a, b)
    and exists (
      select 1
      from public.blocks k
      where (k.blocker = a and k.blocked = b)
         or (k.blocker = b and k.blocked = a)
    );
$$;

-- The owner is me, or we have an accepted friendship and neither blocked the other.
create function private.can_see(owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) is not null
    and owner is not null
    and (
      owner = (select auth.uid())
      or (
        exists (
          select 1
          from public.friendships f
          where f.status = 'accepted'
            and f.user_a = least(owner, (select auth.uid()))
            and f.user_b = greatest(owner, (select auth.uid()))
        )
        and not private.blocked_between(owner, (select auth.uid()))
      )
    );
$$;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create function private.profiles_before_write()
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
    if private.has_banned_word(new.display_name, 'text') then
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

create trigger profiles_before_write
before insert or update on public.profiles
for each row execute function private.profiles_before_write();

create function private.friendships_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'accepted' then
    if tg_op = 'INSERT' or old.status <> 'accepted' or new.accepted_at is null then
      new.accepted_at := clock_timestamp();
    end if;
  else
    new.accepted_at := null;
  end if;
  new.updated_at := clock_timestamp();
  return new;
end
$$;

create trigger friendships_before_write
before insert or update on public.friendships
for each row execute function private.friendships_before_write();

-- Blocking ends the friendship, whichever way it was asked.
create function private.blocks_after_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.friendships f
  where f.user_a = least(new.blocker, new.blocked)
    and f.user_b = greatest(new.blocker, new.blocked);
  return null;
end
$$;

create trigger blocks_after_insert
after insert on public.blocks
for each row execute function private.blocks_after_insert();

-- ---------------------------------------------------------------------------
-- Row rules
-- ---------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.friendships enable row level security;
alter table public.blocks enable row level security;

revoke all on public.profiles, public.friendships, public.blocks from public, anon, authenticated;
grant all on public.profiles, public.friendships, public.blocks to service_role;

-- profiles: any signed-in user who is not blocked (either way) reads; the owner writes.
grant select on public.profiles to authenticated;
grant insert (id, handle, display_name, avatar_path, adult_confirmed_at, consent_at)
  on public.profiles to authenticated;
-- id is in the update list only so that an upsert (insert ... on conflict do
-- update) works; the trigger refuses any change to it.
grant update (id, handle, display_name, avatar_path, adult_confirmed_at, consent_at)
  on public.profiles to authenticated;

create policy profiles_read on public.profiles
for select to authenticated
using (
  id = (select auth.uid())
  or not private.blocked_between((select auth.uid()), id)
);

create policy profiles_insert_own on public.profiles
for insert to authenticated
with check (id = (select auth.uid()));

create policy profiles_update_own on public.profiles
for update to authenticated
using (id = (select auth.uid()))
with check (id = (select auth.uid()));

-- friendships: the two people read; the requester inserts pending; only the
-- other one accepts; either deletes.
grant select, delete on public.friendships to authenticated;
grant insert (user_a, user_b, requested_by) on public.friendships to authenticated;
grant update (status) on public.friendships to authenticated;

create policy friendships_read on public.friendships
for select to authenticated
using ((select auth.uid()) in (user_a, user_b));

create policy friendships_request on public.friendships
for insert to authenticated
with check (
  requested_by = (select auth.uid())
  and (select auth.uid()) in (user_a, user_b)
  and status = 'pending'
  and not private.blocked_between(user_a, user_b)
);

create policy friendships_accept on public.friendships
for update to authenticated
using (
  (select auth.uid()) in (user_a, user_b)
  and requested_by <> (select auth.uid())
  and status = 'pending'
)
with check (
  (select auth.uid()) in (user_a, user_b)
  and requested_by <> (select auth.uid())
  and status = 'accepted'
);

create policy friendships_remove on public.friendships
for delete to authenticated
using ((select auth.uid()) in (user_a, user_b));

-- blocks: the blocker only. The blocked person can never see the row.
grant select, delete on public.blocks to authenticated;
grant insert (blocker, blocked) on public.blocks to authenticated;

create policy blocks_read on public.blocks
for select to authenticated
using (blocker = (select auth.uid()));

create policy blocks_insert on public.blocks
for insert to authenticated
with check (blocker = (select auth.uid()));

create policy blocks_remove on public.blocks
for delete to authenticated
using (blocker = (select auth.uid()));
