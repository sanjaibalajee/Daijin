-- Part 8. A visit friends have read once is taken back from them, always.
--
-- visible_at moves two hours ahead when a visit comes back after a delete or
-- gets another picture. Deleted or hidden inside those two hours it looked
-- like a visit no friend had ever read, and their phones, which still held the
-- first version, were never told. was_visible remembers.

alter table public.visits
  -- Friends could read this row at some time. Only the trigger sets it: it is
  -- in no grant a phone has.
  add column was_visible boolean not null default false;

alter table public.visits disable trigger visits_before_write;
update public.visits
set was_visible = visible_at <= coalesce(deleted_at, now());
alter table public.visits enable trigger visits_before_write;

create function private.visits_once_visible()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  moment timestamptz := clock_timestamp();
begin
  if tg_op = 'INSERT' then
    new.was_visible := false;
    return new;
  end if;
  new.was_visible := old.was_visible or (old.deleted_at is null and old.visible_at <= moment);
  -- visits_before_write has just decided by visible_at alone.
  if new.was_visible and old.deleted_at is null and new.deleted_at is not null then
    new.visible_at := new.deleted_at;
  end if;
  return new;
end
$$;

-- Triggers run in the order of their names: this one after visits_before_write.
create trigger visits_once_visible
before insert or update on public.visits
for each row execute function private.visits_once_visible();

create or replace function private.friend_tombstones(since timestamptz)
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
    and (v.was_visible or v.visible_at <= coalesce(v.deleted_at, v.hidden_at))
    and private.can_see(v.user_id);
$$;

revoke all on function private.visits_once_visible() from public, anon, authenticated;
