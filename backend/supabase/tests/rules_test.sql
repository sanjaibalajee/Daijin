-- The access rules, proven by switching role and user and trying things.
--
-- Plain SQL that prints TAP ("ok 1 - ...", then "1..N"), so it runs with psql
-- alone (tests/local/run.sh) and under `supabase test db` without pgTAP.
-- Everything happens in one transaction that is rolled back.
-- People, places and notes are made up.

\set ON_ERROR_STOP 1
begin;

-- ---------------------------------------------------------------------------
-- A very small test kit
-- ---------------------------------------------------------------------------
create schema t;
create sequence t.n;
create table t.ids (name text primary key, id uuid not null);
create table t.kept (name text primary key, body jsonb);

create function t.id(wanted text) returns uuid language sql stable as $$
  select i.id from t.ids i where i.name = wanted;
$$;

-- {owner}/{visit}-{tail}
create function t.path(owner text, visit text, tail text) returns text language sql stable as $$
  select t.id(owner)::text || '/' || t.id(visit)::text || '-' || tail;
$$;

create function t.ok(passed boolean, what text) returns text language plpgsql as $$
begin
  return case when coalesce(passed, false) then 'ok ' else 'not ok ' end
    || nextval('t.n') || ' - ' || what;
end
$$;

create function t.is(got anyelement, want anyelement, what text) returns text language plpgsql as $$
begin
  if got is not distinct from want then
    return t.ok(true, what);
  end if;
  return t.ok(false, what) || E'\n#   got:  ' || coalesce(got::text, 'NULL')
    || E'\n#   want: ' || coalesce(want::text, 'NULL');
end
$$;

create function t.finish() returns text language sql as $$
  select '1..' || (select last_value from t.n);
$$;

-- who: a name from t.ids (signed in as that user), 'anon' or 'service'.
create function t.become(who text) returns void language plpgsql as $$
begin
  if who = 'anon' then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    perform set_config('request.jwt.claim.sub', '', true);
    set local role anon;
  elsif who = 'service' then
    perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
    perform set_config('request.jwt.claim.sub', '', true);
    set local role service_role;
  else
    if t.id(who) is null then
      raise exception 'test kit: nobody is called %', who;
    end if;
    perform set_config(
      'request.jwt.claims',
      jsonb_build_object('sub', t.id(who), 'role', 'authenticated')::text,
      true
    );
    perform set_config('request.jwt.claim.sub', t.id(who)::text, true);
    set local role authenticated;
  end if;
end
$$;

create function t.back() returns void language plpgsql as $$
begin
  reset role;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end
$$;

-- How many rows `q` gives `who`. -1 when the database refuses outright (42501).
create function t.rows(who text, q text) returns bigint language plpgsql as $$
declare
  n bigint;
begin
  begin
    perform t.become(who);
    execute format('select count(*) from (%s) q', q) into n;
    perform t.back();
    return n;
  exception when insufficient_privilege then
    return -1;
  end;
end
$$;

-- Rows changed by `q` run as `who`. -1 when refused outright (42501).
create function t.changed(who text, q text) returns bigint language plpgsql as $$
declare
  n bigint;
begin
  begin
    perform t.become(who);
    execute q;
    get diagnostics n = row_count;
    perform t.back();
    return n;
  exception when insufficient_privilege then
    return -1;
  end;
end
$$;

-- The SQLSTATE `q` fails with for `who`, or null when it works (and stays done).
create function t.err(who text, q text) returns text language plpgsql as $$
begin
  begin
    perform t.become(who);
    execute q;
    perform t.back();
    return null;
  exception when others then
    return sqlstate;
  end;
end
$$;

-- The first column of the first row of `q` for `who`, as text.
create function t.value(who text, q text) returns text language plpgsql as $$
declare
  v text;
begin
  perform t.become(who);
  execute q into v;
  perform t.back();
  return v;
end
$$;

create function t.keep(label text, body text) returns text language sql as $$
  insert into t.kept (name, body) values (label, body::jsonb)
  on conflict (name) do update set body = excluded.body
  returning '# kept ' || name;
$$;

create function t.kept(label text) returns jsonb language sql stable as $$
  select k.body from t.kept k where k.name = label;
$$;

-- Names of the visits in a changes_since answer, sorted.
create function t.names(answer jsonb, part text) returns text language sql stable as $$
  select coalesce(string_agg(coalesce(i.name, e ->> 'id'), ',' order by coalesce(i.name, e ->> 'id')), '')
  from jsonb_array_elements(answer -> part) e
  left join t.ids i on i.id = (e ->> 'id')::uuid;
$$;

-- "Two hours later": the moment a visit turns visible, without waiting. The
-- visit is moved back so that its two hours end right now; updated_at stays as
-- it was, as it would have. Only the table's owner can do this, never the app.
create function t.turn_visible(visit text) returns text language plpgsql as $$
declare
  at_once timestamptz := clock_timestamp();
begin
  alter table public.visits disable trigger visits_before_write;
  update public.visits
  set visited_at = at_once - interval '2 hours', visible_at = at_once
  where id = t.id(visit);
  alter table public.visits enable trigger visits_before_write;
  return '# two hours pass for ' || visit;
end
$$;

-- changes_since holds back the last two seconds.
create function t.settle() returns text language sql as $$
  select '# waited' from pg_sleep(2.2);
$$;

grant usage on schema t to public;
grant all on all tables in schema t to public;
grant all on all sequences in schema t to public;
grant execute on all functions in schema t to public;

-- ---------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------
insert into t.ids (name, id) values
  ('ana',    '11111111-1111-4111-8111-111111111111'),  -- owns the visits
  ('bala',   '22222222-2222-4222-8222-222222222222'),  -- friend
  ('chitra', '33333333-3333-4333-8333-333333333333'),  -- friend
  ('dev',    '44444444-4444-4444-8444-444444444444'),  -- friend, later deleted
  ('esha',   '55555555-5555-4555-8555-555555555555'),  -- stranger
  ('farid',  '66666666-6666-4666-8666-666666666666'),  -- friend, later blocked
  ('gita',   '77777777-7777-4777-8777-777777777777'),  -- asks, waits
  ('v_old',  'aaaaaaaa-0000-4000-8000-000000000001'),  -- ana, three days ago
  ('v_new',  'aaaaaaaa-0000-4000-8000-000000000002'),  -- ana, ten minutes ago
  ('v_wait', 'aaaaaaaa-0000-4000-8000-000000000003'),  -- ana, half an hour ago
  ('v_bala', 'aaaaaaaa-0000-4000-8000-000000000004'),
  ('v_esha', 'aaaaaaaa-0000-4000-8000-000000000005'),
  ('v_farid','aaaaaaaa-0000-4000-8000-000000000006'),
  ('v_gita', 'aaaaaaaa-0000-4000-8000-000000000007'),
  ('v_none', 'aaaaaaaa-0000-4000-8000-000000000008');  -- never saved

insert into auth.users (id, email)
select i.id, i.name || '@example.test'
from t.ids i
where i.name not like 'v\_%';

-- ---------------------------------------------------------------------------
-- The shape of the schema
-- ---------------------------------------------------------------------------
select t.is(
  (select string_agg(table_schema || '.' || table_name || '.' || column_name, ', ')
   from information_schema.columns
   where table_schema in ('public', 'private')
     and column_name ~* '(amount|paise|rupee|card|account)'),
  null,
  'no column anywhere is named after an amount, paise, rupees, a card or an account'
);

select t.is(
  (select string_agg(p.proname || '(' || a.arg || ')', ', ')
   from pg_proc p
   join pg_namespace n on n.oid = p.pronamespace
   cross join lateral unnest(coalesce(p.proargnames, '{}')) a(arg)
   where n.nspname in ('public', 'private')
     and a.arg ~* '(amount|paise|rupee|card|account)'),
  null,
  'no function argument is named after one either'
);

