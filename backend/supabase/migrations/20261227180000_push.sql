-- Daijin places server, part 13: telling a phone that something happened.
--
-- Triggers write one line into an outbox for each thing worth telling. The
-- function `push` asks for what is due, once a minute, sends it through Apple
-- and says how it went. A line holds who, whom, what kind, and the identifier
-- of the thing: never a place, never a word of a note or a reply.
--
-- Everything is asked again when a line is due: whether it is still so,
-- whether the two are still friends, whether the visit can be read by the one
-- who would hear of it. So a paw taken back, a friend blocked, or a visit kept
-- for close friends meanwhile is never told.
--
--   * A new visit is told when it has become visible, not before.
--   * Paws and wants wait ten minutes, so ten of them are one notice.
--   * In somebody's quiet hours nothing is sent. It waits, and is one notice
--     of each kind in the morning.

-- ===========================================================================
-- What each person wants to hear
-- ===========================================================================
create table public.notice_choices (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  -- The kinds that are off.
  off text[] not null default '{}'
    check (off <@ array['requests', 'paws', 'wants', 'plans', 'notes', 'replies', 'visits']::text[] and cardinality(off) <= 7),
  -- Friends whose visits are told also while visits are off.
  bells uuid[] not null default '{}' check (cardinality(bells) <= 1000),
  -- Friends whose doings are never told. The phone keeps who is muted; a
  -- notice has to stop here, before it is sent.
  silent uuid[] not null default '{}' check (cardinality(silent) <= 1000),
  -- Minutes after midnight, where the phone is. The same twice is no quiet at all.
  quiet_from smallint not null default 1320 check (quiet_from between 0 and 1439),
  quiet_to smallint not null default 480 check (quiet_to between 0 and 1439),
  time_zone text not null default 'Asia/Kolkata' check (char_length(time_zone) between 1 and 64),
  updated_at timestamptz not null default now()
);
alter table public.notice_choices enable row level security;
revoke all on public.notice_choices from public, anon, authenticated;
grant all on public.notice_choices to service_role;
grant select on public.notice_choices to authenticated;
grant insert (user_id, off, bells, silent, quiet_from, quiet_to, time_zone) on public.notice_choices to authenticated;
grant update (user_id, off, bells, silent, quiet_from, quiet_to, time_zone) on public.notice_choices to authenticated;

create policy notice_choices_read on public.notice_choices
for select to authenticated using (user_id = (select auth.uid()));
create policy notice_choices_insert on public.notice_choices
for insert to authenticated with check (user_id = (select auth.uid()));
create policy notice_choices_update on public.notice_choices
for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create function private.notice_choices_before_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if array_position(new.off, null) is not null or array_position(new.silent, null) is not null
    or array_position(new.bells, null) is not null then
    raise exception 'choices_not_valid' using errcode = '22023';
  end if;
  -- A zone Postgres doesn't know would stop every notice to this person.
  begin
    perform now() at time zone new.time_zone;
  exception when others then
    raise exception 'time_zone_not_valid' using errcode = '22023';
  end;
  new.updated_at := clock_timestamp();
  return new;
end
$$;
create trigger notice_choices_before_write before insert or update on public.notice_choices
for each row execute function private.notice_choices_before_write();
create trigger a_refuse_suspended before insert or update or delete on public.notice_choices
for each statement execute function private.refuse_suspended();

create function private.is_quiet(person uuid, moment timestamptz)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  c public.notice_choices%rowtype;
  clock time;
  minute integer;
begin
  select * into c from public.notice_choices x where x.user_id = person;
  if not found then
    c.quiet_from := 1320;
    c.quiet_to := 480;
    c.time_zone := 'Asia/Kolkata';
  end if;
  clock := (moment at time zone c.time_zone)::time;
  minute := extract(hour from clock)::integer * 60 + extract(minute from clock)::integer;
  return case
    when c.quiet_from <= c.quiet_to then minute >= c.quiet_from and minute < c.quiet_to
    else minute >= c.quiet_from or minute < c.quiet_to
  end;
end
$$;

