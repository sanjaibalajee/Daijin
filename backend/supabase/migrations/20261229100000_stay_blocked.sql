-- Daijin places server, part 17: a block and a suspension outlive an account.
--
-- Nothing else needs this part. README.md, "Blocks and suspensions that stay",
-- says how to leave it out, and what the pages on the web must say with it.
--
-- Somebody suspended or blocked could delete the account, sign in with the same
-- Apple Account a minute later and be a new person. Now a mark of them stays:
-- the SHA-256 of the identifier Apple gives this person for our apps. When it
-- comes back with a new profile, the suspension and the blocks are there again.
--
--   * No name, handle, picture or words, and not the identifier itself.
--   * Nothing at all of anybody who was neither suspended nor blocked.
--   * A block is forgotten after a year, or when whoever blocked deletes their
--     own account. A suspension stays until the owner lifts it.

create table private.kept_suspensions (
  mark text primary key check (mark ~ '^[0-9a-f]{64}$'),
  reason text not null,
  kept_at timestamptz not null default now()
);
create table private.kept_blocks (
  mark text not null check (mark ~ '^[0-9a-f]{64}$'),
  blocker uuid not null references public.profiles (id) on delete cascade,
  -- When the account that was blocked went.
  kept_at timestamptz not null default now(),
  primary key (mark, blocker)
);
create index kept_blocks_blocker_idx on private.kept_blocks (blocker);
alter table private.kept_suspensions enable row level security;
alter table private.kept_blocks enable row level security;
revoke all on private.kept_suspensions, private.kept_blocks from public, anon, authenticated;
grant select, insert, update, delete on private.kept_suspensions, private.kept_blocks to service_role;

-- Null for somebody who didn't come through Apple.
create function private.apple_mark(person uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select encode(sha256(convert_to(i.provider_id, 'UTF8')), 'hex')
  from auth.identities i
  where i.user_id = person and i.provider = 'apple'
  order by i.provider_id
  limit 1;
$$;

create function private.keep_marks()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  theirs text := private.apple_mark(old.id);
begin
  if theirs is not null then
    insert into private.kept_suspensions (mark, reason)
    select theirs, s.reason from private.suspended s where s.user_id = old.id
    on conflict on constraint kept_suspensions_pkey do nothing;
    insert into private.kept_blocks (mark, blocker)
    select theirs, k.blocker from public.blocks k where k.blocked = old.id
    on conflict on constraint kept_blocks_pkey do nothing;
  end if;
  return old;
end
$$;
-- `delete-account` removes the profile, and with it the blocks, before the
-- user. The dashboard removes the user, and with it Apple's identifier, before
-- the profile. So both are asked while everything is still there.
create trigger keep_marks before delete on public.profiles
for each row execute function private.keep_marks();
create trigger keep_marks before delete on auth.users
for each row execute function private.keep_marks();

-- The same person with a new profile. The blocks first: nobody suspended may
-- write one.
create function private.restore_marks()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  theirs text := private.apple_mark(new.id);
begin
  if theirs is null then
    return null;
  end if;
  insert into public.blocks (blocker, blocked)
  select k.blocker, new.id from private.kept_blocks k
  where k.mark = theirs and k.blocker <> new.id and k.kept_at > now() - interval '1 year'
  on conflict on constraint blocks_pkey do nothing;
  delete from private.kept_blocks k where k.mark = theirs;
  insert into private.suspended (user_id, reason, suspended_at)
  select new.id, s.reason, s.kept_at from private.kept_suspensions s where s.mark = theirs
  on conflict on constraint suspended_pkey do nothing;
  delete from private.kept_suspensions s where s.mark = theirs;
  return null;
end
$$;
create trigger restore_marks after insert on public.profiles
for each row execute function private.restore_marks();

-- As in part 15, but only the caller's own blocks count. Those that come back
-- are other people's, and must not use up the day of whoever returns.
drop trigger z_count on public.blocks;
create trigger z_count after insert on public.blocks
for each row when (new.blocker = auth.uid()) execute function private.count_write('blocks');

-- The two places part 16 left for this.
create or replace function private.export_more()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('blocks_kept_after_the_account_went', coalesce((
    select jsonb_agg(jsonb_build_object('since', k.kept_at, 'until', k.kept_at + interval '1 year') order by k.kept_at)
    from private.kept_blocks k where k.blocker = (select auth.uid())
  ), '[]'::jsonb));
$$;

create or replace function private.purge_more()
returns void
language sql
security definer
set search_path = ''
as $$
  delete from private.kept_blocks k where k.kept_at <= now() - interval '1 year';
$$;

revoke all on function private.apple_mark(uuid), private.keep_marks(), private.restore_marks() from public, anon, authenticated;