select t.is(
  (select string_agg(c.relname, ', ' order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname in ('public', 'private') and c.relkind = 'r' and not c.relrowsecurity),
  null,
  'every table has row security switched on'
);

select t.is(
  (select string_agg(c.relname, ', ' order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname in ('public', 'private') and c.relkind in ('r', 'v', 'm', 'S')
     and (has_table_privilege('anon', c.oid, 'select, insert, update, delete, truncate')
       or (c.relkind <> 'S' and has_any_column_privilege('anon', c.oid, 'select, insert, update')))),
  null,
  'someone who is not signed in holds no right on any table'
);

select t.is(
  (select string_agg(p.proname, ', ' order by p.proname)
   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and has_function_privilege('anon', p.oid, 'execute')),
  null,
  'someone who is not signed in can call no function'
);

select t.is(
  (select string_agg(p.proname, ', ' order by p.proname)
   from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and has_function_privilege('authenticated', p.oid, 'execute')),
  'accept_friend, block_user, blocked_profiles, changes_since, find_profiles, '
    || 'remove_friend, report, request_friend, unblock_user, upsert_place',
  'a signed-in user can call exactly the ten app functions'
);

select t.is(
  (select string_agg(c.relname, ', ' order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname in ('reports', 'apple_tokens')
     and (has_table_privilege('authenticated', c.oid, 'select, insert, update, delete')
       or has_any_column_privilege('authenticated', c.oid, 'select, insert, update'))),
  null,
  'a signed-in user holds no right at all on reports or apple_tokens'
);

select t.is(
  (select string_agg(c.relname, ', ' order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname in ('profiles', 'places', 'visits')
     and has_table_privilege('authenticated', c.oid, 'delete')),
  null,
  'a signed-in user cannot delete rows from profiles, places or visits'
);

select t.is(t.rows('ana', 'select 1 from private.banned_words'), -1::bigint,
  'the word list cannot be read from the app');

-- ---------------------------------------------------------------------------
-- Profiles
-- ---------------------------------------------------------------------------
select t.is(
  t.err('ana', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                 values (t.id('ana'), 'Ana_K', 'Ana', now(), now())$$),
  null, 'a user creates their own profile');

select t.is((select handle::text from public.profiles where id = t.id('ana')), 'ana_k',
  'a handle is kept in lowercase');

select t.is(
  t.err('ana', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                 values (t.id('bala'), 'bala', 'Bala', now(), now())$$),
  '42501', 'a user cannot create a profile for someone else');

select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('bala'), 'ANA_K', 'Bala', now(), now())$$),
  '23505', 'a handle is unique whatever the case');

select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('bala'), 'ab', 'Bala', now(), now())$$),
  '23514', 'a handle shorter than three is refused');

select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('bala'), 'bala-the.first', 'Bala', now(), now())$$),
  '23514', 'a handle with other characters is refused');

select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('bala'), 'ad_min', 'Bala', now(), now())$$),
  '23514', 'a reserved handle is refused, underscores or not');

select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('bala'), 'big_idiot_9', 'Bala', now(), now())$$),
  '23514', 'a handle containing a listed word is refused');

select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at)
                  values (t.id('bala'), 'bala', 'Bala', now())$$),
  '23502', 'a profile needs the consent time');

do $$
declare
  person record;
begin
  for person in
    select i.name from t.ids i
    where i.name in ('bala', 'chitra', 'dev', 'esha', 'farid', 'gita')
  loop
    perform t.become(person.name);
    insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
    values (t.id(person.name), person.name || '_test', initcap(person.name), now(), now());
    perform t.back();
  end loop;
end
$$;

select t.is((select count(*) from public.profiles), 7::bigint, 'the other six make their profiles');

select t.is(t.rows('esha', $$select 1 from public.profiles where id = t.id('ana')$$), 1::bigint,
  'any signed-in user reads a profile');
select t.is(t.rows('anon', $$select 1 from public.profiles$$), -1::bigint,
  'someone not signed in reads no profile');
select t.is(t.changed('bala', $$update public.profiles set display_name = 'Mine now' where id = t.id('ana')$$),
  0::bigint, 'a user cannot change someone else''s profile');
select t.is(t.err('bala', $$update public.profiles set id = gen_random_uuid() where id = t.id('bala')$$),
  '23514', 'a user cannot move their profile onto another id');
select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('bala'), 'bala_test', 'Bala R', now(), now())
                  on conflict (id) do update set id = excluded.id, handle = excluded.handle,
                    display_name = excluded.display_name$$),
  null, 'a profile can be sent again as an upsert');
select t.is(
  t.err('bala', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('ana'), 'ana_k', 'Not Ana', now(), now())
                  on conflict (id) do update set display_name = excluded.display_name$$),
  '42501', 'but an upsert cannot overwrite someone else''s profile');
select t.is(t.changed('ana', $$update public.profiles set display_name = 'Ana K' where id = t.id('ana')$$),
  1::bigint, 'a user changes their own profile');
select t.is(t.err('ana', $$update public.profiles set display_name = 'such a moron' where id = t.id('ana')$$),
  '23514', 'a display name with a listed word is refused');

-- ---------------------------------------------------------------------------
-- Places
-- ---------------------------------------------------------------------------
select t.is(
  t.err('ana', $$insert into public.places (provider, provider_place_id, name, lat, lng)
                 values ('seed', 'demo-x', 'Sneaky', 13.0, 80.2)$$),
  '42501', 'a place cannot be written straight into the table');

insert into t.ids select 'p_seed', t.value('ana',
  $$select public.upsert_place('seed', 'demo-chennai-001', 'Kaapi Corner', 13.0500, 80.2500, 'Chennai', 'cafe')$$)::uuid;

select t.is(
  t.value('bala', $$select public.upsert_place('seed', 'demo-chennai-001', 'Another Name', 13.0501, 80.2501)$$)::uuid,
  t.id('p_seed'), 'upsert_place gives the same row for the same provider id');
select t.is((select name from public.places where id = t.id('p_seed')), 'Kaapi Corner',
  'the first name for a provider place stays');

insert into t.ids select 'p_manual', t.value('ana',
  $$select public.upsert_place('manual', null, 'Terrace Table', 13.0600, 80.2400, 'chennai')$$)::uuid;

select t.is(
  t.value('ana', $$select public.upsert_place('manual', null, 'terrace  table', 13.0602, 80.2401)$$)::uuid,
  t.id('p_manual'), 'my own manual place with the same name within 75 m is found again');
select t.ok(
  t.value('ana', $$select public.upsert_place('manual', null, 'Terrace Table', 13.0700, 80.2400)$$)::uuid
    <> t.id('p_manual'), 'the same name a kilometre away is another place');
select t.ok(
  t.value('bala', $$select public.upsert_place('manual', null, 'Terrace Table', 13.0600, 80.2400)$$)::uuid
    <> t.id('p_manual'), 'someone else''s manual place is never merged into mine');

insert into t.ids select 'p_apple', t.value('bala',
  $$select public.upsert_place('apple', 'I7C250D2CDCB364A', 'The dosa place', 12.9716, 77.5946, 'bengaluru')$$)::uuid;
select t.is(
  t.value('ana', $$select public.upsert_place('apple', 'I7C250D2CDCB364A', 'Dosa near work', 12.9717, 77.5947)$$)::uuid,
  t.id('p_apple'), 'an Apple place is one row per place identifier');
select t.is(t.err('ana', $$select public.upsert_place('apple', null, 'No identifier', 12.97, 77.59)$$),
  '22023', 'a provider place needs its identifier');
select t.is(t.err('ana', $$select public.upsert_place('manual', 'x-1', 'Has identifier', 12.97, 77.59)$$),
  '22023', 'a manual place has none');