-- A phone that changed hands: its token goes with whoever signed in last.
-- Otherwise a sign-out that never reached the server would show one person's
-- notices to another.
create function private.push_tokens_one_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.push_tokens p
  where p.apns_token = new.apns_token and (p.user_id, p.device_id) <> (new.user_id, new.device_id);
  return null;
end
$$;
create index push_tokens_token_idx on public.push_tokens (apns_token);
create trigger push_tokens_one_owner after insert or update of apns_token on public.push_tokens
for each row execute function private.push_tokens_one_owner();

-- ===========================================================================
-- The outbox
-- ===========================================================================
create table private.push_outbox (
  id bigint generated always as identity primary key,
  reader_id uuid not null references public.profiles (id) on delete cascade,
  actor_id uuid not null references public.profiles (id) on delete cascade,
  kind text not null check (kind in (
    'request', 'friend', 'paw', 'want', 'plan_asked', 'plan_in', 'plan_out', 'plan_settled', 'plan_cancelled',
    'note', 'note_thanked', 'reply', 'visit'
  )),
  -- The visit, the plan, the note, or the person. For a reply, the visit.
  subject uuid not null,
  -- For a reply, the line: it is what the phone knows it by.
  line uuid,
  due_at timestamptz not null default clock_timestamp(),
  created_at timestamptz not null default clock_timestamp(),
  -- Handed to `push`, which may have died since.
  claimed_at timestamptz,
  tries smallint not null default 0,
  -- Kept for a while, so a paw taken back and given again is told once.
  sent_at timestamptz,
  constraint push_outbox_once unique (reader_id, actor_id, kind, subject)
);
create index push_outbox_due_idx on private.push_outbox (due_at) where sent_at is null;
create index push_outbox_actor_idx on private.push_outbox (actor_id);

-- Visits that nobody has been told of yet.
create table private.unannounced (
  visit_id uuid primary key references public.visits (id) on delete cascade
);

alter table private.push_outbox enable row level security;
alter table private.unannounced enable row level security;
revoke all on private.push_outbox, private.unannounced from public, anon, authenticated;

