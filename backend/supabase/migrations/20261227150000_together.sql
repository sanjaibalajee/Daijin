-- Daijin places server, part 10: together.
--
--   1  Plans: one to three places, one time, up to eleven friends.
--   2  Notes left at a place for one friend, sealed until they have been there.
--   3  Replies: private lines about one visit, between its author and one friend.
--   4  Favourites: up to four places on a profile.
--   5  together(): all of it in one answer, whole each time.
--   6  Suspending someone, for the owner.
--
-- Nothing here holds what anything cost or where anyone is now. A plan says
-- where people mean to go, to the people asked and nobody else.
--
-- No phone reads or writes these tables. The functions below are the only
-- door: a rule such as "the writer isn't told that the note was opened" is
-- about a column, and row rules can't say that.

-- ===========================================================================
-- Tables
-- ===========================================================================
insert into private.limits (name, value) values
  ('plans_per_day', 20),
  ('notes_per_day', 20),
  ('replies_per_day', 200);

create table public.plans (
  id uuid primary key,
  owner_id uuid not null references public.profiles (id) on delete cascade,
  starts_at timestamptz not null,
  status text not null default 'open' check (status in ('open', 'settled', 'cancelled')),
  -- One of the plan's options. Set only by settle_plan(), which checks that.
  settled_option_id uuid,
  created_at timestamptz not null default now(),
  -- When the maker last changed, settled or called it off. Answers don't move it.
  updated_at timestamptz not null default now(),
  constraint plans_settled_has_option check ((status = 'settled') = (settled_option_id is not null))
);
create index plans_owner_idx on public.plans (owner_id);
create index plans_starts_idx on public.plans (starts_at);

-- place_label, lat and lng are the maker's own and kept only at an Apple
-- place, as with a visit. The same three in left_notes and favourites.
create table public.plan_options (
  id uuid primary key,
  plan_id uuid not null references public.plans (id) on delete cascade,
  position integer not null check (position between 0 and 2),
  place_id uuid not null references public.places (id),
  place_label text check (char_length(place_label) between 1 and 80),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  constraint plan_options_coordinate_whole check ((lat is null) = (lng is null))
);
create index plan_options_plan_idx on public.plan_options (plan_id);
create index plan_options_place_idx on public.plan_options (place_id);