select t.is(t.err('ana', $$select public.upsert_place('manual', null, 'Idiot Cafe', 13.1, 80.1)$$),
  '23514', 'a place name with a listed word is refused');
select t.is(t.err('ana', $$select public.upsert_place('google', 'x', 'Somewhere', 13.1, 80.1)$$),
  '22023', 'an unknown provider is refused');
select t.is(t.err('anon', $$select public.upsert_place('manual', null, 'Somewhere', 13.1, 80.1)$$),
  '42501', 'someone not signed in cannot add a place');

select t.is(t.rows('esha', $$select 1 from public.places where id = t.id('p_seed')$$), 1::bigint,
  'a provider place is read by everyone signed in');
select t.is(t.rows('ana', $$select 1 from public.places where id = t.id('p_manual')$$), 1::bigint,
  'a manual place is read by the person who made it');
select t.is(t.rows('esha', $$select 1 from public.places where id = t.id('p_manual')$$), 0::bigint,
  'a manual place is not read by a stranger');

-- ---------------------------------------------------------------------------
-- Visits: writing
-- ---------------------------------------------------------------------------
select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, note, photo_path, thumb_path)
                 values (t.id('v_old'), t.id('ana'), t.id('p_seed'), now() - interval '3 days',
                         '  Filter coffee and a bun  ',
                         t.path('ana', 'v_old', 'k3Jx9QpL.jpg'), t.path('ana', 'v_old', 'k3Jx9QpL-t.jpg'))$$),
  null, 'a user uploads their own visit');

select t.ok(
  (select visible_at = visited_at + interval '2 hours' and note = 'Filter coffee and a bun'
   from public.visits where id = t.id('v_old')),
  'the server sets visible_at to two hours after the visit, and trims the note');

select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, photo_path)
                 values (t.id('v_new'), t.id('ana'), t.id('p_seed'), now() - interval '10 minutes',
                         t.path('ana', 'v_new', 'Zq81mmTT.jpg'))$$),
  null, 'a visit from ten minutes ago is stored');
select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                 values (t.id('v_wait'), t.id('ana'), t.id('p_manual'), now() - interval '30 minutes', 'Lemon tea')$$),
  null, 'a visit at a manual place is stored');

select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, visible_at)
                 values (gen_random_uuid(), t.id('ana'), t.id('p_seed'), now() - interval '1 minute', now())$$),
  '42501', 'the phone cannot choose visible_at');
select t.is(
  t.err('ana', $$update public.visits set visible_at = now() - interval '1 day' where id = t.id('v_new')$$),
  '42501', 'nor move it afterwards');
select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at)
                 values (gen_random_uuid(), t.id('ana'), t.id('p_seed'), now() + interval '1 hour')$$),
  '23514', 'a visit in the future is refused');
select t.is(
  t.err('bala', $$insert into public.visits (id, user_id, place_id, visited_at)
                  values (gen_random_uuid(), t.id('ana'), t.id('p_seed'), now() - interval '1 day')$$),
  '42501', 'a user cannot write a visit under someone else''s name');
select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                 values (gen_random_uuid(), t.id('ana'), t.id('p_seed'), now() - interval '1 day', repeat('x', 281))$$),
  '23514', 'a note longer than 280 is refused');
select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                 values (gen_random_uuid(), t.id('ana'), t.id('p_seed'), now() - interval '1 day', 'What an IDIOT waiter')$$),
  '23514', 'a note with a listed word is refused');
select t.is(
  t.err('esha', $$insert into public.visits (id, user_id, place_id, visited_at, photo_path)
                  values (t.id('v_esha'), t.id('esha'), t.id('p_seed'), now() - interval '1 day',
                          t.path('ana', 'v_old', 'k3Jx9QpL.jpg'))$$),
  '23514', 'a visit cannot point at a photo in someone else''s folder');
select t.is(
  t.err('esha', $$insert into public.visits (id, user_id, place_id, visited_at)
                  values (t.id('v_esha'), t.id('esha'), t.id('p_manual'), now() - interval '1 day')$$),
  '42501', 'a visit cannot be attached to a manual place the user cannot see');
select t.is(
  t.err('esha', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                  values (t.id('v_esha'), t.id('esha'), t.id('p_seed'), now() - interval '2 days', 'Masala chai')$$),
  null, 'the stranger has a visit of her own');
select t.is(
  t.err('bala', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                  values (t.id('v_bala'), t.id('bala'), t.id('p_seed'), now() - interval '5 minutes', 'Bun butter jam')$$),
  null, 'the friend has a visit of his own');

select t.is(t.changed('bala', $$update public.visits set note = 'Mine now' where id = t.id('v_old')$$),
  0::bigint, 'a user cannot change someone else''s visit');
select t.is(t.err('bala', $$update public.visits set user_id = t.id('ana') where id = t.id('v_bala')$$),
  '23514', 'the owner of a visit cannot be changed');
select t.is(
  t.err('bala', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                  values (t.id('v_bala'), t.id('bala'), t.id('p_seed'), now() - interval '5 minutes', 'Bun butter jam')
                  on conflict (id) do update set id = excluded.id, user_id = excluded.user_id,
                    place_id = excluded.place_id, visited_at = excluded.visited_at, note = excluded.note$$),
  null, 'the outbox can send a visit again as an upsert');
select t.is(
  t.err('bala', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                  values (t.id('v_old'), t.id('bala'), t.id('p_seed'), now() - interval '1 day', 'Taken over')
                  on conflict (id) do update set note = excluded.note$$),
  '42501', 'but an upsert onto someone else''s visit id is refused');
select t.is((select note from public.visits where id = t.id('v_old')), 'Filter coffee and a bun',
  'and leaves that visit as it was');
select t.is(
  t.err('bala', $$insert into public.visits (id, user_id, place_id, visited_at, note, deleted_at)
                  values (t.id('v_bala'), t.id('bala'), t.id('p_seed'), now() - interval '5 minutes', 'Bun butter jam', null)
                  on conflict (id) do update set note = excluded.note, deleted_at = excluded.deleted_at$$),
  null, 'the same upsert shape carries deleted_at');
select t.is(t.changed('ana', $$delete from public.visits where id = t.id('v_old')$$),
  -1::bigint, 'a visit row cannot be deleted from the app, only marked deleted');
select t.is(t.err('ana', $$update public.visits set hidden_at = null where id = t.id('v_old')$$),
  '42501', 'the owner cannot touch hidden_at');

-- ---------------------------------------------------------------------------
-- Strangers, requests, friends
-- ---------------------------------------------------------------------------
select t.is(t.rows('esha', $$select 1 from public.visits where user_id = t.id('ana')$$), 0::bigint,
  'a stranger cannot read a visit');
select t.is(t.rows('anon', $$select 1 from public.visits$$), -1::bigint,
  'someone not signed in cannot read visits at all');

select t.is(t.value('gita', $$select public.request_friend(t.id('ana'))$$), 'pending',
  'a friend request starts as pending');
select t.is(t.value('gita', $$select public.request_friend(t.id('ana'))$$), 'pending',
  'asking twice changes nothing');
select t.is(t.rows('gita', $$select 1 from public.visits where user_id = t.id('ana')$$), 0::bigint,
  'a pending request gives no access to visits');
select t.is(t.rows('ana', $$select 1 from public.visits where user_id = t.id('gita')$$), 0::bigint,
  'nor the other way round');

select t.is(t.err('gita', $$select public.accept_friend(t.id('ana'))$$), 'P0002',
  'the requester cannot accept their own request');
select t.is(
  t.changed('gita', $$update public.friendships set status = 'accepted'
                      where requested_by = t.id('gita')$$),
  0::bigint, 'not even by writing to the table');
select t.is(t.rows('esha', $$select 1 from public.friendships$$), 0::bigint,
  'a third person cannot see the request');