-- `again`: the same thing may be told a second time, as when a plan moves.
create function private.tell(reader uuid, actor uuid, kind text, subject uuid, wait interval default '0', again boolean default false, line uuid default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if reader is null or actor is null or reader = actor then
    return;
  end if;
  insert into private.push_outbox as o (reader_id, actor_id, kind, subject, line, due_at)
  values (reader, actor, tell.kind, tell.subject, tell.line, clock_timestamp() + wait)
  on conflict on constraint push_outbox_once do update
    set due_at = excluded.due_at, created_at = excluded.created_at, line = excluded.line, claimed_at = null, tries = 0, sent_at = null
    where tell.again;
end
$$;

-- ---------------------------------------------------------------------------
-- What fills it
-- ---------------------------------------------------------------------------
create function private.tell_friendship()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  asked uuid := case when new.requested_by = new.user_a then new.user_b else new.user_a end;
begin
  if tg_op = 'INSERT' and new.status = 'pending' then
    perform private.tell(asked, new.requested_by, 'request', new.requested_by);
  elsif tg_op = 'UPDATE' and old.status = 'pending' and new.status = 'accepted' then
    -- News only to the one who asked.
    perform private.tell(new.requested_by, asked, 'friend', asked);
  end if;
  return null;
end
$$;
create trigger tell_friendship after insert or update of status on public.friendships
for each row execute function private.tell_friendship();

create function private.tell_reaction()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.tell(v.user_id, new.user_id, new.kind, v.id, interval '10 minutes')
  from public.visits v where v.id = new.visit_id;
  return null;
end
$$;
create trigger tell_reaction after insert on public.reactions
for each row execute function private.tell_reaction();

create function private.tell_plan_person()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  maker uuid := (select p.owner_id from public.plans p where p.id = new.plan_id);
begin
  if tg_op = 'INSERT' or new.asked_at is distinct from old.asked_at then
    perform private.tell(new.user_id, maker, 'plan_asked', new.plan_id, again => true);
  elsif new.answer is not null and new.answer is distinct from old.answer then
    perform private.tell(maker, new.user_id, 'plan_' || new.answer, new.plan_id, again => true);
  end if;
  return null;
end
$$;
create trigger tell_plan_person after insert or update of asked_at, answer on public.plan_people
for each row execute function private.tell_plan_person();

create function private.tell_plan()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.tell(x.user_id, new.owner_id, 'plan_' || new.status, new.id)
  from public.plan_people x
  where x.plan_id = new.id and x.left_at is null;
  return null;
end
$$;
create trigger tell_plan after update of status on public.plans
for each row when (new.status is distinct from old.status and new.status in ('settled', 'cancelled'))
execute function private.tell_plan();

create function private.tell_note()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    perform private.tell(new.reader_id, new.author_id, 'note', new.id);
  elsif old.thanked_at is null and new.thanked_at is not null then
    perform private.tell(new.author_id, new.reader_id, 'note_thanked', new.id);
  end if;
  return null;
end
$$;
create trigger tell_note after insert or update of thanked_at on public.left_notes
for each row execute function private.tell_note();

create function private.tell_reply()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Between two people, the visit's author and one friend: whoever didn't write it.
  perform private.tell(
    case when new.sender_id = new.guest_id then v.user_id else new.guest_id end, new.sender_id, 'reply', v.id, again => true, line => new.id
  )
  from public.visits v where v.id = new.visit_id;
  return null;
end
$$;
create trigger tell_reply after insert on public.replies
for each row execute function private.tell_reply();

create function private.tell_visit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.unannounced (visit_id) values (new.id) on conflict do nothing;
  return null;
end
$$;
create trigger tell_visit after insert on public.visits
for each row when (new.deleted_at is null)
execute function private.tell_visit();

-- ===========================================================================
-- What is still so, when it is due
-- ===========================================================================
-- can_see() and visit_readable() answer for the caller. Here nobody is signed
-- in, so these two ask the same of two people by name.
create function private.are_friends(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
      select 1 from public.friendships f
      where f.user_a = least(a, b) and f.user_b = greatest(a, b) and f.status = 'accepted'
    )
    and not exists (select 1 from public.blocks k where (k.blocker = a and k.blocked = b) or (k.blocker = b and k.blocked = a))
    and not exists (select 1 from private.suspended s where s.user_id in (a, b));
$$;

create function private.visit_readable_by(viewer uuid, visit uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.visits v
    where v.id = visit
      and v.deleted_at is null
      and (
        v.user_id = viewer
        or (
          v.hidden_at is null
          and v.visible_at <= clock_timestamp()
          and (v.audience = 'friends' or exists (select 1 from public.close_friends c where c.owner_id = v.user_id and c.friend_id = viewer))
          and private.are_friends(viewer, v.user_id)
        )
      )
  );
$$;

create function private.still_so(o private.push_outbox)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if o.kind = 'request' then
    return exists (
      select 1 from public.friendships f
      where f.user_a = least(o.reader_id, o.actor_id) and f.user_b = greatest(o.reader_id, o.actor_id)
        and f.status = 'pending' and f.requested_by = o.actor_id
    ) and not exists (select 1 from private.suspended s where s.user_id in (o.reader_id, o.actor_id));
  end if;
  if not private.are_friends(o.reader_id, o.actor_id) then
    return false;
  end if;
  return case
    when o.kind = 'friend' then true
    when o.kind in ('paw', 'want') then
      exists (select 1 from public.reactions r where r.visit_id = o.subject and r.user_id = o.actor_id and r.kind = o.kind)
    when o.kind = 'visit' then private.visit_readable_by(o.reader_id, o.subject)
    when o.kind = 'reply' then
      exists (select 1 from public.replies r where r.id = o.line) and private.visit_readable_by(o.reader_id, o.subject)
        and private.visit_readable_by(o.actor_id, o.subject)
    when o.kind = 'note' then
      exists (select 1 from public.left_notes n where n.id = o.subject and n.opened_at is null)
        and not exists (select 1 from public.reports r where r.reporter = o.reader_id and r.target_type = 'note' and r.target_id = o.subject)
    when o.kind = 'note_thanked' then exists (select 1 from public.left_notes n where n.id = o.subject)
    when o.kind = 'plan_asked' then exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.reader_id
      where p.id = o.subject and p.status = 'open' and p.starts_at > now() and x.answer is null and x.left_at is null
    )
    when o.kind in ('plan_in', 'plan_out') then exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.actor_id
      where p.id = o.subject and p.status <> 'cancelled' and p.starts_at > now() and 'plan_' || x.answer = o.kind and x.left_at is null
    )
    else exists (
      select 1 from public.plans p join public.plan_people x on x.plan_id = p.id and x.user_id = o.reader_id
      where p.id = o.subject and 'plan_' || p.status = o.kind and p.starts_at > now() and x.left_at is null
    )
  end;