-- The maker is one of them, and is in.
create table public.plan_people (
  plan_id uuid not null references public.plans (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  answer text check (answer in ('in', 'out')),
  asked_at timestamptz not null default now(),
  answered_at timestamptz,
  -- They took themselves out. The row stays, so an older copy of the plan on
  -- the maker's phone can't put them back.
  left_at timestamptz,
  primary key (plan_id, user_id)
);
create index plan_people_user_idx on public.plan_people (user_id);

create table public.plan_votes (
  option_id uuid not null references public.plan_options (id) on delete cascade,
  plan_id uuid not null,
  user_id uuid not null,
  primary key (option_id, user_id),
  foreign key (plan_id, user_id) references public.plan_people (plan_id, user_id) on delete cascade
);
create index plan_votes_person_idx on public.plan_votes (plan_id, user_id);

create table public.left_notes (
  id uuid primary key,
  author_id uuid not null references public.profiles (id) on delete cascade,
  reader_id uuid not null references public.profiles (id) on delete cascade,
  place_id uuid not null references public.places (id),
  place_label text check (char_length(place_label) between 1 and 80),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  text text not null check (char_length(text) between 1 and 140),
  created_at timestamptz not null default now(),
  -- For the reader's other phone. The writer never gets it: it would say
  -- "they are there now", also of a visit the reader keeps to themselves.
  opened_at timestamptz,
  thanked_at timestamptz,
  constraint left_notes_not_self check (author_id <> reader_id),
  constraint left_notes_thanked_after_opening check (thanked_at is null or opened_at is not null),
  constraint left_notes_coordinate_whole check ((lat is null) = (lng is null))
);
create index left_notes_author_idx on public.left_notes (author_id);
create index left_notes_reader_idx on public.left_notes (reader_id);
create index left_notes_place_idx on public.left_notes (place_id);

create table public.replies (
  id uuid primary key,
  visit_id uuid not null references public.visits (id) on delete cascade,
  -- The one of the two who isn't the visit's author.
  guest_id uuid not null references public.profiles (id) on delete cascade,
  sender_id uuid not null references public.profiles (id) on delete cascade,
  text text not null check (char_length(text) between 1 and 200),
  created_at timestamptz not null default now()
);
create index replies_visit_idx on public.replies (visit_id);
create index replies_guest_idx on public.replies (guest_id);
create index replies_sender_idx on public.replies (sender_id);

create table public.favourites (
  user_id uuid not null references public.profiles (id) on delete cascade,
  position integer not null check (position between 0 and 3),
  place_id uuid not null references public.places (id),
  place_label text check (char_length(place_label) between 1 and 80),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  primary key (user_id, position),
  constraint favourites_once unique (user_id, place_id),
  constraint favourites_coordinate_whole check ((lat is null) = (lng is null))
);
create index favourites_place_idx on public.favourites (place_id);

-- People the owner suspended. Outlives the profile, not the account.
create table private.suspended (
  user_id uuid primary key references auth.users (id) on delete cascade,
  reason text not null check (char_length(reason) between 1 and 500),
  suspended_at timestamptz not null default now()
);

alter table public.plans enable row level security;
alter table public.plan_options enable row level security;
alter table public.plan_people enable row level security;
alter table public.plan_votes enable row level security;
alter table public.left_notes enable row level security;
alter table public.replies enable row level security;
alter table public.favourites enable row level security;
alter table private.suspended enable row level security;

revoke all on public.plans, public.plan_options, public.plan_people, public.plan_votes, public.left_notes,
  public.replies, public.favourites from public, anon, authenticated;
revoke all on private.suspended from public, anon, authenticated;
grant all on public.plans, public.plan_options, public.plan_people, public.plan_votes, public.left_notes,
  public.replies, public.favourites to service_role;

-- ===========================================================================
-- What the functions share
-- ===========================================================================

-- The caller, who must have a profile.
create function private.me_with_profile()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  if not exists (select 1 from public.profiles p where p.id = me) then
    raise exception 'profile_required' using errcode = '42501';
  end if;
  return me;
end
$$;

-- Those of `wanted` who are the caller's friends now. Holds the friendships
-- until the call is done, so that ending one waits, and then finds what this
-- call wrote and removes it.
create function private.friends_among(wanted uuid[])
returns uuid[]
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
  found uuid[];
begin
  perform 1
  from public.friendships f
  where f.status = 'accepted'
    and ((f.user_a = me and f.user_b = any (wanted)) or (f.user_b = me and f.user_a = any (wanted)))
  order by f.user_a, f.user_b
  for share;
  select coalesce(array_agg(w.id), '{}') into found
  from (select distinct unnest(wanted) as id) w
  where w.id <> me and private.can_see(w.id);
  return found;
end
$$;

-- A line someone wrote: trimmed, not empty, not too long, no blocked word.
create function private.clean_line(value text, longest integer)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  line text := btrim(coalesce(value, ''), E' \t\r\n');
begin
  if char_length(line) not between 1 and longest then
    raise exception 'text_length' using errcode = '22023';
  end if;
  if private.has_banned_word(line, 'text') then
    raise exception 'text_not_allowed' using errcode = '23514';
  end if;
  return line;
end
$$;

-- A place as the caller may name it, with what they may say beside it. At
-- anything but an Apple place the label and the spot are dropped unread.
create function private.clean_spot(p_place uuid, p_label text, p_lat double precision, p_lng double precision)
returns table (place_id uuid, place_label text, lat double precision, lng double precision)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  label text := nullif(btrim(regexp_replace(coalesce(p_label, ''), '\s+', ' ', 'g')), '');
begin
  if p_place is null or not private.place_usable(p_place) then
    raise exception 'place_not_found' using errcode = 'P0002';
  end if;
  if (select p.provider from public.places p where p.id = p_place) <> 'apple' then
    return query select p_place, null::text, null::double precision, null::double precision;
    return;
  end if;
  if char_length(label) > 80 or (p_lat is null) <> (p_lng is null) then
    raise exception 'place_not_valid' using errcode = '22023';
  end if;
  if label is not null and private.has_banned_word(label, 'text') then
    raise exception 'text_not_allowed' using errcode = '23514';
  end if;
  return query select p_place, label, p_lat, p_lng;
end
$$;

-- One call at a time for one identifier. A phone that lost the answer sends
-- the same again, perhaps while the first is still being written.
create function private.hold(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_id is null then
    raise exception 'id_required' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_id::text, 10));
end
$$;

-- ===========================================================================
-- 1. Plans
-- ===========================================================================