select t.is(t.changed('esha', $$update public.friendships set status = 'accepted'$$), 0::bigint,
  'a third person cannot accept it');
select t.is(t.err('esha', $$select public.accept_friend(t.id('gita'))$$), 'P0002',
  'a third person cannot accept through the function either');
select t.is(
  t.err('esha', $$insert into public.friendships (user_a, user_b, requested_by, status)
                  values (least(t.id('esha'), t.id('ana')), greatest(t.id('esha'), t.id('ana')), t.id('esha'), 'accepted')$$),
  '42501', 'a friendship cannot be inserted as already accepted');
select t.is(
  t.err('esha', $$insert into public.friendships (user_a, user_b, requested_by)
                  values (least(t.id('esha'), t.id('ana')), greatest(t.id('esha'), t.id('ana')), t.id('ana'))$$),
  '42501', 'a request cannot be sent in someone else''s name');
select t.is(
  t.err('esha', $$insert into public.friendships (user_a, user_b, requested_by)
                  values (least(t.id('bala'), t.id('ana')), greatest(t.id('bala'), t.id('ana')), t.id('bala'))$$),
  '42501', 'nor between two other people');
select t.is(t.changed('esha', $$delete from public.friendships$$), 0::bigint,
  'a third person cannot remove a request');
select t.is(t.err('ana', $$select public.request_friend(t.id('ana'))$$), '22023',
  'nobody befriends themselves');

-- Bala, Chitra, Dev and Farid become Ana's friends. Gita keeps waiting.
select t.is(t.value('bala', $$select public.request_friend(t.id('ana'))$$), 'pending', 'bala asks ana');
select t.is(t.err('ana', $$select public.accept_friend(t.id('bala'))$$), null,
  'only the person asked can accept, and ana does');
select t.is(t.value('ana', $$select public.request_friend(t.id('chitra'))$$), 'pending', 'ana asks chitra');
select t.is(t.value('chitra', $$select public.request_friend(t.id('ana'))$$), 'accepted',
  'asking back accepts');
select t.is(t.value('dev', $$select public.request_friend(t.id('ana'))$$), 'pending', 'dev asks ana');
select t.is(t.changed('ana', $$update public.friendships set status = 'accepted' where requested_by = t.id('dev')$$),
  1::bigint, 'the person asked can also accept by writing the row');
select t.is(t.value('farid', $$select public.request_friend(t.id('ana'))$$), 'pending', 'farid asks ana');
select t.is(t.err('ana', $$select public.accept_friend(t.id('farid'))$$), null, 'ana accepts farid');
select t.is(
  t.changed('ana', $$update public.friendships set status = 'pending' where requested_by = t.id('bala')$$),
  0::bigint, 'an accepted friendship cannot be turned back into a request');

select t.is(t.rows('bala', $$select 1 from public.visits where id = t.id('v_old')$$), 1::bigint,
  'a friend reads a visit once it is visible');
select t.is(t.rows('bala', $$select 1 from public.visits where id in (t.id('v_new'), t.id('v_wait'))$$), 0::bigint,
  'a friend cannot read a visit before visible_at');
select t.is(t.rows('ana', $$select 1 from public.visits where user_id = t.id('ana')$$), 3::bigint,
  'the owner always reads their own visits');
select t.is(t.rows('ana', $$select 1 from public.visits where id = t.id('v_bala')$$), 0::bigint,
  'and that works both ways: bala''s five-minute-old visit is not ana''s to read');
select t.is(t.rows('bala', $$select 1 from public.places where id = t.id('p_manual')$$), 0::bigint,
  'a friend cannot read a manual place before a visit there is visible');
select t.is(t.rows('bala', $$select 1 from public.visits where id = t.id('v_esha')$$), 0::bigint,
  'a friend of ana is still a stranger to esha');

select t.turn_visible('v_wait');

select t.is(t.rows('bala', $$select 1 from public.visits where id = t.id('v_wait')$$), 1::bigint,
  'a friend can read the visit after visible_at');
select t.is(t.rows('bala', $$select 1 from public.places where id = t.id('p_manual')$$), 1::bigint,
  'and with it the manual place');
select t.is(t.rows('esha', $$select 1 from public.visits where id = t.id('v_wait')$$), 0::bigint,
  'a stranger still cannot');
select t.is(t.rows('gita', $$select 1 from public.visits where id = t.id('v_wait')$$), 0::bigint,
  'nor the one whose request is pending');

-- ---------------------------------------------------------------------------
-- Reactions
-- ---------------------------------------------------------------------------
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_old'), t.id('bala'))$$),
  null, 'a friend leaves a paw on a visit they can read');
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_new'), t.id('bala'))$$),
  '42501', 'but not on one that is not visible yet');
select t.is(t.err('esha', $$insert into public.reactions (visit_id, user_id) values (t.id('v_old'), t.id('esha'))$$),
  '42501', 'a stranger cannot react');
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_old'), t.id('chitra'))$$),
  '42501', 'a reaction cannot be left in someone else''s name');
select t.is(t.err('chitra', $$insert into public.reactions (visit_id, user_id, kind) values (t.id('v_old'), t.id('chitra'), 'heart')$$),
  '23514', 'paw is the only kind');
select t.is(t.rows('ana', $$select 1 from public.reactions where visit_id = t.id('v_old')$$), 1::bigint,
  'the owner sees the reaction');
select t.is(t.rows('chitra', $$select 1 from public.reactions where visit_id = t.id('v_old')$$), 1::bigint,
  'so does another friend who can read the visit');
select t.is(t.rows('esha', $$select 1 from public.reactions$$), 0::bigint,
  'a stranger sees no reaction');
select t.is(t.changed('chitra', $$delete from public.reactions where visit_id = t.id('v_old')$$), 0::bigint,
  'a reaction can be taken back only by whoever left it');
select t.is(t.err('farid', $$insert into public.reactions (visit_id, user_id) values (t.id('v_old'), t.id('farid'))$$),
  null, 'farid leaves a paw too');
-- The phone's own statements: an insert that ignores a paw already there, and a
-- delete by both ids.
select t.is(
  t.err('bala', $$insert into public.reactions (visit_id, user_id, kind) values (t.id('v_old'), t.id('bala'), 'paw')
                  on conflict (visit_id, user_id) do nothing$$),
  null, 'the phone gives the same paw again without an error');
select t.is(t.rows('bala', $$select 1 from public.reactions where visit_id = t.id('v_old') and user_id = t.id('bala')$$), 1::bigint,
  'and it is still one paw');
select t.is(
  t.err('esha', $$insert into public.reactions (visit_id, user_id, kind) values (t.id('v_old'), t.id('esha'), 'paw')
                  on conflict (visit_id, user_id) do nothing$$),
  '42501', 'the same statement from a stranger is refused, which the phone reads as a visit that is not there');
select t.is(
  t.changed('chitra', $$delete from public.reactions where visit_id = t.id('v_old') and user_id = t.id('chitra')$$),
  0::bigint, 'taking back a paw that was never given changes nothing');

-- ---------------------------------------------------------------------------
-- Saved places and device tokens: the owner only
-- ---------------------------------------------------------------------------
select t.is(t.err('ana', $$insert into public.saved_places (user_id, place_id, note) values (t.id('ana'), t.id('p_seed'), 'Go back for the vada')$$),
  null, 'a user saves a place');
select t.is(t.rows('bala', $$select 1 from public.saved_places$$), 0::bigint,
  'a friend cannot see saved places');
select t.is(t.err('bala', $$insert into public.saved_places (user_id, place_id) values (t.id('ana'), t.id('p_seed'))$$),
  '42501', 'or save one for someone else');
select t.is(t.changed('bala', $$delete from public.saved_places$$), 0::bigint,
  'or remove someone else''s');