end
$$;

-- Which switch a kind belongs to.
create function private.notice_group(kind text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when kind in ('request', 'friend') then 'requests'
    when kind = 'paw' then 'paws'
    when kind = 'want' then 'wants'
    when kind like 'plan\_%' then 'plans'
    when kind in ('note', 'note_thanked') then 'notes'
    when kind = 'reply' then 'replies'
    else 'visits'
  end;
$$;

-- Visits that have become visible go to everybody who can read them now. One
-- that is old news, such as a year of visits shared on the first day, is not told.
create function private.announce_visits()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  seen record;
begin
  for seen in
    select v.id, v.user_id, v.deleted_at is null and v.hidden_at is null and v.visited_at > now() - interval '2 days' as is_news
    from private.unannounced u
    join public.visits v on v.id = u.visit_id
    where v.deleted_at is not null or v.visible_at <= clock_timestamp()
    order by v.visible_at
    limit 500
    for update of u skip locked
  loop
    if seen.is_news then
      perform private.tell(x.id, seen.user_id, 'visit', seen.id)
      from (
        select case when f.user_a = seen.user_id then f.user_b else f.user_a end as id
        from public.friendships f
        where seen.user_id in (f.user_a, f.user_b) and f.status = 'accepted'
      ) x
      where private.visit_readable_by(x.id, seen.id);
    end if;
    delete from private.unannounced u where u.visit_id = seen.id;
  end loop;
end
$$;

-- ===========================================================================
-- For the function `push`, and nobody else
-- ===========================================================================

-- Whether somebody wants to hear of this kind from this friend. Muted counts
-- most, then a friend's bell, then the kinds that are off.
create function private.is_wanted(reader uuid, what text, actor uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select not exists (
    select 1 from public.notice_choices c
    where c.user_id = reader and (
      actor = any (c.silent)
      or (private.notice_group(what) = any (c.off) and not (what = 'visit' and actor = any (c.bells)))
    )
  )
$$;

-- What to send now, one entry for each person and kind, however much there was:
-- [{ids, kind, count, people, names, about, tokens: [{token, environment}]}]
--
--   names   The first three who did it, as they call themselves.
--   people  How many they are.
--   about   The identifier the phone knows the thing by, when it is one thing.
create function public.claim_pushes(p_limit integer default 200)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  answer jsonb;
begin
  -- One at a time: two would each take half of ten paws.
  if not pg_try_advisory_xact_lock(hashtextextended('claim_pushes', 13)) then
    return '[]'::jsonb;
  end if;
  perform private.announce_visits();

  delete from private.push_outbox o
  where o.sent_at < now() - interval '30 days'
    or (o.sent_at is null and (o.created_at < now() - interval '2 days' or o.tries >= 5));
  -- What nobody wants to hear, or has no phone to hear it on.
  delete from private.push_outbox o
  where o.sent_at is null and o.due_at <= clock_timestamp()
    and (
      not exists (select 1 from public.push_tokens p where p.user_id = o.reader_id)
      or not private.is_wanted(o.reader_id, o.kind, o.actor_id)
      or not private.still_so(o)
    );

  with due as (
    -- With one of a kind due, the others of that kind go along.
    select o.reader_id, o.kind
    from private.push_outbox o
    where o.sent_at is null
      and o.due_at <= clock_timestamp()
      and (o.claimed_at is null or o.claimed_at < clock_timestamp() - interval '5 minutes')
    group by o.reader_id, o.kind
    having not private.is_quiet(o.reader_id, clock_timestamp())
    order by min(o.due_at)
    limit least(greatest(coalesce(p_limit, 200), 1), 500)
  ),
  taken as (
    update private.push_outbox o
    set claimed_at = clock_timestamp(), tries = o.tries + 1
    from due d
    where o.reader_id = d.reader_id and o.kind = d.kind and o.sent_at is null
      and (o.claimed_at is null or o.claimed_at < clock_timestamp() - interval '5 minutes')
      and (o.due_at <= clock_timestamp() or (
        private.still_so(o)
        and private.is_wanted(o.reader_id, o.kind, o.actor_id)
      ))
    returning o.*
  ),
  people as (
    select t.reader_id, t.kind, t.actor_id, min(t.created_at) as first_at
    from taken t group by t.reader_id, t.kind, t.actor_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'ids', g.ids,
    'kind', g.kind,
    'count', g.n,
    'people', (select count(*) from people p where p.reader_id = g.reader_id and p.kind = g.kind),
    'names', (
      select jsonb_agg(x.display_name order by x.first_at, x.actor_id)
      from (
        select p.actor_id, p.first_at, pr.display_name
        from people p join public.profiles pr on pr.id = p.actor_id
        where p.reader_id = g.reader_id and p.kind = g.kind
        order by p.first_at, p.actor_id
        limit 3
      ) x
    ),
    'about', case when g.n = 1 then g.about end,
    'tokens', (
      select jsonb_agg(jsonb_build_object('token', p.apns_token, 'environment', p.environment) order by p.device_id)
      from public.push_tokens p where p.user_id = g.reader_id
    )
  )), '[]'::jsonb)
  into answer
  from (
    select t.reader_id, t.kind, count(*) as n, jsonb_agg(t.id order by t.id) as ids,
      min(case t.kind
        when 'request' then 'ask.' || t.subject
        when 'visit' then 'visit.' || t.subject
        when 'friend' then 'friend.' || t.subject
        when 'paw' then 'paw.' || t.subject || '.' || t.actor_id
        when 'want' then 'want.' || t.subject || '.' || t.actor_id
        when 'reply' then 'reply.' || t.line
        when 'note' then 'note.' || t.subject
        when 'note_thanked' then 'note.thanks.' || t.subject
        when 'plan_in' then 'plan.answer.' || t.subject || '.' || t.actor_id || '.in'
        when 'plan_out' then 'plan.answer.' || t.subject || '.' || t.actor_id || '.out'
        else replace(t.kind, '_', '.') || '.' || t.subject
      end) as about
    from taken t
    group by t.reader_id, t.kind
  ) g;
  return answer;
