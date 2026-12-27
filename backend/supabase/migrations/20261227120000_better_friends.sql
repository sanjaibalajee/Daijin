-- Daijin places server, part 9: what the audit of the social side asked for.
--
--   1  A second reaction: "I want to go". One of each kind per person and visit.
--   2  A handle is checked by asking about that handle, not by searching.
--   3  A handle can change once in 30 days, and a handle given up is held for
--      90 days for the person who had it, so nobody can step into their name.
--   4  Taking back your own request lets you ask again. Only an answer of "no"
--      makes you wait.

-- ===========================================================================
-- 1. Two reactions
-- ===========================================================================
alter table public.reactions drop constraint reactions_kind_check;
alter table public.reactions add constraint reactions_kind_check check (kind in ('paw', 'want'));
alter table public.reactions drop constraint reactions_pkey;
alter table public.reactions add primary key (visit_id, user_id, kind);

-- ===========================================================================
-- 2, 3. Handles
-- ===========================================================================
insert into private.limits (name, value) values
  ('handle_checks_per_day', 500),
  ('handle_change_wait_days', 30),
  ('handle_hold_days', 90);

-- Handles people gave up. Gone with the account.
create table private.old_handles (
  handle extensions.citext primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  released_at timestamptz not null default now()
);
create index old_handles_user_idx on private.old_handles (user_id, released_at);
alter table private.old_handles enable row level security;
revoke all on private.old_handles from public, anon, authenticated;
grant select, insert, update, delete on private.old_handles to service_role;

create function private.handle_is_held(wanted text, me uuid)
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
  );
$$;

-- The first change is free: a name typed in a hurry while joining.
create function private.handle_must_wait(me uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.old_handles o
    where o.user_id = me
      and o.released_at > now() - make_interval(days => coalesce(private.cap('handle_change_wait_days'), 0))
  );
$$;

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

-- After the row is in, so a change that failed for another reason holds nothing.
create function private.profiles_keep_old_handle()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.handle::text is distinct from old.handle::text then
    delete from private.old_handles o
    where (o.handle = new.handle and o.user_id = new.id)
      or o.released_at < now() - make_interval(days => coalesce(private.cap('handle_hold_days'), 0));
    insert into private.old_handles as o (handle, user_id, released_at)
    values (old.handle, new.id, now())
    on conflict on constraint old_handles_pkey do update set user_id = excluded.user_id, released_at = excluded.released_at;
  end if;
  return null;
end
$$;

create trigger profiles_keep_old_handle
after update on public.profiles
for each row execute function private.profiles_keep_old_handle();

-- 'free', 'taken', 'not_allowed', 'too_soon' (the caller changed theirs in the
-- last 30 days) or 'yours'. Says about a handle only what trying it would.
create function public.handle_status(wanted text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  asked text := lower(btrim(coalesce(wanted, '')));
  mine text;
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if asked !~ '^[a-z0-9_]{3,20}$' then
    return 'not_allowed';
  end if;
  perform private.spend('handle_checks');
  select p.handle::text into mine from public.profiles p where p.id = me;
  if mine = asked then
    return 'yours';
  end if;
  if private.has_banned_word(asked, 'handle') then
    return 'not_allowed';
  end if;
  if exists (select 1 from public.profiles p where p.handle = asked::extensions.citext) or private.handle_is_held(asked, me) then
    return 'taken';
  end if;
  if mine is not null and private.handle_must_wait(me) then
    return 'too_soon';
  end if;
  return 'free';
end
$$;
revoke all on function public.handle_status(text) from public, anon;
grant execute on function public.handle_status(text) to authenticated;

-- ===========================================================================
-- 4. Taking back a request
-- ===========================================================================
-- Forgets that the caller asked, while the request is still unanswered. The
-- day's limit on requests still counts it.
create function private.forget_ask(other uuid)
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
    and f.status = 'pending'
    and f.requested_by = (select auth.uid());
$$;

create or replace function public.remove_friend(other uuid)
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
  perform private.forget_ask(other);
  delete from public.friendships f
  where f.user_a = least(me, other)
    and f.user_b = greatest(me, other);
  get diagnostics changed = row_count;
  return changed > 0;
end
$$;

-- Trigger functions and helpers are for the server, not to be called.
revoke all on function private.handle_is_held(text, uuid), private.handle_must_wait(uuid), private.profiles_keep_old_handle() from public, anon, authenticated;
revoke all on function private.forget_ask(uuid) from public, anon;
grant execute on function private.forget_ask(uuid) to authenticated;