select t.is(t.err('ana', $$insert into public.push_tokens (user_id, device_id, apns_token, environment)
                           values (t.id('ana'), 'DEVICE-0001', repeat('ab', 32), 'sandbox')$$),
  null, 'a user registers a device token');
select t.is(t.rows('bala', $$select 1 from public.push_tokens$$), 0::bigint,
  'nobody else reads it');
select t.is(t.err('bala', $$insert into public.push_tokens (user_id, device_id, apns_token, environment)
                            values (t.id('ana'), 'DEVICE-0002', repeat('cd', 32), 'sandbox')$$),
  '42501', 'or registers one for someone else');
select t.is(t.changed('bala', $$update public.push_tokens set apns_token = repeat('ef', 32)$$), 0::bigint,
  'or changes it');
select t.is(t.err('ana', $$insert into public.push_tokens (user_id, device_id, apns_token, environment)
                           values (t.id('ana'), 'DEVICE-0001', repeat('12', 32), 'production')
                           on conflict (user_id, device_id) do update
                           set user_id = excluded.user_id, device_id = excluded.device_id,
                               apns_token = excluded.apns_token, environment = excluded.environment$$),
  null, 'a new token for the same device replaces the old one');
select t.is(t.err('ana', $$update public.push_tokens set user_id = t.id('bala') where user_id = t.id('ana')$$),
  '42501', 'a token cannot be handed to another user');

-- ---------------------------------------------------------------------------
-- Photos
-- ---------------------------------------------------------------------------
select t.is(
  (select public::text || ' ' || file_size_limit || ' ' || allowed_mime_types::text
   from storage.buckets where id = 'moments'),
  'false 1048576 {image/jpeg}', 'the bucket is private, 1 MB, JPEG only');

select t.is(t.err('ana', $$insert into storage.objects (bucket_id, name) values
    ('moments', t.path('ana', 'v_old', 'k3Jx9QpL.jpg')),
    ('moments', t.path('ana', 'v_old', 'k3Jx9QpL-t.jpg')),
    ('moments', t.path('ana', 'v_new', 'Zq81mmTT.jpg')),
    ('moments', t.path('ana', 'v_none', 'Unsaved01.jpg')),
    ('moments', t.id('ana')::text || '/avatar-Face0001.jpg')$$),
  null, 'a user uploads into their own folder');
select t.is(t.err('bala', $$insert into storage.objects (bucket_id, name)
                            values ('moments', t.path('ana', 'v_old', 'Intruder1.jpg'))$$),
  '42501', 'a user cannot upload into someone else''s folder');
select t.is(t.err('ana', $$insert into storage.objects (bucket_id, name)
                           values ('moments', t.id('ana')::text || '/notes.txt')$$),
  '42501', 'a file that is not one of the three shapes is refused');
select t.is(t.err('ana', $$insert into storage.objects (bucket_id, name)
                           values ('moments', t.id('ana')::text || '/deeper/' || t.id('v_old')::text || '-k3Jx9QpL.jpg')$$),
  '42501', 'so is a file in a sub-folder');
select t.is(t.err('ana', $$insert into storage.objects (bucket_id, name)
                           values ('other', t.path('ana', 'v_old', 'k3Jx9QpL.jpg'))$$),
  '42501', 'and anything outside the moments bucket');

select t.is(t.rows('ana', $$select 1 from storage.objects$$), 5::bigint,
  'the owner reads every file in their folder');
select t.is(t.rows('bala', $$select 1 from storage.objects where name like '%' || t.id('v_old')::text || '%'$$), 2::bigint,
  'a friend downloads the photo and thumbnail of a visible visit');
select t.is(t.rows('bala', $$select 1 from storage.objects where name = t.path('ana', 'v_new', 'Zq81mmTT.jpg')$$), 0::bigint,
  'but not the photo of a visit that is not visible yet');
select t.is(t.rows('bala', $$select 1 from storage.objects where name = t.path('ana', 'v_none', 'Unsaved01.jpg')$$), 0::bigint,
  'nor a file no visit points at');
select t.is(t.rows('esha', $$select 1 from storage.objects where name like '%' || t.id('v_old')::text || '%'$$), 0::bigint,
  'a stranger downloads no photo');
select t.is(t.rows('gita', $$select 1 from storage.objects where name like '%' || t.id('v_old')::text || '%'$$), 0::bigint,
  'nor does a pending request');
select t.is(t.rows('anon', $$select 1 from storage.objects$$), 0::bigint,
  'nor someone who is not signed in');
select t.is(t.changed('bala', $$delete from storage.objects where name like t.id('ana')::text || '/%'$$), 0::bigint,
  'a user cannot remove someone else''s files');
select t.is(t.changed('bala', $$update storage.objects set name = t.path('bala', 'v_old', 'Stolen001.jpg')
                                where name = t.path('ana', 'v_old', 'k3Jx9QpL.jpg')$$), 0::bigint,
  'or move them');
select t.is(t.changed('ana', $$update storage.objects set name = t.path('ana', 'v_old', 'Renamed01.jpg')
                               where name = t.path('ana', 'v_none', 'Unsaved01.jpg')$$), 0::bigint,
  'files are never replaced or moved, even by the owner');

select t.is(t.rows('esha', $$select 1 from storage.objects where name like '%/avatar-%'$$), 0::bigint,
  'a profile picture nobody''s profile points at is not readable');
select t.is(t.err('ana', $$update public.profiles set avatar_path = t.id('ana')::text || '/avatar-Face0001.jpg' where id = t.id('ana')$$),
  null, 'a user sets their profile picture');
select t.is(t.err('bala', $$update public.profiles set avatar_path = t.id('ana')::text || '/avatar-Face0001.jpg' where id = t.id('bala')$$),
  '23514', 'a profile cannot point at a picture in someone else''s folder');
select t.is(t.rows('esha', $$select 1 from storage.objects where name like '%/avatar-%'$$), 1::bigint,
  'a signed-in user sees a profile picture');

-- ---------------------------------------------------------------------------
-- Sync, before anything is hidden or deleted
-- ---------------------------------------------------------------------------
select t.settle();
select t.keep('bala_1', t.value('bala', $$select public.changes_since()$$));

select t.is(t.names(t.kept('bala_1'), 'visits'), 'v_bala,v_old,v_wait',
  'changes_since gives my visits and my friends'' visible ones, and no not-yet-visible or stranger''s visit');
select t.is(t.names(t.kept('bala_1'), 'tombstones'), '', 'with no tombstones yet');
select t.is(
  (select string_agg(i.name, ',' order by i.name)
   from jsonb_array_elements(t.kept('bala_1') -> 'places') e join t.ids i on i.id = (e ->> 'id')::uuid),
  'p_manual,p_seed', 'the places those visits are at come along');
select t.is(
  (select string_agg(i.name, ',' order by i.name)
   from jsonb_array_elements(t.kept('bala_1') -> 'profiles') e join t.ids i on i.id = (e ->> 'id')::uuid),
  'ana,bala,farid', 'so do my profile, my friend''s and that of whoever reacted');
select t.is(
  (select jsonb_array_length(e -> 'reactions')
   from jsonb_array_elements(t.kept('bala_1') -> 'visits') e where (e ->> 'id')::uuid = t.id('v_old')),
  2, 'each visit carries its reactions');
select t.is(
  (select string_agg(i.name || ':' || (e ->> 'status'), ',' order by i.name)
   from jsonb_array_elements(t.kept('bala_1') -> 'friendships') e join t.ids i on i.id = (e ->> 'user_id')::uuid),
  'ana:accepted', 'and the whole friend list is there');
select t.ok(t.kept('bala_1')::text !~* '(amount|paise|rupee|card|account)',
  'nothing in the answer is named after an amount, a card or an account');
select t.is(
  (select string_agg(distinct k, ',' order by k)
   from jsonb_array_elements(t.kept('bala_1') -> 'visits') e, jsonb_object_keys(e) k),
  'hidden,id,note,photo_path,place_id,reactions,thumb_path,updated_at,user_id,visible_at,visited_at',
  'a synced visit has exactly these fields');