-- Makes a plan, or changes one of the caller's own while it is open. The same
-- plan sent twice is one plan.
--
--   p_options  [{id, place_id, place_label, lat, lng}], one to three, in order.
--              An option keeps its votes for as long as its id is there.
--   p_people   One to eleven friends. Anyone who isn't a friend is left out;
--              with nobody left there is no plan.
--
-- Another time is another question: everyone but the maker is asked again.
create function public.save_plan(p_plan uuid, p_starts_at timestamptz, p_options jsonb, p_people uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  asked uuid[] := array(select distinct x from unnest(p_people) x where x is not null and x <> me);
  friends uuid[];
  ids uuid[];
  existing public.plans%rowtype;
  is_new boolean;
  is_same boolean;
  is_moved boolean;
  before jsonb;
  after jsonb;
  item record;
  spot record;
begin
  perform private.hold(p_plan);
  if p_starts_at is null or p_options is null or jsonb_typeof(p_options) <> 'array'
    or jsonb_array_length(p_options) not between 1 and 3 then
    raise exception 'plan_not_valid' using errcode = '22023';
  end if;
  ids := array(select (o.value ->> 'id')::uuid from jsonb_array_elements(p_options) with ordinality o (value, n) order by o.n);
  if array_position(ids, null) is not null or (select count(distinct x) from unnest(ids) x) <> cardinality(ids) then
    raise exception 'plan_not_valid' using errcode = '22023';
  end if;
  if cardinality(asked) not between 1 and 11 then
    raise exception 'plan_people' using errcode = '22023';
  end if;

  select * into existing from public.plans p where p.id = p_plan for update;
  is_new := not found;
  if not is_new then
    if existing.owner_id <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    is_same := existing.starts_at = p_starts_at
      and ids = array(select o.id from public.plan_options o where o.plan_id = p_plan order by o.position);
    -- Sent again after its answer was lost, and settled or begun meanwhile.
    if is_same and (existing.status <> 'open' or existing.starts_at <= now()) then
      return;
    end if;
    if existing.status <> 'open' then
      raise exception 'plan_closed' using errcode = '22023';
    end if;
  end if;
  if p_starts_at <= now() or p_starts_at > now() + interval '90 days' then
    raise exception 'plan_time' using errcode = '22023';
  end if;
  if exists (select 1 from public.plan_options o where o.id = any (ids) and o.plan_id <> p_plan) then
    raise exception 'plan_not_valid' using errcode = '22023';
  end if;
  friends := private.friends_among(asked);
  if cardinality(friends) = 0 then
    raise exception 'friend_not_found' using errcode = 'P0002';
  end if;

  if is_new then
    perform private.spend('plans');
    insert into public.plans (id, owner_id, starts_at) values (p_plan, me, p_starts_at);
    insert into public.plan_people (plan_id, user_id, answer, answered_at) values (p_plan, me, 'in', now());
  end if;
  is_moved := not is_new and existing.starts_at <> p_starts_at;

  select jsonb_agg(to_jsonb(o) order by o.position) into before from public.plan_options o where o.plan_id = p_plan;
  delete from public.plan_options o where o.plan_id = p_plan and o.id <> all (ids);
  for item in select o.value, o.n from jsonb_array_elements(p_options) with ordinality o (value, n) loop
    select * into spot from private.clean_spot(
      (item.value ->> 'place_id')::uuid, item.value ->> 'place_label',
      (item.value ->> 'lat')::double precision, (item.value ->> 'lng')::double precision
    );
    insert into public.plan_options as o (id, plan_id, position, place_id, place_label, lat, lng)
    values ((item.value ->> 'id')::uuid, p_plan, item.n - 1, spot.place_id, spot.place_label, spot.lat, spot.lng)
    on conflict on constraint plan_options_pkey do update
      set position = excluded.position, place_id = excluded.place_id, place_label = excluded.place_label, lat = excluded.lat, lng = excluded.lng;
  end loop;
  select jsonb_agg(to_jsonb(o) order by o.position) into after from public.plan_options o where o.plan_id = p_plan;

  delete from public.plan_people p
  where p.plan_id = p_plan and p.user_id <> me and p.left_at is null and p.user_id <> all (friends);
  if is_moved then
    delete from public.plan_votes v where v.plan_id = p_plan and v.user_id <> me;
    update public.plan_people p
    set answer = null, answered_at = null, asked_at = now()
    where p.plan_id = p_plan and p.user_id <> me and p.left_at is null;
  end if;
  insert into public.plan_people (plan_id, user_id)
  select p_plan, x from unnest(friends) x
  on conflict on constraint plan_people_pkey do nothing;

  if not is_new and (is_moved or before is distinct from after) then
    update public.plans p set starts_at = p_starts_at, updated_at = clock_timestamp() where p.id = p_plan;
  end if;
end
$$;

-- In or out, and the places the caller would like, as many as they want. Said
-- again it replaces what was said. The maker is always in, and may vote.
-- Votes count while the plan is open; ids that are no option of it are ignored.
create function public.answer_plan(p_plan uuid, p_answer text, p_votes uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  plan public.plans%rowtype;
begin
  if p_answer is null or p_answer not in ('in', 'out') then
    raise exception 'answer_not_valid' using errcode = '22023';
  end if;
  select p.* into plan from public.plans p where p.id = p_plan for share;
  if not found or not private.can_see(plan.owner_id)
    or not exists (select 1 from public.plan_people x where x.plan_id = p_plan and x.user_id = me and x.left_at is null) then
    raise exception 'plan_not_found' using errcode = 'P0002';
  end if;
  if plan.status = 'cancelled' or plan.starts_at <= now() or (plan.owner_id = me and p_answer = 'out') then
    raise exception 'plan_closed' using errcode = '22023';
  end if;
  update public.plan_people x
  set answered_at = case when x.answer is distinct from p_answer then clock_timestamp() else x.answered_at end,
      answer = p_answer
  where x.plan_id = p_plan and x.user_id = me;
  if plan.status = 'open' then
    delete from public.plan_votes v where v.plan_id = p_plan and v.user_id = me;
    if p_answer = 'in' then
      insert into public.plan_votes (option_id, plan_id, user_id)
      select o.id, p_plan, me from public.plan_options o where o.plan_id = p_plan and o.id = any (coalesce(p_votes, '{}'));
    end if;
  end if;
end
$$;

-- The maker picks the place. Once.
create function public.settle_plan(p_plan uuid, p_option uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  plan public.plans%rowtype;
begin
  select p.* into plan from public.plans p where p.id = p_plan and p.owner_id = me for update;
  if not found then
    raise exception 'plan_not_found' using errcode = 'P0002';
  end if;
  if plan.status = 'settled' and plan.settled_option_id = p_option then
    return;
  end if;
  if plan.status <> 'open' or not exists (select 1 from public.plan_options o where o.id = p_option and o.plan_id = p_plan) then
    raise exception 'plan_closed' using errcode = '22023';
  end if;
  update public.plans p set status = 'settled', settled_option_id = p_option, updated_at = clock_timestamp() where p.id = p_plan;
end
$$;

-- The maker calls it off. Where it would have been goes at once; that it was
-- called off stays until a day after its time, so the others hear of it.
create function public.cancel_plan(p_plan uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
begin
  update public.plans p
  set status = 'cancelled', settled_option_id = null, updated_at = clock_timestamp()
  where p.id = p_plan and p.owner_id = me and p.status <> 'cancelled';
  if found then
    delete from public.plan_options o where o.plan_id = p_plan;
  end if;
end
$$;

-- Takes the caller out of someone else's plan, for good.
create function public.leave_plan(p_plan uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
begin
  if exists (select 1 from public.plans p where p.id = p_plan and p.owner_id = me) then
    raise exception 'plan_is_yours' using errcode = '22023';
  end if;
  update public.plan_people x set left_at = now() where x.plan_id = p_plan and x.user_id = me and x.left_at is null;
  delete from public.plan_votes v where v.plan_id = p_plan and v.user_id = me;
end
$$;

-- ===========================================================================
-- 2. Notes left at a place
-- ===========================================================================
create function public.leave_note(
  p_note uuid,
  p_reader uuid,
  p_place uuid,
  p_text text,
  p_place_label text default null,
  p_lat double precision default null,
  p_lng double precision default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  line text;
  spot record;
  known uuid;
begin
  perform private.hold(p_note);
  select n.author_id into known from public.left_notes n where n.id = p_note;
  if found then
    if known <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    return;
  end if;
  line := private.clean_line(p_text, 140);
  select * into spot from private.clean_spot(p_place, p_place_label, p_lat, p_lng);
  if cardinality(private.friends_among(array[p_reader])) = 0 then
    raise exception 'friend_not_found' using errcode = 'P0002';
  end if;
  perform private.spend('notes');
  insert into public.left_notes (id, author_id, reader_id, place_id, place_label, lat, lng, text)
  values (p_note, me, p_reader, spot.place_id, spot.place_label, spot.lat, spot.lng, line);
end
$$;

-- The reader has been there. Answers with the words, the same each time. The
-- phone decides that from the user's own journal; the server is told nothing
-- of the visit, and tells the writer nothing.
create function public.open_note(p_note uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  words text;
begin
  update public.left_notes n
  set opened_at = coalesce(n.opened_at, clock_timestamp())
  where n.id = p_note and n.reader_id = me and not private.blocked_between(n.author_id, n.reader_id)
  returning n.text into words;
  if not found then
    raise exception 'note_not_found' using errcode = 'P0002';
  end if;
  return words;
end
$$;

-- The reader says thanks, and only now does the writer know it was read.
create function public.thank_note(p_note uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  opened timestamptz;
begin
  select n.opened_at into opened
  from public.left_notes n
  where n.id = p_note and n.reader_id = me and not private.blocked_between(n.author_id, n.reader_id)
  for update;
  if not found then
    raise exception 'note_not_found' using errcode = 'P0002';
  end if;
  if opened is null then
    raise exception 'note_is_sealed' using errcode = '22023';
  end if;
  update public.left_notes n set thanked_at = coalesce(n.thanked_at, clock_timestamp()) where n.id = p_note;
end
$$;

-- Taken back by the writer, or removed by the reader.
create function public.remove_note(p_note uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
begin
  delete from public.left_notes n where n.id = p_note and me in (n.author_id, n.reader_id);
end
$$;

-- ===========================================================================
-- 3. Replies
-- ===========================================================================

-- p_guest is the one of the two who isn't the visit's author: the caller
-- under a friend's visit, the friend under the caller's own.
create function public.send_reply(p_reply uuid, p_visit uuid, p_guest uuid, p_text text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  line text;
  known uuid;
  visit public.visits%rowtype;
begin
  perform private.hold(p_reply);
  select r.sender_id into known from public.replies r where r.id = p_reply;
  if found then
    if known <> me then
      raise exception 'not_allowed' using errcode = '42501';
    end if;
    return;
  end if;
  line := private.clean_line(p_text, 200);
  -- Held, so that a visit being deleted takes this line along.
  select v.* into visit from public.visits v where v.id = p_visit for share;
  if not found
    or visit.deleted_at is not null
    or visit.hidden_at is not null
    or visit.visible_at > statement_timestamp()
    or p_guest is null
    or p_guest = visit.user_id
    or me not in (visit.user_id, p_guest)
    or cardinality(private.friends_among(array[visit.user_id, p_guest])) = 0 then
    raise exception 'visit_not_found' using errcode = 'P0002';
  end if;
  perform private.spend('replies');
  insert into public.replies (id, visit_id, guest_id, sender_id, text) values (p_reply, p_visit, p_guest, me, line);
end
$$;

create function public.remove_reply(p_reply uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
begin
  delete from public.replies r where r.id = p_reply and r.sender_id = me;
end
$$;

-- A deleted visit keeps no paws, and no replies either.
create or replace function private.visits_after_delete_mark()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.reactions r where r.visit_id = new.id;
  delete from public.replies r where r.visit_id = new.id;
  return null;
end
$$;

-- ===========================================================================
-- 4. Favourites
-- ===========================================================================

-- All of them, in order: [{place_id, place_label, lat, lng}], none to four.
create function public.set_favourites(p_places jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me uuid := private.me_with_profile();
  item jsonb;
  spot record;
  next integer := 0;
begin
  if p_places is null or jsonb_typeof(p_places) <> 'array' or jsonb_array_length(p_places) > 4 then
    raise exception 'favourites_not_valid' using errcode = '22023';
  end if;
  perform private.hold(me);
  delete from public.favourites f where f.user_id = me;
  for item in select o.value from jsonb_array_elements(p_places) with ordinality o (value, n) order by o.n loop
    select * into spot from private.clean_spot(
      (item ->> 'place_id')::uuid, item ->> 'place_label', (item ->> 'lat')::double precision, (item ->> 'lng')::double precision
    );
    -- The same place twice is once.
    insert into public.favourites (user_id, position, place_id, place_label, lat, lng)
    values (me, next, spot.place_id, spot.place_label, spot.lat, spot.lng)
    on conflict on constraint favourites_once do nothing;
    if found then
      next := next + 1;
    end if;
  end loop;
end
$$;

-- ===========================================================================
-- What ends with a friendship
-- ===========================================================================
create function private.remove_between(a uuid, b uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.left_notes n
  where (n.author_id = a and n.reader_id = b) or (n.author_id = b and n.reader_id = a);
  delete from public.replies r
  using public.visits v
  where v.id = r.visit_id
    and ((v.user_id = a and r.guest_id = b) or (v.user_id = b and r.guest_id = a));
  -- Each one's part in a plan the other made. In a third person's plan both
  -- stay; after a block together() shows neither to the other.
  delete from public.plan_people x
  using public.plans p
  where p.id = x.plan_id
    and ((p.owner_id = a and x.user_id = b) or (p.owner_id = b and x.user_id = a));
end
$$;

create or replace function private.friendships_after_delete()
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
  perform private.remove_between(old.user_a, old.user_b);
  return null;
end
$$;

create or replace function private.blocks_after_insert()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.friendships f
  where f.user_a = least(new.blocker, new.blocked)
    and f.user_b = greatest(new.blocker, new.blocked);
  perform private.remove_between(new.blocker, new.blocked);
  return null;
end
$$;

-- ===========================================================================
-- Reports
-- ===========================================================================
alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check check (target_type in ('visit', 'profile', 'note', 'reply'));

-- As part 7, and a line someone wrote to the caller alone. Three different
-- people can't report such a line, so one report hides it: from the reporter,
-- at once, in together(). The moderator does the rest.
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
  elsif target_type = 'note' then
    select n.author_id into owner
    from public.left_notes n
    where n.id = target_id
      and me in (n.author_id, n.reader_id)
      and not private.blocked_between(n.author_id, n.reader_id);
  elsif target_type = 'reply' then
    select r.sender_id into owner
    from public.replies r
    join public.visits x on x.id = r.visit_id
    where r.id = target_id
      and me in (x.user_id, r.guest_id)
      and private.visit_readable(x.user_id, x.visible_at, x.hidden_at, x.deleted_at)
      and not private.blocked_between(x.user_id, r.guest_id);
  else
    raise exception 'unknown_target_type' using errcode = '22023';
  end if;
  if owner is null then
    raise exception 'target_not_found' using errcode = 'P0002';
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
-- 5. Everything in one answer
-- ===========================================================================

-- A place as changes_since() sends it.
create function private.place_json(place uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', p.id, 'provider', p.provider, 'provider_place_id', p.provider_place_id, 'name', p.name,
    'lat', p.lat, 'lng', p.lng, 'city', p.city, 'category', p.category
  )
  from public.places p
  where p.id = place;
$$;

-- The four fields others may see. together() decides who is shown to whom.
create function private.card_json(person uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('id', p.id, 'handle', p.handle::text, 'display_name', p.display_name, 'avatar_path', p.avatar_path)
  from public.profiles p
  where p.id = person;
$$;

-- { plans, notes, replies, favourites, server_time }: whole lists each time,
-- so what isn't in them is gone.
--
-- People in a plan see each other's name, handle and picture, also when they
-- are not friends. Two who blocked each other are never shown to one another.
create function public.together()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  me uuid := auth.uid();
begin
  if me is null then
    raise exception 'not_signed_in' using errcode = '28000';
  end if;
  return jsonb_build_object(
    'plans', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', p.id,
          'owner_id', p.owner_id,
          'starts_at', p.starts_at,
          'status', p.status,
          'settled_option_id', p.settled_option_id,
          'updated_at', p.updated_at,
          'options', coalesce((
            select jsonb_agg(
              jsonb_build_object(
                'id', o.id, 'place', private.place_json(o.place_id), 'place_label', o.place_label, 'lat', o.lat, 'lng', o.lng
              )
              order by o.position
            )
            from public.plan_options o
            where o.plan_id = p.id
          ), '[]'::jsonb),
          'people', (
            select jsonb_agg(
              jsonb_build_object(
                'profile', private.card_json(x.user_id),
                'answer', x.answer,
                'votes', coalesce((
                  select jsonb_agg(o.id order by o.position)
                  from public.plan_votes w
                  join public.plan_options o on o.id = w.option_id
                  where w.plan_id = p.id and w.user_id = x.user_id
                ), '[]'::jsonb),
                'asked_at', x.asked_at,
                'answered_at', x.answered_at
              )
              order by x.asked_at, x.user_id
            )
            from public.plan_people x
            where x.plan_id = p.id
              and x.left_at is null
              and (x.user_id = me or not private.blocked_between(me, x.user_id))
          )
        )
        order by p.starts_at, p.id
      )
      from public.plans p
      join public.plan_people mine on mine.plan_id = p.id and mine.user_id = me and mine.left_at is null
      where p.starts_at > now() - interval '1 day'
        and private.can_see(p.owner_id)
    ), '[]'::jsonb),
    'notes', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', n.id,
          'author', private.card_json(n.author_id),
          'reader', private.card_json(n.reader_id),
          'place', private.place_json(n.place_id),
          'place_label', n.place_label,
          'lat', n.lat,
          'lng', n.lng,
          'text', case when n.author_id = me or n.opened_at is not null then n.text end,
          'created_at', n.created_at,
          'opened_at', case when n.reader_id = me then n.opened_at end,
          'thanked_at', n.thanked_at
        )
        order by n.created_at, n.id
      )
      from public.left_notes n
      where me in (n.author_id, n.reader_id)
        and not private.blocked_between(n.author_id, n.reader_id)
        and not exists (
          select 1 from public.reports r where r.reporter = me and r.target_type = 'note' and r.target_id = n.id
        )
    ), '[]'::jsonb),
    'replies', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'id', r.id, 'visit_id', r.visit_id, 'guest_id', r.guest_id, 'sender_id', r.sender_id, 'text', r.text, 'created_at', r.created_at
        )
        order by r.created_at, r.id
      )
      from public.replies r
      join public.visits v on v.id = r.visit_id
      where me in (v.user_id, r.guest_id)
        and not private.blocked_between(v.user_id, r.guest_id)
        and private.visit_readable(v.user_id, v.visible_at, v.hidden_at, v.deleted_at)
        and not exists (
          select 1 from public.reports x where x.reporter = me and x.target_type = 'reply' and x.target_id = r.id
        )
    ), '[]'::jsonb),
    'favourites', coalesce((
      select jsonb_agg(
        jsonb_build_object(
          'user_id', f.user_id, 'position', f.position, 'place', private.place_json(f.place_id),
          'place_label', f.place_label, 'lat', f.lat, 'lng', f.lng
        )
        order by f.user_id, f.position
      )
      from public.favourites f
      where private.can_see(f.user_id)
    ), '[]'::jsonb),
    'server_time', clock_timestamp()
  );
end
$$;

-- ===========================================================================
-- 6. Suspending someone
-- ===========================================================================
-- Owner, in the SQL editor:
--   select private.suspend('<user id>', 'why');
--   select private.unsuspend('<user id>');
-- Nobody sees a suspended person or anything of theirs, and they see nobody.
-- They can still read their own, sign out, take their pictures down and
-- delete the account. Nothing of theirs is removed, so it can be undone.

-- Every rule already asks this about two people, so a suspended person is
-- hidden wherever someone who blocked the caller would be.
create or replace function private.blocked_between(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select (select auth.uid()) in (a, b)
    and a <> b
    and (
      exists (
        select 1
        from public.blocks k
        where (k.blocker = a and k.blocked = b)
           or (k.blocker = b and k.blocked = a)
      )
      or exists (select 1 from private.suspended s where s.user_id in (a, b))
    );
$$;

-- The phone drops what it holds of whoever is no longer in this list.
drop policy friendships_read on public.friendships;
create policy friendships_read on public.friendships
for select to authenticated
using (
  (select auth.uid()) in (user_a, user_b)
  and not private.blocked_between(user_a, user_b)
);

create function private.is_suspended()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from private.suspended s where s.user_id = (select auth.uid()));
$$;

-- On every table a phone can reach, by itself or through a function.
create function private.refuse_suspended()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.is_suspended() then
    raise exception 'suspended' using errcode = '42501';
  end if;
  return null;
end
$$;

create trigger a_refuse_suspended before insert or update or delete on public.profiles
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.friendships
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.blocks
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.places
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.visits
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.reactions
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.saved_places
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.reports
for each statement execute function private.refuse_suspended();
-- Signing out takes the token away, and that must work.
create trigger a_refuse_suspended before insert or update on public.push_tokens
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.plans
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.plan_people
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.left_notes
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.replies
for each statement execute function private.refuse_suspended();
create trigger a_refuse_suspended before insert or update or delete on public.favourites
for each statement execute function private.refuse_suspended();

drop policy moments_upload_own on storage.objects;
create policy moments_upload_own on storage.objects
for insert to authenticated
with check (
  bucket_id = 'moments'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and private.valid_moment_path(name, (select auth.uid()))
  and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
  and not private.is_suspended()
  and private.stored_objects() < private.cap('stored_objects')
);

-- Paws travel with the visit they are on, so those visits are sent again.
create function private.touch_reacted(person uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.visits v
  set updated_at = clock_timestamp()
  where v.deleted_at is null
    and v.id in (select r.visit_id from public.reactions r where r.user_id = person);
$$;

-- "user" is a word of SQL's own, hence `person`.
create function private.suspend(person uuid, reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into private.suspended (user_id, reason) values (person, btrim(suspend.reason))
  on conflict on constraint suspended_pkey do nothing;
  if found then
    perform private.touch_reacted(person);
  end if;
end
$$;

create function private.unsuspend(person uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from private.suspended s where s.user_id = person;
  if not found then
    return;
  end if;
  -- Phones on both sides dropped the other's visits. A friendship from now
  -- brings all of them again.
  update public.friendships f
  set accepted_at = clock_timestamp()
  where f.status = 'accepted' and person in (f.user_a, f.user_b);
  perform private.touch_reacted(person);
end
$$;

-- ===========================================================================
-- Housekeeping
-- ===========================================================================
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
    and not exists (select 1 from public.saved_places s where s.place_id = p.id)
    and not exists (select 1 from public.plan_options o where o.place_id = p.id)
    and not exists (select 1 from public.left_notes n where n.place_id = p.id)
    and not exists (select 1 from public.favourites f where f.place_id = p.id);
  get diagnostics removed = row_count;
  return removed;
end
$$;

-- As part 7, and plans more than a day past, and reports about a note or a
-- reply that is gone.
create or replace function public.purge_expired()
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

  delete from public.plans p where p.starts_at < now() - interval '1 day';
  delete from public.reports r
  where (r.target_type = 'note' and not exists (select 1 from public.left_notes n where n.id = r.target_id))
     or (r.target_type = 'reply' and not exists (select 1 from public.replies x where x.id = r.target_id));

  delete from private.daily_counts c where c.day < (now() at time zone 'utc')::date;
  delete from private.friend_asks k where k.asked_at < now() - interval '90 days';

  places_removed := public.purge_orphan_places();
  return jsonb_build_object('visits', visits_removed, 'places', places_removed);
end
$$;

-- ===========================================================================
-- Who may call what
-- ===========================================================================
revoke all on function
  private.me_with_profile(), private.friends_among(uuid[]), private.clean_line(text, integer),
  private.clean_spot(uuid, text, double precision, double precision), private.hold(uuid), private.remove_between(uuid, uuid),
  private.place_json(uuid), private.card_json(uuid), private.refuse_suspended(), private.touch_reacted(uuid),
  private.suspend(uuid, text), private.unsuspend(uuid), private.is_suspended()
from public, anon, authenticated;
-- Reached by the rule on uploads. It answers about the caller alone.
grant execute on function private.is_suspended() to authenticated;

revoke all on function
  public.save_plan(uuid, timestamptz, jsonb, uuid[]), public.answer_plan(uuid, text, uuid[]), public.settle_plan(uuid, uuid),
  public.cancel_plan(uuid), public.leave_plan(uuid),
  public.leave_note(uuid, uuid, uuid, text, text, double precision, double precision), public.open_note(uuid),
  public.thank_note(uuid), public.remove_note(uuid), public.send_reply(uuid, uuid, uuid, text), public.remove_reply(uuid),
  public.set_favourites(jsonb), public.together()
from public, anon;
grant execute on function
  public.save_plan(uuid, timestamptz, jsonb, uuid[]), public.answer_plan(uuid, text, uuid[]), public.settle_plan(uuid, uuid),
  public.cancel_plan(uuid), public.leave_plan(uuid),
  public.leave_note(uuid, uuid, uuid, text, text, double precision, double precision), public.open_note(uuid),
  public.thank_note(uuid), public.remove_note(uuid), public.send_reply(uuid, uuid, uuid, text), public.remove_reply(uuid),
  public.set_favourites(jsonb), public.together()
to authenticated;