end
$$;

-- How it went. What failed is tried again in five minutes, five times in all.
-- A dead token goes, unless the phone has registered it anew since it was used.
create function public.finish_pushes(p_sent bigint[], p_dead text[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update private.push_outbox o set sent_at = clock_timestamp()
  where o.id = any (coalesce(p_sent, '{}')) and o.sent_at is null and o.claimed_at is not null;
  delete from public.push_tokens p
  where p.apns_token = any (coalesce(p_dead, '{}')) and p.updated_at < clock_timestamp() - interval '1 minute';
end
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
revoke all on function
  private.notice_choices_before_write(), private.is_quiet(uuid, timestamptz), private.push_tokens_one_owner(),
  private.tell(uuid, uuid, text, uuid, interval, boolean, uuid), private.tell_friendship(), private.tell_reaction(),
  private.tell_plan_person(), private.tell_plan(), private.tell_note(), private.tell_reply(), private.tell_visit(),
  private.are_friends(uuid, uuid), private.visit_readable_by(uuid, uuid), private.still_so(private.push_outbox),
  private.notice_group(text), private.is_wanted(uuid, text, uuid), private.announce_visits(),
  public.claim_pushes(integer), public.finish_pushes(bigint[], text[])
from public, anon, authenticated;
grant execute on function public.claim_pushes(integer), public.finish_pushes(bigint[], text[]) to service_role;