select t.keep('bala_2', t.value('bala',
  format('select public.changes_since(%L::jsonb)', t.kept('bala_1') -> 'next_cursor')));
select t.is(t.names(t.kept('bala_2'), 'visits') || '|' || t.names(t.kept('bala_2'), 'tombstones'), '|',
  'asking again from the cursor gives nothing new');

select t.keep('esha_1', t.value('esha', $$select public.changes_since()$$));
select t.is(t.names(t.kept('esha_1'), 'visits'), 'v_esha', 'a stranger syncs only her own visit');

-- Two hours pass for v_new: it was written long before the cursor, and must
-- still arrive.
select t.turn_visible('v_new');
select t.settle();
select t.keep('bala_3', t.value('bala',
  format('select public.changes_since(%L::jsonb)', t.kept('bala_2') -> 'next_cursor')));
select t.is(t.names(t.kept('bala_3'), 'visits'), 'v_new',
  'a visit that turns visible after the cursor was taken is not missed');

-- A friendship accepted later brings the friend's older visits.
select t.is(
  t.err('gita', $$insert into public.visits (id, user_id, place_id, visited_at)
                  values (t.id('v_gita'), t.id('gita'), t.id('p_seed'), now() - interval '4 hours')$$),
  null, 'gita has a visit');
select t.settle();
select t.keep('gita_1', t.value('gita', $$select public.changes_since()$$));
select t.is(t.names(t.kept('gita_1'), 'visits'), 'v_gita', 'while her request is pending she syncs only her own');
select t.is(
  (select string_agg(e ->> 'status', ',') from jsonb_array_elements(t.kept('gita_1') -> 'friendships') e),
  'pending', 'and sees her request as pending');
select t.is(t.err('ana', $$select public.accept_friend(t.id('gita'))$$), null, 'ana accepts gita');
select t.settle();
select t.keep('gita_2', t.value('gita',
  format('select public.changes_since(%L::jsonb)', t.kept('gita_1') -> 'next_cursor')));
select t.is(t.names(t.kept('gita_2'), 'visits'), 'v_new,v_old,v_wait',
  'once accepted, the friend''s earlier visits arrive although they are older than the cursor');

-- A reaction moves the visit forward for everyone.
select t.is(t.err('gita', $$insert into public.reactions (visit_id, user_id) values (t.id('v_wait'), t.id('gita'))$$),
  null, 'gita leaves a paw');
select t.settle();
select t.keep('bala_4', t.value('bala',
  format('select public.changes_since(%L::jsonb)', t.kept('bala_3') -> 'next_cursor')));
select t.is(t.names(t.kept('bala_4'), 'visits'), 'v_wait', 'a new reaction brings the visit back in the next sync');

-- ---------------------------------------------------------------------------
-- Reports
-- ---------------------------------------------------------------------------
select t.is(t.rows('ana', $$select 1 from public.reports$$), -1::bigint,
  'a signed-in user cannot read reports');
select t.is(t.rows('anon', $$select 1 from public.reports$$), -1::bigint,
  'nor can someone who is not signed in');
select t.is(t.err('bala', $$insert into public.reports (reporter, target_type, target_id, reason)
                            values (t.id('bala'), 'visit', t.id('v_old'), 'straight in')$$),
  '42501', 'a report cannot be written straight into the table');
select t.is(t.rows('ana', $$select 1 from public.apple_tokens$$), -1::bigint,
  'a signed-in user cannot read apple_tokens');
select t.is(t.err('ana', $$insert into public.apple_tokens (user_id, refresh_token) values (t.id('ana'), 'made-up')$$),
  '42501', 'or write one');
select t.is(t.rows('anon', $$select 1 from public.apple_tokens$$), -1::bigint,
  'nor can someone who is not signed in');
select t.is(t.err('service', $$insert into public.apple_tokens (user_id, refresh_token)
                               values (t.id('ana'), 'made-up-token'), (t.id('dev'), 'made-up-token-2')$$),
  null, 'the service role stores an Apple token');
select t.is(t.rows('service', $$select 1 from public.apple_tokens$$), 2::bigint,
  'and reads it back');

select t.is(t.err('esha', $$select public.report('visit', t.id('v_old'), 'I should not even know this id')$$),
  'P0002', 'a visit the caller cannot see cannot be reported');
select t.is(t.err('ana', $$select public.report('visit', t.id('v_old'), 'my own')$$),
  '22023', 'nobody reports their own visit');
select t.is(t.err('bala', $$select public.report('visit', t.id('v_old'), '   ')$$),
  '22023', 'a report needs a reason');
select t.is(t.err('anon', $$select public.report('visit', t.id('v_old'), 'drive-by')$$),
  '42501', 'someone not signed in cannot report');

select t.is(t.err('bala', $$select public.report('visit', t.id('v_old'), 'Not a real place')$$), null,
  'a friend reports a visit');
select t.is(t.err('bala', $$select public.report('visit', t.id('v_old'), 'Again, louder')$$), null,
  'reporting it again is accepted quietly');
select t.is(t.err('chitra', $$select public.report('visit', t.id('v_old'), 'Not a real place')$$), null,
  'a second person reports it');
select t.is(t.rows('service', $$select 1 from public.reports where target_id = t.id('v_old')$$), 2::bigint,
  'the service role reads two reports, not three');
select t.is((select hidden_at from public.visits where id = t.id('v_old')), null,
  'two reporters do not hide a visit');
select t.is(t.err('dev', $$select public.report('visit', t.id('v_old'), 'Not a real place')$$), null,
  'a third person reports it');
select t.ok((select hidden_at is not null from public.visits where id = t.id('v_old')),
  'three distinct reporters hide the visit');
select t.is(t.rows('bala', $$select 1 from public.visits where id = t.id('v_old')$$), 0::bigint,
  'a friend can no longer read the hidden visit');
select t.is(t.rows('bala', $$select 1 from storage.objects where name like '%' || t.id('v_old')::text || '%'$$), 0::bigint,
  'or download its photo');
select t.is(t.rows('bala', $$select 1 from public.reactions where visit_id = t.id('v_old')$$), 0::bigint,
  'or see its reactions');
select t.is(t.rows('ana', $$select 1 from public.visits where id = t.id('v_old')$$), 1::bigint,
  'the owner still reads it');
select t.is(t.err('ana', $$update public.visits set hidden_at = null where id = t.id('v_old')$$), '42501',
  'and cannot unhide it');
select t.is(t.changed('ana', $$update public.visits set note = 'Edited after hiding' where id = t.id('v_old')$$), 1::bigint,
  'editing a hidden visit works');
select t.ok((select hidden_at is not null from public.visits where id = t.id('v_old')),
  'and leaves it hidden');

select t.is(t.err('esha', $$select public.report('profile', t.id('ana'), 'Pretending to be someone')$$), null,
  'a profile can be reported');
select t.is(t.err('esha', $$select public.report('profile', t.id('esha'), 'me')$$), '22023',
  'but not your own');
select t.is(t.err('esha', $$select public.report('place', t.id('p_seed'), 'x')$$), '22023',
  'and nothing but a visit or a profile');
select t.is(t.rows('service', $$select 1 from public.reports where target_type = 'profile' and target_user = t.id('ana')$$),
  1::bigint, 'the service role sees the profile report');

-- A deleted visit.
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_wait')$$), 1::bigint,
  'the owner marks a visit deleted');
select t.is((select note from public.visits where id = t.id('v_wait')), null,
  'which drops its note on the server');
-- The phone's tombstone is an update by id and owner, so it never makes a row.
select t.is(
  t.changed('ana', $$update public.visits set deleted_at = now()
                     where id = '00000000-0000-4000-8000-00000000dead' and user_id = t.id('ana')$$),
  0::bigint, 'a tombstone for a visit the server never had changes nothing');
select t.is(
  t.changed('bala', $$update public.visits set deleted_at = now() where id = t.id('v_old') and user_id = t.id('bala')$$),
  0::bigint, 'nor does one for somebody else''s visit');
select t.is(
  t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_wait') and user_id = t.id('ana')$$),
  1::bigint, 'the same tombstone sent again is taken');
select t.is(t.rows('bala', $$select 1 from public.visits where id = t.id('v_wait')$$), 0::bigint,
  'a friend cannot read a deleted visit');
select t.is(t.rows('ana', $$select 1 from public.visits where id = t.id('v_wait')$$), 1::bigint,
  'the owner keeps the tombstone');

-- Sync after hiding and deleting.
select t.settle();
select t.keep('bala_5', t.value('bala',
  format('select public.changes_since(%L::jsonb)', t.kept('bala_4') -> 'next_cursor')));
select t.is(t.names(t.kept('bala_5'), 'visits'), '',
  'changes_since never returns another person''s hidden or deleted visit');
select t.is(t.names(t.kept('bala_5'), 'tombstones'), 'v_old,v_wait',
  'it returns a tombstone for each instead');
select t.is(
  (select string_agg(distinct k, ',') from jsonb_array_elements(t.kept('bala_5') -> 'tombstones') e, jsonb_object_keys(e) k),
  'id', 'and a tombstone is an id, nothing else');
select t.keep('bala_all', t.value('bala', $$select public.changes_since()$$));
select t.is(t.names(t.kept('bala_all'), 'visits'), 'v_bala,v_new',
  'a sync from the start has no hidden or deleted visit of a friend either');

select t.keep('ana_all', t.value('ana', $$select public.changes_since()$$));
select t.is(t.names(t.kept('ana_all'), 'visits'), 'v_gita,v_new,v_old',
  'the owner syncs her hidden visit and a friend''s visible one, and no friend''s visit that is not visible yet');
select t.is(
  (select e ->> 'hidden' from jsonb_array_elements(t.kept('ana_all') -> 'visits') e where (e ->> 'id')::uuid = t.id('v_old')),
  'true', 'marked as hidden');
select t.is(t.names(t.kept('ana_all'), 'tombstones'), 'v_wait', 'and her own deleted visit as a tombstone');

-- Paging: two at a time gives the same set, without repeats.
select t.keep('page_1', t.value('ana', $$select public.changes_since(null, 2)$$));
select t.keep('page_2', t.value('ana',
  format('select public.changes_since(%L::jsonb, 2)', t.kept('page_1') -> 'next_cursor')));
select t.keep('page_3', t.value('ana',
  format('select public.changes_since(%L::jsonb, 2)', t.kept('page_2') -> 'next_cursor')));
select t.is(
  concat_ws(',',
    nullif(t.names(t.kept('page_1'), 'visits'), ''), nullif(t.names(t.kept('page_1'), 'tombstones'), ''))
  || ' then ' ||
  concat_ws(',',
    nullif(t.names(t.kept('page_2'), 'visits'), ''), nullif(t.names(t.kept('page_2'), 'tombstones'), '')),
  (select string_agg(name, ',' order by name) filter (where rn <= 2) || ' then '
       || string_agg(name, ',' order by name) filter (where rn > 2)
   from (select i.name, row_number() over (order by v.updated_at, v.id) rn
         from public.visits v join t.ids i on i.id = v.id
         where i.name in ('v_gita', 'v_new', 'v_old', 'v_wait')) o),
  'two pages of two hold each change exactly once, oldest change first');
select t.is(
  (select count(distinct x) from unnest(string_to_array(concat_ws(',',
     nullif(t.names(t.kept('page_1'), 'visits'), ''), nullif(t.names(t.kept('page_1'), 'tombstones'), ''),
     nullif(t.names(t.kept('page_2'), 'visits'), ''), nullif(t.names(t.kept('page_2'), 'tombstones'), '')), ',')) x),
  4::bigint, 'four changes in all');
select t.is(
  (t.kept('page_1') ->> 'has_more') || (t.kept('page_2') ->> 'has_more') || (t.kept('page_3') ->> 'has_more')
    || '|' || t.names(t.kept('page_3'), 'visits') || t.names(t.kept('page_3'), 'tombstones'),
  'truetruefalse|', 'has_more is true for a full page; the page after the last one is empty');
select t.is(t.kept('page_3') -> 'next_cursor', t.kept('page_2') -> 'next_cursor',
  'an empty page hands the cursor back unchanged');
select t.is(t.err('anon', $$select public.changes_since()$$), '42501',
  'someone not signed in cannot sync');

-- ---------------------------------------------------------------------------
-- Blocks
-- ---------------------------------------------------------------------------
select t.is(
  t.err('farid', $$insert into public.visits (id, user_id, place_id, visited_at, photo_path)
                   values (t.id('v_farid'), t.id('farid'), t.id('p_seed'), now() - interval '1 day',
                           t.path('farid', 'v_farid', 'Fr1dPhoto.jpg'))$$),
  null, 'farid has a visit');
select t.is(t.err('farid', $$insert into storage.objects (bucket_id, name)
                             values ('moments', t.path('farid', 'v_farid', 'Fr1dPhoto.jpg'))$$),
  null, 'with a photo');
select t.is(
  t.rows('farid', $$select 1 from public.visits where id = t.id('v_new')$$)
  + t.rows('ana', $$select 1 from public.visits where id = t.id('v_farid')$$)
  + t.rows('farid', $$select 1 from storage.objects where name = t.path('ana', 'v_new', 'Zq81mmTT.jpg')$$)
  + t.rows('ana', $$select 1 from storage.objects where name = t.path('farid', 'v_farid', 'Fr1dPhoto.jpg')$$),
  4::bigint, 'before the block, ana and farid read each other''s visit and photo');
select t.is(t.err('farid', $$insert into public.reactions (visit_id, user_id) values (t.id('v_new'), t.id('farid'))$$),
  null, 'and farid reacts to ana''s visit');

select t.is(t.err('ana', $$select public.block_user(t.id('farid'))$$), null, 'ana blocks farid');
select t.is(t.err('ana', $$select public.block_user(t.id('farid'))$$), null, 'blocking twice is fine');
select t.is(t.err('ana', $$select public.block_user(t.id('ana'))$$), '22023', 'nobody blocks themselves');

select t.is(
  (select count(*) from public.friendships
   where t.id('ana') in (user_a, user_b) and t.id('farid') in (user_a, user_b)),
  0::bigint, 'the block deletes the friendship');
select t.is(
  (select count(*) from public.reactions r join public.visits v on v.id = r.visit_id
   where r.user_id = t.id('farid') and v.user_id = t.id('ana')),
  0::bigint, 'and the blocked person''s reactions on the blocker''s visits');

select t.is(t.rows('farid', $$select 1 from public.profiles where id = t.id('ana')$$), 0::bigint,
  'the blocked person cannot read the blocker''s profile');
select t.is(t.rows('ana', $$select 1 from public.profiles where id = t.id('farid')$$), 0::bigint,
  'nor the blocker the blocked person''s');
select t.is(t.rows('farid', $$select 1 from public.visits where user_id = t.id('ana')$$), 0::bigint,
  'the blocked person cannot read the blocker''s visits');
select t.is(t.rows('ana', $$select 1 from public.visits where user_id = t.id('farid')$$), 0::bigint,
  'nor the blocker the blocked person''s');
select t.is(t.rows('farid', $$select 1 from storage.objects where name like t.id('ana')::text || '/%'$$), 0::bigint,
  'the blocked person cannot download the blocker''s photos or profile picture');
select t.is(t.rows('ana', $$select 1 from storage.objects where name like t.id('farid')::text || '/%'$$), 0::bigint,
  'nor the blocker the blocked person''s');
select t.is(t.rows('farid', $$select 1 from public.find_profiles('ana')$$), 0::bigint,
  'the blocker cannot be found by handle');
select t.is(t.rows('ana', $$select 1 from public.find_profiles('farid')$$), 0::bigint,
  'nor the blocked person');
select t.is(t.rows('farid', $$select 1 from public.blocks$$), 0::bigint,
  'the blocked person cannot see the block');
select t.is(t.rows('ana', $$select 1 from public.blocks$$), 1::bigint,
  'the blocker can');
select t.is(t.changed('farid', $$delete from public.blocks$$), 0::bigint,
  'the blocked person cannot lift it');
select t.is(t.err('farid', $$insert into public.blocks (blocker, blocked) values (t.id('ana'), t.id('esha'))$$), '42501',
  'a block cannot be written in someone else''s name');
select t.is(t.err('farid', $$select public.request_friend(t.id('ana'))$$), 'P0002',
  'the blocked person cannot ask again: the profile is simply not there');
select t.is(
  t.err('farid', $$insert into public.friendships (user_a, user_b, requested_by)
                   values (least(t.id('farid'), t.id('ana')), greatest(t.id('farid'), t.id('ana')), t.id('farid'))$$),
  '42501', 'not even by writing the row');
select t.is(t.err('ana', $$select public.request_friend(t.id('farid'))$$), 'P0002',
  'nor can the blocker, until the block is lifted');
select t.is(t.err('farid', $$select public.report('profile', t.id('ana'), 'She blocked me')$$), 'P0002',
  'the blocked person cannot report the blocker');
select t.is(t.rows('ana', $$select 1 from public.blocked_profiles() where handle = 'farid_test'$$), 1::bigint,
  'the blocker still gets a list of whom they blocked');
select t.is(t.rows('farid', $$select 1 from public.blocked_profiles()$$), 0::bigint,
  'which tells the blocked person nothing');
select t.is(
  t.value('esha', $$select private.blocked_between(t.id('ana'), t.id('farid'))$$)::boolean, false,
  'the block helper tells a third person nothing about two others');

-- Belt and braces: even if a friendship row somehow sat beside a block (only
-- the database owner could write one), the block still wins.
insert into public.friendships (user_a, user_b, requested_by, status)
values (least(t.id('ana'), t.id('farid')), greatest(t.id('ana'), t.id('farid')), t.id('farid'), 'accepted');
select t.is(
  t.rows('farid', $$select 1 from public.visits where user_id = t.id('ana')$$)
  + t.rows('ana', $$select 1 from public.visits where user_id = t.id('farid')$$)
  + t.rows('farid', $$select 1 from storage.objects where name like t.id('ana')::text || '/%'$$),
  0::bigint, 'a block beats a friendship row that should not exist');
delete from public.friendships
where t.id('ana') in (user_a, user_b) and t.id('farid') in (user_a, user_b);

select t.settle();
select t.keep('farid_all', t.value('farid', $$select public.changes_since()$$));
select t.is(
  t.names(t.kept('farid_all'), 'visits') || '|' || t.names(t.kept('farid_all'), 'tombstones') || '|'
    || (select string_agg(i.name, ',' order by i.name)
        from jsonb_array_elements(t.kept('farid_all') -> 'profiles') e join t.ids i on i.id = (e ->> 'id')::uuid)
    || '|' || jsonb_array_length(t.kept('farid_all') -> 'friendships'),
  'v_farid||farid|0', 'after the block, a sync holds nothing of the blocker');

select t.is(t.err('ana', $$select public.unblock_user(t.id('farid'))$$), null, 'ana lifts the block');
select t.is(
  t.rows('farid', $$select 1 from public.profiles where id = t.id('ana')$$)
  || '/' || t.rows('farid', $$select 1 from public.visits where user_id = t.id('ana')$$),
  '1/0', 'the profile is readable again, the visits are not: they are no longer friends');

-- ---------------------------------------------------------------------------
-- Finding people
-- ---------------------------------------------------------------------------
select t.is(
  (select t.value('esha', $$select string_agg(handle, ',' order by handle) from public.find_profiles('  @AN')$$)),
  'ana_k', 'find_profiles matches the start of a handle, whatever the case');
select t.is(t.rows('esha', $$select 1 from public.find_profiles('a')$$), 0::bigint,
  'one letter is not enough to search');
select t.is(t.rows('esha', $$select 1 from public.find_profiles('%%')$$), 0::bigint,
  'wildcards do not list everyone');
select t.is(t.rows('esha', $$select 1 from public.find_profiles('ana__')$$), 0::bigint,
  'and an underscore is an underscore');
select t.is(t.rows('esha', $$select 1 from public.find_profiles('esha')$$), 0::bigint,
  'the caller is not in their own results');
select t.is(t.err('anon', $$select 1 from public.find_profiles('ana')$$), '42501',
  'someone not signed in cannot search');

-- ---------------------------------------------------------------------------
-- Removing a friend, deleting an account
-- ---------------------------------------------------------------------------
select t.is(t.value('chitra', $$select public.remove_friend(t.id('ana'))$$)::boolean, true, 'either side can remove a friendship');
select t.is(t.rows('chitra', $$select 1 from public.visits where user_id = t.id('ana')$$), 0::bigint,
  'and with it the access');
select t.is(t.value('esha', $$select public.remove_friend(t.id('ana'))$$)::boolean, false,
  'removing a friendship that is not there does nothing');

insert into t.ids select 'p_dev', t.value('dev',
  $$select public.upsert_place('manual', null, 'Dev''s Corner', 12.9700, 77.6000)$$)::uuid;
select t.is(t.err('dev', $$insert into public.push_tokens (user_id, device_id, apns_token, environment)
                           values (t.id('dev'), 'DEVICE-0009', repeat('09', 32), 'production')$$),
  null, 'dev registers a device');
select t.is(t.err('dev', $$select public.purge_orphan_places()$$), '42501',
  'the clean-up function is not for the app');

-- What auth.admin.deleteUser does to the database: the auth row goes.
delete from auth.users where id = t.id('dev');
-- And one with a visit, a reaction and a friendship.
delete from auth.users where id = t.id('gita');

select t.is(
  (select count(*) from public.profiles where id = t.id('gita'))
  + (select count(*) from public.visits where user_id = t.id('gita'))
  + (select count(*) from public.reactions where user_id = t.id('gita'))
  + (select count(*) from public.friendships where t.id('gita') in (user_a, user_b)),
  0::bigint, 'deleting an account takes its visits, reactions and friendships with it');
select t.is((select count(*) from public.places where id = t.id('p_seed')), 1::bigint,
  'and leaves the shared place they visited');

select t.is(
  (select count(*) from public.profiles where id = t.id('dev'))
  + (select count(*) from public.friendships where t.id('dev') in (user_a, user_b))
  + (select count(*) from public.push_tokens where user_id = t.id('dev'))
  + (select count(*) from public.apple_tokens where user_id = t.id('dev'))
  + (select count(*) from public.visits where user_id = t.id('dev')),
  0::bigint, 'deleting the auth user removes the profile, friendships, tokens and visits');
select t.is(
  (select count(*) || '/' || count(reporter) from public.reports where target_id = t.id('v_old')),
  '3/2', 'their report stays for the moderator, without their id');
select t.ok((select hidden_at is not null from public.visits where id = t.id('v_old')),
  'and the visit stays hidden');
select t.is(t.value('service', $$select public.purge_orphan_places()$$), '1',
  'the service role clears the manual place nobody owns or uses any more');
select t.is((select count(*) from public.places where id in (t.id('p_dev'), t.id('p_manual'), t.id('p_seed'))), 2::bigint,
  'and only that one');

select t.finish();
rollback;
