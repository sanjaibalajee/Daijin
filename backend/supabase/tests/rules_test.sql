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
-- visit, the moment the server first had it and its files are moved back so
-- that its two hours end right now; updated_at stays as it was, as it would
-- have. Only the table's owner can do this, never the app.
create function t.turn_visible(visit text) returns text language plpgsql as $$
declare
  at_once timestamptz := clock_timestamp();
begin
  alter table public.visits disable trigger visits_before_write;
  update public.visits
  set visited_at = at_once - interval '2 hours',
      created_at = least(created_at, at_once - interval '2 hours'),
      photo_changed_at = least(photo_changed_at, at_once - interval '2 hours'),
      visible_at = at_once
  where id = t.id(visit);
  alter table public.visits enable trigger visits_before_write;
  update storage.objects
  set created_at = at_once - interval '2 hours'
  where name like '%/' || t.id(visit)::text || '-%';
  return '# two hours pass for ' || visit;
end
$$;

-- As if the visit and its files had gone up that long ago. A visit written
-- now is otherwise two hours from being anyone else's to read, whatever time
-- it says it happened at.
create function t.age(visit text, how_long interval) returns text language plpgsql as $$
declare
  back_then timestamptz := clock_timestamp() - how_long;
begin
  alter table public.visits disable trigger visits_before_write;
  update public.visits
  set created_at = back_then,
      photo_changed_at = back_then,
      visible_at = greatest(visited_at, back_then) + interval '2 hours'
  where id = t.id(visit);
  alter table public.visits enable trigger visits_before_write;
  update storage.objects
  set created_at = back_then
  where name like '%/' || t.id(visit)::text || '-%';
  return '# ' || visit || ' went up ' || how_long || ' ago';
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
  ('hari',   '88888888-8888-4888-8888-888888888888'),  -- signed in, never made a profile
  ('v_old',  'aaaaaaaa-0000-4000-8000-000000000001'),  -- ana, three days ago
  ('v_new',  'aaaaaaaa-0000-4000-8000-000000000002'),  -- ana, ten minutes ago
  ('v_wait', 'aaaaaaaa-0000-4000-8000-000000000003'),  -- ana, half an hour ago
  ('v_bala', 'aaaaaaaa-0000-4000-8000-000000000004'),
  ('v_esha', 'aaaaaaaa-0000-4000-8000-000000000005'),
  ('v_farid','aaaaaaaa-0000-4000-8000-000000000006'),
  ('v_gita', 'aaaaaaaa-0000-4000-8000-000000000007'),
  ('v_none', 'aaaaaaaa-0000-4000-8000-000000000008'),  -- never saved
  ('v_apple','aaaaaaaa-0000-4000-8000-000000000009'),  -- esha, at an Apple place
  ('v_late', 'aaaaaaaa-0000-4000-8000-00000000000a');  -- esha, "three hours ago", sent now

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
  'accept_friend, answer_plan, block_user, blocked_profiles, cancel_plan, changes_since, find_profiles, handle_status, '
    || 'leave_note, leave_plan, open_note, remove_friend, remove_note, remove_reply, report, request_friend, '
    || 'save_plan, send_reply, set_favourites, settle_plan, thank_note, together, unblock_user, upsert_place',
  'a signed-in user can call exactly the twenty-four app functions'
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
select t.is(
  t.rows('ana', 'select 1 from private.limits') + t.rows('ana', 'select 1 from private.daily_counts')
    + t.rows('ana', 'select 1 from private.friend_asks'),
  -3::bigint, 'nor the limits, the counters or who asked whom');

-- A. Nothing about a place says who made it or when.
select t.is(
  (select string_agg(a.attname, ', ' order by a.attname)
   from pg_attribute a
   where a.attrelid = 'public.places'::regclass and a.attnum > 0 and not a.attisdropped
     and has_column_privilege('authenticated', a.attrelid, a.attnum, 'select')),
  'category, city, id, lat, lng, name, provider, provider_place_id',
  'a signed-in user reads these columns of a place, and not who made it or when');
select t.is(has_table_privilege('authenticated', 'public.places', 'select'), false,
  'so "select *" on places is refused');
-- H. A request is made through request_friend() or not at all.
select t.is(has_any_column_privilege('authenticated', 'public.friendships', 'insert'), false,
  'a signed-in user cannot insert a friendship row');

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

-- E. The row is its owner's. Others get a card through sync or search.
select t.is(t.rows('esha', $$select 1 from public.profiles where id = t.id('ana')$$), 0::bigint,
  'a stranger cannot read a profile row');
select t.is(t.rows('esha', $$select 1 from public.profiles$$), 1::bigint,
  'the table cannot be dumped: a user sees one row, their own');
select t.is(t.rows('ana', $$select adult_confirmed_at, consent_at, created_at from public.profiles where id = t.id('ana')$$),
  1::bigint, 'the owner reads their own full row');
select t.is(t.rows('esha', $$select 1 from private.cards_for(array[t.id('ana'), t.id('bala')])$$), 0::bigint,
  'and nobody''s card is handed to a stranger by id');
select t.is(t.rows('esha', $$select 1 from public.profiles where consent_at is not null$$), 1::bigint,
  'nor can the confirmation times of others be probed');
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

-- I. Reserved and blocked words, anywhere, through digits and separators.
select t.is(
  t.err('hari', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('hari'), 'the_0ff1c1al_hari', 'Hari', now(), now())$$),
  '23514', 'a reserved word inside a handle is refused, digits for letters or not');
select t.is(
  t.err('hari', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('hari'), 'hari_h', 'Daijin Support', now(), now())$$),
  '23514', 'a reserved word in a display name is refused');
select t.is(
  t.err('hari', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('hari'), 'hari_h', 'D 4 1 J 1 N · team', now(), now())$$),
  '23514', 'spaced out and in digits as well');
select t.is(t.err('ana', $$update public.profiles set display_name = 'Adm!n Ana' where id = t.id('ana')$$),
  '23514', 'or with a sign for a letter');
select t.is(t.err('ana', $$update public.profiles set display_name = 'm.0.r.0.n' where id = t.id('ana')$$),
  '23514', 'a listed word in a display name is found the same way');
select t.is(
  (select string_agg(v.text || ':' || v.usage, ', ')
   from (values
     ('m0der4t0r_x', 'handle'), ('staff', 'handle'), ('x_5t4ff_x', 'handle'), ('he1p', 'handle'), ('h_e_l_p', 'handle'),
     ('root', 'handle'), ('Verified Vani', 'name'), ('Help Desk', 'name'), ('0wner of an 1d10t', 'text'), ('mo-ron', 'text'),
     ('padmini_admin', 'handle'), ('Padmini from Support', 'name'), ('SYSTEM', 'handle'), ('padmin', 'handle')
   ) v (text, usage)
   where not private.has_banned_word(v.text, v.usage)),
  null, 'each of these is caught');
select t.is(
  (select string_agg(v.text || ':' || v.usage, ', ')
   from (values
     ('phelps_fan', 'handle'), ('roots_n_shoots', 'handle'), ('Helpful Hema', 'name'), ('Owner of a cafe', 'name'),
     ('the staff were kind', 'text'), ('official opening, with the team', 'text'), ('Masala dosa', 'text'),
     ('padmini_22', 'handle'), ('Padmini R', 'name'), ('Badminton Bala', 'name')
   ) v (text, usage)
   where private.has_banned_word(v.text, v.usage)),
  null, 'and none of these is: a short word inside a name, a reserved word in a note, a name that only holds one');
select t.is((select count(*) from public.profiles where id = t.id('hari')), 0::bigint,
  'the one who was refused still has no profile');

-- ---------------------------------------------------------------------------
-- Places
-- ---------------------------------------------------------------------------
select t.is(
  t.err('ana', $$insert into public.places (provider, provider_place_id, name, lat, lng)
                 values ('seed', 'demo-x', 'Sneaky', 13.0, 80.2)$$),
  '42501', 'a place cannot be written straight into the table');

-- B. The starter catalogue is the service role's to load, from the files the
-- app ships. A phone points at a starter place by its id and that is all.
select t.is(t.err('ana', $$select public.upsert_place('seed', 'demo-chennai-001', null, null, null)$$),
  'P0002', 'a starter place that was never loaded cannot be made by a phone');
select t.is(t.err('ana', $$select public.load_seed_places('{"city":"chennai","places":[]}'::jsonb)$$),
  '42501', 'nor can a phone load the catalogue');
select t.is(
  t.value('service', $$select public.load_seed_places('{"schema":1,"city":"chennai","places":[
    {"id":"demo-chennai-001","name":"Kaapi Corner","category":"cafe","lat":13.05,"lon":80.25,"area":"Mylapore"},
    {"id":"demo-chennai-002","name":"Idli House","category":"restaurant","lat":13.04,"lon":80.26}]}'::jsonb)$$),
  '2', 'the service role loads a places file as the app ships it');

insert into t.ids select 'p_seed', t.value('ana',
  $$select public.upsert_place('seed', 'demo-chennai-001', null, null, null)$$)::uuid;

select t.is(
  t.value('bala', $$select public.upsert_place('seed', 'demo-chennai-001', null, null, null)$$)::uuid,
  t.id('p_seed'), 'upsert_place gives the same row for the same provider id');
select t.is(
  t.err('bala', $$select public.upsert_place('seed', 'demo-chennai-001', 'Another Name', null, null)$$)
    || '/' || t.err('bala', $$select public.upsert_place('seed', 'demo-chennai-001', null, 13.0501, 80.2501)$$)
    || '/' || t.err('bala', $$select public.upsert_place('seed', 'demo-chennai-001', null, null, null, 'bengaluru')$$)
    || '/' || t.err('bala', $$select public.upsert_place('seed', 'demo-chennai-001', null, null, null, null, 'bar')$$),
  '22023/22023/22023/22023', 'a phone cannot rename, move or re-file a starter place');
select t.is(
  (select name || '|' || lat || '|' || lng || '|' || city || '|' || category || '|' || coalesce(created_by::text, 'nobody')
   from public.places where id = t.id('p_seed')),
  'Kaapi Corner|13.05|80.25|chennai|cafe|nobody', 'the row is as the catalogue has it, with no maker');
select t.is(
  t.value('service', $$select public.load_seed_places('{"city":"chennai","places":[
    {"id":"demo-chennai-001","name":"Kaapi Corner","category":"cafe","lat":13.05,"lon":80.25},
    {"id":"demo-chennai-002","name":"Idli House Annexe","category":"restaurant","lat":13.04,"lon":80.26}]}'::jsonb)$$),
  '1', 'loading a file again changes only the place that changed');
select t.is(
  t.err('service', $$insert into public.places (provider, provider_place_id, name, lat, lng, created_by)
                     values ('seed', 'demo-chennai-003', 'Has A Maker', 13.0, 80.2, t.id('ana'))$$),
  '23514', 'a starter place never has a maker, whoever writes it');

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

-- B. An Apple place is its identifier and a city. Apple's name, coordinate and
-- kind are never stored, and nobody can give the shared row a name.
insert into t.ids select 'p_apple', t.value('bala',
  $$select public.upsert_place('apple', 'I7C250D2CDCB364A', null, null, null, 'Chennai')$$)::uuid;
select t.is(
  t.value('ana', $$select public.upsert_place('apple', 'I7C250D2CDCB364A', null, null, null, 'bengaluru')$$)::uuid,
  t.id('p_apple'), 'an Apple place is one row per place identifier');
select t.is(
  t.err('ana', $$select public.upsert_place('apple', 'I7C250D2CDCB364A', 'Dosa near work', null, null)$$)
    || '/' || t.err('ana', $$select public.upsert_place('apple', 'I7C250D2CDCB364A', null, 12.9717, 77.5947)$$)
    || '/' || t.err('ana', $$select public.upsert_place('apple', 'I7C250D2CDCB364B', 'First to name it', 12.9717, 77.5947)$$)
    || '/' || t.err('ana', $$select public.upsert_place('apple', 'I7C250D2CDCB364A', null, null, null, null, 'cafe')$$),
  '22023/22023/22023/22023', 'a name, a coordinate or a kind sent with an Apple identifier is refused');
select t.is(
  (select concat_ws('|', provider_place_id, name, lat::text, lng::text, city, category, created_by::text)
   from public.places where id = t.id('p_apple')),
  'I7C250D2CDCB364A|chennai', 'the shared row holds the identifier and the city, and nothing else');
insert into t.ids select 'p_apple_far', t.value('esha',
  $$select public.upsert_place('apple', 'I0000000000000FA', null, null, null, 'atlantis')$$)::uuid;
select t.is((select city from public.places where id = t.id('p_apple_far')), null,
  'a city the catalogue does not have is not kept');
select t.is(
  t.err('service', $$insert into public.places (provider, provider_place_id, name, lat, lng)
                     values ('apple', 'I0000000000000FB', 'Apple''s own name', 12.97, 77.59)$$),
  '23514', 'the table itself refuses an Apple row with a name or a coordinate');
select t.is(t.err('ana', $$select public.upsert_place('apple', null, null, null, null)$$),
  '22023', 'a provider place needs its identifier');
select t.is(t.err('ana', $$select public.upsert_place('manual', 'x-1', 'Has identifier', 12.97, 77.59)$$),
  '22023', 'a manual place has none');
select t.is(t.err('ana', $$select public.upsert_place('manual', null, 'Idiot Cafe', 13.1, 80.1)$$),
  '23514', 'a place name with a listed word is refused');
select t.is(t.err('ana', $$select public.upsert_place('google', 'x', 'Somewhere', 13.1, 80.1)$$),
  '22023', 'an unknown provider is refused');
select t.is(t.err('anon', $$select public.upsert_place('manual', null, 'Somewhere', 13.1, 80.1)$$),
  '42501', 'someone not signed in cannot add a place');

select t.is(t.err('ana', $$select public.upsert_place('manual', null, '   ', 13.1, 80.1)$$)
    || '/' || t.err('ana', $$select public.upsert_place('manual', null, 'No spot', null, null)$$),
  '22023/22023', 'a manual place needs its name and its spot');

select t.is(t.rows('esha', $$select 1 from public.places where id = t.id('p_seed')$$), 1::bigint,
  'a starter place is read by everyone signed in');
-- A. Who was where first, and when.
select t.is(
  t.rows('esha', $$select created_by from public.places$$) + t.rows('esha', $$select created_at from public.places$$)
    + t.rows('esha', $$select updated_at from public.places$$) + t.rows('esha', $$select * from public.places$$),
  -4::bigint, 'who made a place, and when, cannot be selected at all');
select t.is(
  t.rows('esha', $$select 1 from public.places where provider = 'apple'$$)
    + t.rows('ana', $$select 1 from public.places where id = t.id('p_apple')$$)
    + t.rows('bala', $$select 1 from public.places where provider_place_id = 'I7C250D2CDCB364A'$$),
  0::bigint, 'an Apple row, which appears when somebody first goes there, is read by nobody without a visit there');
select t.is(
  (select count(*) from public.places where provider in ('seed', 'apple') and created_by is not null),
  0::bigint, 'and no shared row records who was first');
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

-- D. The phone says "three days ago". The server has had the row for a moment.
select t.ok(
  (select visible_at = created_at + interval '2 hours' and visible_at > now() + interval '119 minutes'
     and note = 'Filter coffee and a bun'
   from public.visits where id = t.id('v_old')),
  'the server counts the two hours from when it first had the visit, not from the time the phone gave, and trims the note');
select t.is(
  (select concat_ws('|', lat::text, lng::text, place_label) from public.visits where id = t.id('v_old')), '',
  'a visit at a starter place carries no coordinate and no label');
-- From here on, as if it had gone up three days ago.
select t.age('v_old', interval '3 days');
select t.ok(
  (select visible_at = created_at + interval '2 hours' and visible_at < now() - interval '2 days'
   from public.visits where id = t.id('v_old')),
  'so by now its two hours are long over');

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
  t.err('esha', $$insert into public.visits (id, user_id, place_id, visited_at, created_at)
                  values (gen_random_uuid(), t.id('esha'), t.id('p_seed'), now() - interval '2 days', now() - interval '2 days')$$)
    || '/' || t.err('esha', $$update public.visits set created_at = now() - interval '2 days' where id = t.id('v_esha')$$)
    || '/' || t.err('esha', $$update public.visits set photo_changed_at = now() - interval '2 days' where id = t.id('v_esha')$$),
  '42501/42501/42501', 'the phone cannot say when the server first had a visit or its photo');
select t.is(
  t.err('hari', $$insert into public.visits (id, user_id, place_id, visited_at)
                  values (gen_random_uuid(), t.id('hari'), t.id('p_seed'), now() - interval '1 day')$$),
  '23503', 'someone without a profile cannot write a visit');
select t.is(
  t.err('ana', $$insert into public.visits (id, user_id, place_id, visited_at, note)
                 values (gen_random_uuid(), t.id('ana'), t.id('p_seed'), now() - interval '1 day', 'what an 1.d.1.0.t')$$),
  '23514', 'a listed word in a note is found through digits and dots');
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
                  on conflict (visit_id, user_id, kind) do nothing$$),
  null, 'the phone gives the same paw again without an error');
select t.is(t.rows('bala', $$select 1 from public.reactions where visit_id = t.id('v_old') and user_id = t.id('bala')$$), 1::bigint,
  'and it is still one paw');
select t.is(
  t.err('esha', $$insert into public.reactions (visit_id, user_id, kind) values (t.id('v_old'), t.id('esha'), 'paw')
                  on conflict (visit_id, user_id, kind) do nothing$$),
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
-- v_old's files, too, as if they had gone up with it.
select t.age('v_old', interval '3 days');
-- F. A sign-in that has no profile, or outlived it, stores nothing.
select t.is(t.err('hari', $$insert into storage.objects (bucket_id, name)
                            values ('moments', t.id('hari')::text || '/avatar-Face0002.jpg')$$),
  '42501', 'someone without a profile cannot upload a file');
select t.is(t.err('hari', $$select public.upsert_place('apple', 'I0000000000000FC', null, null, null)$$),
  '42501', 'or add a place');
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
  'ana,bala', 'so do my profile and my friend''s; someone else who reacted is an id and nothing more');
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
select t.ok(t.kept('bala_1')::text !~* '(created_by|consent|adult|photo_changed)',
  'nor says who made a place, when a row was made, or when anybody confirmed anything');
select t.is(
  (select string_agg(distinct k, ',' order by k)
   from jsonb_array_elements(t.kept('bala_1') -> 'profiles') e, jsonb_object_keys(e) k),
  'avatar_path,display_name,handle,id', 'a synced profile is the four card fields');
select t.is(
  (select string_agg(distinct k, ',' order by k)
   from jsonb_array_elements(t.kept('bala_1') -> 'places') e, jsonb_object_keys(e) k),
  'category,city,id,lat,lng,name,provider,provider_place_id', 'and a synced place has no maker and no time');
select t.is(t.rows('bala', $$select 1 from private.cards_for(array[t.id('ana'), t.id('farid'), t.id('esha'), t.id('gita')])$$),
  1::bigint, 'by id, a card is given for a friend and for nobody else');
select t.is(t.rows('ana', $$select 1 from private.cards_for(array[t.id('gita')])$$), 1::bigint,
  'and for someone whose request is waiting');
select t.is(
  (select string_agg(distinct k, ',' order by k)
   from jsonb_array_elements(t.kept('bala_1') -> 'visits') e, jsonb_object_keys(e) k),
  'hidden,id,lat,lng,note,photo_path,place_id,place_label,reactions,thumb_path,updated_at,user_id,visible_at,visited_at',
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
select t.age('v_gita', interval '4 hours');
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
-- G. What a deleted visit keeps: its id, its owner and the time of the delete.
select t.is(
  (select concat_ws('|', place_id::text, note, photo_path, thumb_path, lat::text, lng::text, place_label)
   from public.visits where id = t.id('v_wait')),
  '', 'which blanks its place, note, photo paths, coordinate and label on the server at once');
select t.ok(
  (select visited_at = deleted_at and visible_at = deleted_at and deleted_at > now() - interval '1 minute'
   from public.visits where id = t.id('v_wait')),
  'and leaves no time but that of the delete');
select t.is((select count(*) from public.reactions where visit_id = t.id('v_wait')), 0::bigint,
  'and takes its paws with it');
select t.is(t.rows('bala', $$select 1 from public.places where id = t.id('p_manual')$$), 0::bigint,
  'so the manual place it was at is nobody else''s to read any more');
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
select t.age('v_farid', interval '1 day');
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

select t.is(
  t.rows('farid', $$select 1 from public.profiles where id = t.id('ana')$$)
    + t.rows('farid', $$select 1 from private.cards_for(array[t.id('ana')])$$), 0::bigint,
  'the blocked person cannot read the blocker''s profile');
select t.is(
  t.rows('ana', $$select 1 from public.profiles where id = t.id('farid')$$)
    + t.rows('ana', $$select 1 from private.cards_for(array[t.id('farid')])$$), 0::bigint,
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
  t.rows('farid', $$select 1 from public.find_profiles('ana_k')$$)
  || '/' || t.rows('farid', $$select 1 from private.cards_for(array[t.id('ana')])$$)
  || '/' || t.rows('farid', $$select 1 from public.visits where user_id = t.id('ana')$$),
  '1/0/0', 'she can be found again; her card and visits are not his: they are no longer friends');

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
-- B. At an Apple place, what is the user's own travels with the visit
-- ---------------------------------------------------------------------------
-- Hari makes a profile at last and becomes Esha's friend.
select t.is(
  t.err('hari', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                  values (t.id('hari'), 'hari_test', 'Hari', now(), now())$$),
  null, 'hari makes a profile');
select t.is(t.value('hari', $$select public.request_friend(t.id('esha'))$$), 'pending', 'hari asks esha');
select t.is(t.err('esha', $$select public.accept_friend(t.id('hari'))$$), null, 'esha accepts');

select t.is(
  t.err('esha', $$insert into public.visits (id, user_id, place_id, visited_at, note, lat, lng, place_label)
                  values (t.id('v_apple'), t.id('esha'), t.id('p_apple'), now() - interval '5 hours',
                          'Ghee podi dosa', 12.97161, 77.59462, '  The  dosa place ')$$),
  null, 'a visit at an Apple place is stored with where the photo was taken and the user''s own label');
select t.is(
  (select lat || '|' || lng || '|' || place_label from public.visits where id = t.id('v_apple')),
  '12.97161|77.59462|The dosa place', 'both are kept, the label tidied');
select t.is(t.err('esha', $$update public.visits set place_label = 'Idiot corner' where id = t.id('v_apple')$$),
  '23514', 'a label with a listed word is refused');
select t.is(
  t.err('esha', $$update public.visits set lng = null where id = t.id('v_apple')$$)
    || '/' || t.err('esha', $$update public.visits set place_label = repeat('x', 81) where id = t.id('v_apple')$$)
    || '/' || t.err('esha', $$update public.visits set lat = 91 where id = t.id('v_apple')$$),
  '23514/23514/23514', 'so are half a coordinate, a label longer than 80 and a latitude off the map');
select t.is(
  t.err('esha', $$update public.visits set lat = 13.05, lng = 80.25, place_label = 'My name for it'
                  where id = t.id('v_esha')$$),
  null, 'the same fields sent for a visit at a starter place are taken');
select t.is(
  (select concat_ws('|', lat::text, lng::text, place_label) from public.visits where id = t.id('v_esha')), '',
  'and dropped: the catalogue already says where and what that place is');

select t.is(t.rows('esha', $$select 1 from public.places where id = t.id('p_apple')$$), 1::bigint,
  'whoever has a visit at an Apple place reads its row');
select t.is(
  t.rows('hari', $$select 1 from public.places where id = t.id('p_apple')$$)
    + t.rows('hari', $$select 1 from public.visits where id = t.id('v_apple')$$),
  0::bigint, 'her friend reads neither the row nor the visit while the two hours run');
select t.age('v_apple', interval '5 hours');
select t.is(
  t.rows('hari', $$select 1 from public.visits
                   where id = t.id('v_apple') and lat = 12.97161 and place_label = 'The dosa place'$$)
    || '/' || t.rows('hari', $$select 1 from public.places
                               where id = t.id('p_apple') and name is null and lat is null and lng is null
                                 and provider_place_id = 'I7C250D2CDCB364A'$$),
  '1/1', 'then he reads the visit with its spot and label, and a bare row to look the place up by');
select t.is(t.rows('ana', $$select 1 from public.places where id = t.id('p_apple')$$), 0::bigint,
  'and still nobody else does');
select t.is(t.err('hari', $$insert into public.saved_places (user_id, place_id) values (t.id('hari'), t.id('p_manual'))$$),
  '42501', 'a manual place that is not his to read cannot be saved by guessing its id');

select t.settle();
select t.keep('hari_1', t.value('hari', $$select public.changes_since()$$));
select t.is(
  (select concat_ws('|', e ->> 'lat', e ->> 'lng', e ->> 'place_label')
   from jsonb_array_elements(t.kept('hari_1') -> 'visits') e where (e ->> 'id')::uuid = t.id('v_apple')),
  '12.97161|77.59462|The dosa place', 'sync carries the visit''s own spot and label');
select t.is(
  (select concat_ws('|', e ->> 'provider', e ->> 'provider_place_id', e ->> 'name', e ->> 'lat', e ->> 'lng', e ->> 'city')
   from jsonb_array_elements(t.kept('hari_1') -> 'places') e where (e ->> 'id')::uuid = t.id('p_apple')),
  'apple|I7C250D2CDCB364A|chennai', 'and the Apple place as an identifier and a city');

-- ---------------------------------------------------------------------------
-- D. The two hours are the server's
-- ---------------------------------------------------------------------------
select t.is(
  t.err('esha', $$insert into public.visits (id, user_id, place_id, visited_at, note, photo_path)
                  values (t.id('v_late'), t.id('esha'), t.id('p_seed'), now() - interval '3 hours', 'Rose milk',
                          t.path('esha', 'v_late', 'LatePhoto1.jpg'))$$),
  null, 'esha sends a visit that says it happened three hours ago');
select t.is(t.rows('hari', $$select 1 from public.visits where id = t.id('v_late')$$), 0::bigint,
  'her friend cannot read it: the server has had it for a moment, whatever time it carries');
select t.is(t.err('hari', $$insert into public.reactions (visit_id, user_id) values (t.id('v_late'), t.id('hari'))$$),
  '42501', 'or react to it');
select t.is(t.err('esha', $$insert into storage.objects (bucket_id, name)
                            values ('moments', t.path('esha', 'v_late', 'LatePhoto1.jpg'))$$),
  null, 'its photo goes up');

select t.age('v_late', interval '3 hours');
select t.is(
  t.rows('hari', $$select 1 from public.visits where id = t.id('v_late')$$)
    + t.rows('hari', $$select 1 from storage.objects where name = t.path('esha', 'v_late', 'LatePhoto1.jpg')$$),
  2::bigint, 'once the server has had both for two hours, he reads the visit and its photo');
select t.is(t.changed('esha', $$update public.visits set note = 'Rose milk, extra cold' where id = t.id('v_late')$$)
    + t.rows('hari', $$select 1 from public.visits where id = t.id('v_late')$$),
  2::bigint, 'editing the note does not start the wait again');

select t.is(
  t.changed('esha', $$update public.visits set photo_path = t.path('esha', 'v_late', 'Swapped002.jpg')
                      where id = t.id('v_late')$$),
  1::bigint, 'esha points the visit at another photo');
select t.is(
  t.rows('hari', $$select 1 from public.visits where id = t.id('v_late')$$)
    + t.rows('hari', $$select 1 from storage.objects where name like '%' || t.id('v_late')::text || '%'$$),
  0::bigint, 'which starts the two hours again, for the visit and for every file of it');
select t.is(t.err('esha', $$insert into storage.objects (bucket_id, name)
                            values ('moments', t.path('esha', 'v_late', 'Swapped002.jpg'))$$),
  null, 'the new photo goes up');
select t.age('v_late', interval '3 hours');
select t.is(
  t.rows('hari', $$select 1 from public.visits where id = t.id('v_late')$$)
    + t.rows('hari', $$select 1 from storage.objects where name = t.path('esha', 'v_late', 'Swapped002.jpg')$$),
  2::bigint, 'two hours on, he reads both again');
select t.is(
  t.changed('esha', $$delete from storage.objects where name = t.path('esha', 'v_late', 'Swapped002.jpg')$$)
    || '/' || coalesce(t.err('esha', $$insert into storage.objects (bucket_id, name)
                                       values ('moments', t.path('esha', 'v_late', 'Swapped002.jpg'))$$), 'stored'),
  '1/stored', 'esha removes the file and uploads another under the same name');
select t.is(
  t.rows('hari', $$select 1 from storage.objects where name = t.path('esha', 'v_late', 'Swapped002.jpg')$$)
    || '/' || t.rows('esha', $$select 1 from storage.objects where name = t.path('esha', 'v_late', 'Swapped002.jpg')$$),
  '0/1', 'the new picture is hers alone for two hours: the path did not change, the file did');

-- ---------------------------------------------------------------------------
-- G. A deleted visit is blanked at once and removed after thirty days
-- ---------------------------------------------------------------------------
select t.age('v_late', interval '3 hours');
select t.is(t.err('hari', $$insert into public.reactions (visit_id, user_id) values (t.id('v_late'), t.id('hari'))$$),
  null, 'hari leaves a paw on the visit');
select t.is(
  t.changed('esha', $$update public.visits set deleted_at = now() where id = t.id('v_late') and user_id = t.id('esha')$$),
  1::bigint, 'esha deletes it');
select t.is(
  (select concat_ws('|', place_id::text, note, photo_path, thumb_path, lat::text, lng::text, place_label)
   from public.visits where id = t.id('v_late')),
  '', 'the row keeps no place, note, path, coordinate or label');
select t.ok(
  (select visited_at = deleted_at and visible_at = deleted_at and deleted_at > now() - interval '1 minute'
   from public.visits where id = t.id('v_late')),
  'and no time but that of the delete');
select t.is((select count(*) from public.reactions where visit_id = t.id('v_late')), 0::bigint, 'nor its paws');
select t.is(
  t.changed('esha', $$update public.visits set note = 'Still here', place_id = t.id('p_seed'),
                        photo_path = t.path('esha', 'v_late', 'Swapped002.jpg')
                      where id = t.id('v_late')$$)
    || '/' || (select concat_ws('|', place_id::text, note, photo_path) from public.visits where id = t.id('v_late')),
  '1/', 'while it is deleted nothing can be written back onto it');
select t.is(t.rows('hari', $$select 1 from storage.objects where name like '%' || t.id('v_late')::text || '%'$$), 0::bigint,
  'and its files are no longer anybody else''s to download');

-- Shared again and taken back again before the two hours were over: hari read
-- the first version, so his phone has to hear of it.
select t.is(
  t.changed('esha', $$update public.visits set deleted_at = null, place_id = t.id('p_seed'), visited_at = now() - interval '1 hour',
                        photo_path = t.path('esha', 'v_late', 'Swapped003.jpg')
                      where id = t.id('v_late')$$)
    || '/' || t.rows('hari', $$select 1 from public.visits where id = t.id('v_late')$$),
  '1/0', 'esha shares it again, and for two hours it is hers alone');
select t.is(t.value('hari', $$select count(*) from private.friend_tombstones('-infinity') f where f.id = t.id('v_late')$$), '0',
  'while it is shared there is no tombstone');
select t.is(
  t.changed('esha', $$update public.visits set deleted_at = now() where id = t.id('v_late')$$)
    || '/' || t.value('hari', $$select count(*) from private.friend_tombstones('-infinity') f where f.id = t.id('v_late')$$),
  '1/1', 'taken back inside those two hours, hari still gets the tombstone');
select t.is(t.err('esha', $$update public.visits set was_visible = false where id = t.id('v_late')$$), '42501',
  'and the phone cannot say that nobody had read it');

select t.is(t.err('esha', $$select public.purge_expired()$$), '42501',
  'housekeeping is not for the app');
select t.is(t.value('service', $$select public.purge_expired() ->> 'visits'$$), '0',
  'housekeeping leaves a visit deleted today');
alter table public.visits disable trigger visits_before_write;
update public.visits set deleted_at = now() - interval '31 days' where id = t.id('v_late');
alter table public.visits enable trigger visits_before_write;
select t.is(t.value('service', $$select public.purge_expired() ->> 'visits'$$), '1',
  'and removes for good the one deleted more than thirty days ago');
select t.is(
  (select string_agg(i.name, ',' order by i.name)
   from public.visits v join t.ids i on i.id = v.id where v.deleted_at is not null),
  'v_wait', 'so the only tombstone left is the one from today');

-- ---------------------------------------------------------------------------
-- H. Limits per person and day
-- ---------------------------------------------------------------------------
-- Each limit is lowered to one more than Esha has used, tried, and put back.
update private.limits set value = 1 + coalesce(
  (select max(c.n) from private.daily_counts c where c.user_id = t.id('esha') and c.what = 'profile_searches'), 0)
where name = 'profile_searches_per_day';
select t.is(
  coalesce(t.err('esha', $$select count(*) from public.find_profiles('an')$$), 'found')
    || '/' || t.err('esha', $$select count(*) from public.find_profiles('ba')$$)
    || '/' || coalesce(t.err('bala', $$select count(*) from public.find_profiles('an')$$), 'found'),
  'found/54000/found', 'the search after the day''s last one is refused, for that person only');
update private.limits set value = 300 where name = 'profile_searches_per_day';

update private.limits set value = 1 + coalesce(
  (select max(c.n) from private.daily_counts c where c.user_id = t.id('esha') and c.what = 'reports'), 0)
where name = 'reports_per_day';
select t.is(
  coalesce(t.err('esha', $$select public.report('profile', t.id('bala'), 'One more')$$), 'taken')
    || '/' || t.err('esha', $$select public.report('profile', t.id('chitra'), 'And another')$$),
  'taken/54000', 'so is the report after the day''s last one');
select t.is(
  (select count(*) from public.reports where reporter = t.id('esha') and target_id = t.id('chitra')), 0::bigint,
  'and nothing of it is kept');
update private.limits set value = 20 where name = 'reports_per_day';

update private.limits set value = 1 + coalesce(
  (select max(c.n) from private.daily_counts c where c.user_id = t.id('esha') and c.what = 'place_upserts'), 0)
where name = 'place_upserts_per_day';
select t.is(
  coalesce(t.err('esha', $$select public.upsert_place('apple', 'I0000000000000FD', null, null, null)$$), 'made')
    || '/' || t.err('esha', $$select public.upsert_place('apple', 'I7C250D2CDCB364A', null, null, null)$$)
    || '/' || t.err('esha', $$select public.upsert_place('manual', null, 'One too many', 13.2, 80.2)$$)
    || '/' || coalesce(t.err('esha', $$select public.upsert_place('seed', 'demo-chennai-001', null, null, null)$$), 'found'),
  'made/54000/54000/found',
  'so is the place after the day''s last one, new or not; pointing at a starter place is not counted');
update private.limits set value = 500 where name = 'place_upserts_per_day';

update private.limits set value = 1 where name = 'friend_requests_per_day';
select t.is(
  t.value('esha', $$select public.request_friend(t.id('bala'))$$)
    || '/' || t.err('esha', $$select public.request_friend(t.id('chitra'))$$),
  'pending/54000', 'and the friend request after the day''s last one');
update private.limits set value = 30 where name = 'friend_requests_per_day';
select t.is(
  t.err('esha', $$insert into public.friendships (user_a, user_b, requested_by)
                  values (least(t.id('esha'), t.id('chitra')), greatest(t.id('esha'), t.id('chitra')), t.id('esha'))$$),
  '42501', 'a request cannot be written straight into the table to get round the limit, however well formed');

-- Declined, and asked again.
select t.is(t.value('bala', $$select public.remove_friend(t.id('esha'))$$)::boolean, true, 'bala declines esha''s request');
select t.is(t.err('esha', $$select public.request_friend(t.id('bala'))$$), '54000',
  'esha cannot simply ask him again');
update private.friend_asks set asked_at = now() - interval '8 days'
where requester = t.id('esha') and asked = t.id('bala');
select t.is(t.value('esha', $$select public.request_friend(t.id('bala'))$$), 'pending',
  'after a week she may ask once more');

-- Stored files.
update private.limits set value = (select count(*) from storage.objects o where o.name like t.id('ana')::text || '/%')
where name = 'stored_objects';
select t.is(t.err('ana', $$insert into storage.objects (bucket_id, name)
                           values ('moments', t.id('ana')::text || '/avatar-Face0003.jpg')$$),
  '42501', 'a user who holds as many files as allowed cannot upload another');
select t.is(
  t.changed('ana', $$delete from storage.objects where name = t.path('ana', 'v_none', 'Unsaved01.jpg')$$)
    || '/' || coalesce(t.err('ana', $$insert into storage.objects (bucket_id, name)
                                      values ('moments', t.id('ana')::text || '/avatar-Face0003.jpg')$$), 'stored'),
  '1/stored', 'until one is removed');
update private.limits set value = 4000 where name = 'stored_objects';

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

-- F. Reports about Gita and her visit, and one she made.
select t.is(
  coalesce(t.err('ana', $$select public.report('visit', t.id('v_gita'), 'Made up')$$), 'taken')
    || '/' || coalesce(t.err('ana', $$select public.report('profile', t.id('gita'), 'Made up too')$$), 'taken')
    || '/' || coalesce(t.err('gita', $$select public.report('profile', t.id('bala'), 'Her words')$$), 'taken'),
  'taken/taken/taken', 'gita is reported twice, and reports someone herself');

-- What delete-account does first: the profile goes, and every row with it.
-- The sign-in itself can live for another hour.
select t.is(t.err('service', $$delete from public.profiles where id = t.id('dev')$$), null,
  'the service role deletes the profile');
select t.is(
  t.err('dev', $$insert into storage.objects (bucket_id, name) values ('moments', t.id('dev')::text || '/avatar-Face0009.jpg')$$)
    || '/' || t.err('dev', $$select public.upsert_place('manual', null, 'After the end', 12.9, 77.6)$$)
    || '/' || t.err('dev', $$select public.request_friend(t.id('ana'))$$)
    || '/' || t.err('dev', $$insert into public.visits (id, user_id, place_id, visited_at)
                             values (gen_random_uuid(), t.id('dev'), t.id('p_seed'), now() - interval '1 day')$$),
  '42501/42501/42501/23503', 'from then on that sign-in uploads nothing, adds no place, asks nobody and writes no visit');
-- Then what auth.admin.deleteUser does to the database: the auth row goes.
delete from auth.users where id = t.id('dev');
select t.is(
  t.err('dev', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
                 values (t.id('dev'), 'dev_again', 'Dev', now(), now())$$)
    || '/' || t.err('dev', $$insert into storage.objects (bucket_id, name) values ('moments', t.id('dev')::text || '/avatar-Face0009.jpg')$$),
  '23503/42501', 'and once the account is gone the sign-in cannot make a profile again to get round that');
-- And one deleted in a single step, with a visit, a reaction and a friendship.
delete from auth.users where id = t.id('gita');

select t.is(
  (select count(*) from public.profiles where id = t.id('gita'))
  + (select count(*) from public.visits where user_id = t.id('gita'))
  + (select count(*) from public.reactions where user_id = t.id('gita'))
  + (select count(*) from public.friendships where t.id('gita') in (user_a, user_b)),
  0::bigint, 'deleting an account takes its visits, reactions and friendships with it');
select t.is(
  (select count(*) from public.reports
   where target_user = t.id('gita') or target_id in (t.id('gita'), t.id('v_gita')) or reporter = t.id('gita')),
  0::bigint, 'the reports about that person and their visit, which named both');
select t.is(
  (select count(*) || '/' || count(reporter) || '/' || string_agg(reason, ',')
   from public.reports where target_id = t.id('bala') and reason not in ('One more')),
  '1/0/[removed with the reporter''s account]', 'and from a report they made, their id and their words');
select t.is(
  (select count(*) from private.daily_counts where user_id in (t.id('gita'), t.id('dev')))
  + (select count(*) from private.friend_asks where t.id('gita') in (requester, asked) or t.id('dev') in (requester, asked)),
  0::bigint, 'no counter and no record of whom they asked is left');
select t.is((select count(*) from public.places where id = t.id('p_seed')), 1::bigint,
  'the shared place they visited stays');

select t.is(
  (select count(*) from public.profiles where id = t.id('dev'))
  + (select count(*) from public.friendships where t.id('dev') in (user_a, user_b))
  + (select count(*) from public.push_tokens where user_id = t.id('dev'))
  + (select count(*) from public.apple_tokens where user_id = t.id('dev'))
  + (select count(*) from public.visits where user_id = t.id('dev')),
  0::bigint, 'deleting the auth user removes the profile, friendships, tokens and visits');
select t.is(
  (select count(*) || '/' || count(reporter) || '/' || count(*) filter (where reason like '[removed%')
   from public.reports where target_id = t.id('v_old')),
  '3/2/1', 'their report stays for the moderator as a count, without their id or their words');
select t.ok((select hidden_at is not null from public.visits where id = t.id('v_old')),
  'and the visit stays hidden');
select t.is(t.value('service', $$select public.purge_orphan_places()$$), '1',
  'the service role clears the manual place nobody owns or uses any more');
select t.is((select count(*) from public.places where id in (t.id('p_dev'), t.id('p_manual'), t.id('p_seed'))), 2::bigint,
  'and only that one');

-- An Apple row is nobody's. One that nothing points at goes after a day.
update public.places set created_at = now() - interval '2 days' where provider = 'apple';
select t.is(t.value('service', $$select public.purge_expired() ->> 'places'$$), '2',
  'housekeeping removes the Apple rows no visit or saved place points at');
select t.is((select string_agg(provider_place_id, ',') from public.places where provider = 'apple'), 'I7C250D2CDCB364A',
  'and keeps the one somebody has a visit at');

-- ===========================================================================
-- Part 9: two reactions, handles, taking back a request
-- ===========================================================================
insert into auth.users (id) values ('00000000-0000-4000-8000-0000000000a1'), ('00000000-0000-4000-8000-0000000000a2');
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at) values
  ('00000000-0000-4000-8000-0000000000a1', 'zoya_test', 'Zoya', now(), now()),
  ('00000000-0000-4000-8000-0000000000a2', 'yash_test', 'Yash', now(), now());
create function t.as_uuid(who uuid, q text) returns text language plpgsql as $$
declare answer text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', who, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', who::text, true);
  set local role authenticated;
  begin
    execute q into answer;
  exception when others then
    answer := 'error ' || sqlstate;
  end;
  perform t.back();
  return coalesce(answer, '');
end $$;
grant execute on function t.back() to authenticated;
grant usage on schema t to authenticated;
create function t.zoya(q text) returns text language sql as $$ select t.as_uuid('00000000-0000-4000-8000-0000000000a1', q) $$;
create function t.yash(q text) returns text language sql as $$ select t.as_uuid('00000000-0000-4000-8000-0000000000a2', q) $$;

select t.is(t.zoya($$select public.handle_status('nobody_here')$$), 'free', 'a handle nobody has is free');
select t.is(t.zoya($$select public.handle_status('Yash_Test')$$), 'taken', 'someone else''s is taken, whatever the capitals');
select t.is(t.zoya($$select public.handle_status('zoya_test')$$), 'yours', 'my own is mine');
select t.is(t.zoya($$select public.handle_status('daijin_admin')$$), 'not_allowed', 'a reserved word is refused before trying');
select t.is(t.zoya($$select public.handle_status('ab')$$), 'not_allowed', 'and so is one that is too short');
select t.is(t.err('anon', $$select public.handle_status('nobody_here')$$), '42501', 'only signed-in people can ask');

select t.is(t.zoya($$with x as (update public.profiles set handle = 'zoya_new' where id = auth.uid() returning handle) select handle::text from x$$), 'zoya_new', 'the first change goes through');
select t.is(t.yash($$select public.handle_status('zoya_test')$$), 'taken', 'the handle she gave up is held');
select t.is(t.yash($$with x as (update public.profiles set handle = 'zoya_test' where id = auth.uid() returning handle) select handle::text from x$$), 'error 23505', 'and nobody can take it');
select t.is(t.zoya($$select public.handle_status('zoya_three')$$), 'too_soon', 'a second change has to wait');
select t.is(t.zoya($$with x as (update public.profiles set handle = 'zoya_three' where id = auth.uid() returning handle) select handle::text from x$$), 'error 54000', 'and is refused');
select t.is(t.zoya($$with x as (update public.profiles set display_name = 'Zoya K' where id = auth.uid() returning display_name) select display_name from x$$), 'Zoya K', 'her name can still change');
update private.old_handles set released_at = now() - interval '91 days';
select t.is(t.yash($$select public.handle_status('zoya_test')$$), 'free', 'after ninety days the old handle is free');

select t.is(t.zoya($$select public.request_friend('00000000-0000-4000-8000-0000000000a2')$$), 'pending', 'zoya asks yash');
select t.is(t.zoya($$select public.remove_friend('00000000-0000-4000-8000-0000000000a2')$$), 'true', 'takes it back');
select t.is(t.zoya($$select public.request_friend('00000000-0000-4000-8000-0000000000a2')$$), 'pending', 'and can ask again');
select t.is(t.yash($$select public.remove_friend('00000000-0000-4000-8000-0000000000a1')$$), 'true', 'yash says no');
select t.is(t.zoya($$select public.request_friend('00000000-0000-4000-8000-0000000000a2')$$), 'error 54000', 'and now she has to wait');
select t.is(t.yash($$select public.request_friend('00000000-0000-4000-8000-0000000000a1')$$), 'pending', 'he can still ask her');
select t.is(t.zoya($$select public.accept_friend('00000000-0000-4000-8000-0000000000a2')$$), '', 'and she accepts');
select t.ok((select pg_get_constraintdef(c.oid) ~ 'paw.*want' from pg_constraint c where c.conname = 'reactions_kind_check'),
  'a reaction is a paw or a want');

-- ===========================================================================
-- Part 10: plans, left notes, replies, favourites, suspending
-- ===========================================================================
-- Maya is friends with Omar and Pia, who aren't friends with each other. Raj knows nobody.
insert into t.ids (name, id) values
  ('maya', '00000000-0000-4000-8000-0000000000b1'), ('omar', '00000000-0000-4000-8000-0000000000b2'),
  ('pia', '00000000-0000-4000-8000-0000000000b3'), ('raj', '00000000-0000-4000-8000-0000000000b4'),
  ('plan', '00000000-0000-4000-8000-0000000000c1'), ('plan2', '00000000-0000-4000-8000-0000000000c2'), ('plan3', '00000000-0000-4000-8000-0000000000c3'),
  ('opt1', '00000000-0000-4000-8000-0000000000d1'), ('opt2', '00000000-0000-4000-8000-0000000000d2'), ('opt3', '00000000-0000-4000-8000-0000000000d3'),
  ('note', '00000000-0000-4000-8000-0000000000e1'), ('note2', '00000000-0000-4000-8000-0000000000e2'),
  ('r1', '00000000-0000-4000-8000-0000000000f1'), ('r2', '00000000-0000-4000-8000-0000000000f2'), ('r3', '00000000-0000-4000-8000-0000000000f3'),
  ('v_maya', '00000000-0000-4000-8000-00000000aa01'), ('v_omar', '00000000-0000-4000-8000-00000000aa02');
insert into auth.users (id) select id from t.ids where name in ('maya', 'omar', 'pia', 'raj');
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
select id, name || '_ten', initcap(name), now(), now() from t.ids where name in ('maya', 'omar', 'pia', 'raj');
insert into public.friendships (user_a, user_b, requested_by, status) values
  (t.id('maya'), t.id('omar'), t.id('maya'), 'accepted'), (t.id('maya'), t.id('pia'), t.id('pia'), 'accepted');
insert into t.ids select 'p_ten_apple', t.value('maya', $$select public.upsert_place('apple', 'ITENAPPLE', null, null, null)$$)::uuid;
insert into t.ids select 'p_ten_own', t.value('maya', $$select public.upsert_place('manual', null, 'Maya''s Mess', 12.95, 77.61)$$)::uuid;
insert into t.ids select 'p_raj', t.value('raj', $$select public.upsert_place('manual', null, 'Raj''s Corner', 12.91, 77.62)$$)::uuid;
insert into public.visits (id, user_id, place_id, visited_at, note, photo_path, thumb_path)
select t.id('v_' || w), t.id(w), t.id('p_seed'), now() - interval '1 day', 'Dosa', t.path(w, 'v_' || w, 'Ten000001.jpg'), t.path(w, 'v_' || w, 'Ten000001-t.jpg')
from unnest(array['maya', 'omar']) w;
select t.age('v_maya', interval '1 day');
select t.age('v_omar', interval '1 day');

create function t.together(who text, part text) returns jsonb language sql as $$
  select t.value(who, 'select public.together()')::jsonb -> part;
$$;
-- [{id, place_id, ...}] for these options, all at the starter place but the last.
create function t.options(variadic names text[]) returns jsonb language sql stable as $$
  select jsonb_agg(jsonb_build_object(
    'id', t.id(x), 'place_id', case x when 'opt3' then t.id('p_ten_apple') when 'opt2' then t.id('p_ten_own') else t.id('p_seed') end,
    'place_label', 'Where we met', 'lat', 12.9, 'lng', 77.6) order by n)
  from unnest(names) with ordinality o (x, n);
$$;

select t.is(
  (select string_agg(c.relname, ', ' order by c.relname)
   from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname in ('plans', 'plan_options', 'plan_people', 'plan_votes', 'left_notes', 'replies', 'favourites')
     and (has_table_privilege('authenticated', c.oid, 'select, insert, update, delete')
       or has_any_column_privilege('authenticated', c.oid, 'select, insert, update'))),
  null, 'a signed-in user holds no right on the seven new tables: the functions are the only door');
select t.is(t.err('anon', 'select public.together()'), '42501', 'nobody reads together() without a session');
select t.is(t.err('anon', $$select public.open_note(t.id('note'))$$), '42501', 'or opens a note');

-- Plans ---------------------------------------------------------------------
select t.is(t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '2 days', t.options('opt1', 'opt2', 'opt3'), array[t.id('omar'), t.id('pia'), t.id('raj')])$$),
  null, 'maya asks two friends and someone who is none');
select t.is((select count(*) from public.plan_people where plan_id = t.id('plan')), 3::bigint, 'only the friends are asked, and she is in it');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '2 days', t.options('opt1', 'opt2', 'opt3'), array[t.id('omar'), t.id('pia')])$$),
  null, 'the same plan again is fine');
select t.is((select count(*) || '/' || (select n from private.daily_counts where user_id = t.id('maya') and what = 'plans') from public.plans where owner_id = t.id('maya')),
  '1/1', 'and is one plan, counted once');
select t.is(jsonb_array_length(t.together('omar', 'plans')) || '/' || jsonb_array_length(t.together('raj', 'plans')), '1/0', 'who is asked sees it, and nobody else');
select t.is(
  (select string_agg(p -> 'profile' ->> 'handle', ',' order by p -> 'profile' ->> 'handle') from jsonb_array_elements(t.together('omar', 'plans') -> 0 -> 'people') p),
  'maya_ten,omar_ten,pia_ten', 'people in a plan see each other, friends or not');
select t.is(
  (select string_agg(coalesce(o ->> 'place_label', '-') || coalesce(o ->> 'lat', '-'), ' ' order by n)
   from jsonb_array_elements(t.together('omar', 'plans') -> 0 -> 'options') with ordinality x (o, n)),
  '-- -- Where we met12.9', 'a label and a spot are kept only at an Apple place');
select t.is(t.together('omar', 'plans') -> 0 -> 'options' -> 2 -> 'place' ->> 'provider_place_id', 'ITENAPPLE', 'and each place is told whole');

select t.is(
  concat_ws('/',
    t.err('maya', $$select public.save_plan(t.id('plan2'), now() - interval '1 hour', t.options('opt1'), array[t.id('omar')])$$),
    t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '91 days', t.options('opt1'), array[t.id('omar')])$$),
    t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', '[]', array[t.id('omar')])$$),
    t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', t.options('opt1', 'opt1'), array[t.id('omar')])$$),
    t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', t.options('opt1'), array[t.id('omar')])$$),
    t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'place_id', t.id('p_seed'))), array[t.id('maya')])$$)),
  '22023/22023/22023/22023/22023/22023', 'a past time, one too far off, no place, one twice, another plan''s and nobody to ask are refused');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'place_id', t.id('p_seed'))), array(select gen_random_uuid() from generate_series(1, 12)))$$),
  '22023', 'twelve people are too many');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'place_id', t.id('p_seed'))), array[t.id('raj')])$$),
  'P0002', 'a plan with no friend in it is none');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'place_id', t.id('p_raj'))), array[t.id('omar')])$$),
  'P0002', 'a stranger''s own place can''t be named');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', jsonb_build_array(jsonb_build_object('id', gen_random_uuid(), 'place_id', t.id('p_ten_apple'), 'place_label', 'M0r0n house')), array[t.id('omar')])$$),
  '23514', 'and a label goes through the word list');
select t.is(t.err('omar', $$select public.save_plan(t.id('plan'), now() + interval '3 days', t.options('opt1'), array[t.id('maya')])$$), '42501', 'nobody changes someone else''s plan');

select t.is(t.err('omar', $$select public.answer_plan(t.id('plan'), 'in', array[t.id('opt1'), t.id('opt3'), gen_random_uuid()])$$), null, 'omar is in, for two of the places');
select t.is(t.err('raj', $$select public.answer_plan(t.id('plan'), 'in', '{}')$$), 'P0002', 'who wasn''t asked can''t answer');
select t.is(t.err('maya', $$select public.answer_plan(t.id('plan'), 'out', '{}')$$), '22023', 'the maker is in, or calls it off');
select t.is(t.err('maya', $$select public.answer_plan(t.id('plan'), 'in', array[t.id('opt1')])$$), null, 'and may vote');
select t.is(
  (select jsonb_array_length(p -> 'votes') || (p ->> 'answer') from jsonb_array_elements(t.together('pia', 'plans') -> 0 -> 'people') p where p -> 'profile' ->> 'handle' = 'omar_ten'),
  '2in', 'pia sees his answer and his votes');
select t.is(t.err('omar', $$select public.answer_plan(t.id('plan'), 'maybe', '{}')$$), '22023', 'there is no maybe');
select t.is(t.err('omar', $$select public.answer_plan(t.id('plan'), 'out', array[t.id('opt1')])$$), null, 'omar is out');
select t.is((select count(*) from public.plan_votes where user_id = t.id('omar')), 0::bigint, 'which takes his votes away');
select t.is(t.err('omar', $$select public.answer_plan(t.id('plan'), 'in', array[t.id('opt1'), t.id('opt2')])$$), null, 'and he can change his mind');

select t.is(t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '2 days', t.options('opt1', 'opt3'), array[t.id('omar'), t.id('pia')])$$), null, 'maya drops a place');
select t.is((select string_agg(answer, ',') || count(*) from public.plan_people p join public.plan_votes v using (plan_id, user_id) where user_id = t.id('omar')), 'in1',
  'his answer stays, and his vote for the place that is left');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '3 days', t.options('opt1', 'opt3'), array[t.id('omar'), t.id('pia')])$$), null, 'and moves it a day');
select t.is((select string_agg(coalesce(answer, 'null'), ',' order by user_id) from public.plan_people where plan_id = t.id('plan')), 'in,null,null', 'which asks everyone else again');

select t.is(t.err('pia', $$select public.leave_plan(t.id('plan'))$$), null, 'pia leaves');
select t.is(jsonb_array_length(t.together('pia', 'plans')) || '/' || jsonb_array_length(t.together('maya', 'plans') -> 0 -> 'people'), '0/2', 'it is gone for her, and she from it');
select t.is(t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '3 days', t.options('opt1', 'opt3'), array[t.id('omar'), t.id('pia')])$$), null, 'an old copy of the plan');
select t.is(jsonb_array_length(t.together('pia', 'plans')), 0, 'doesn''t put her back');
select t.is(t.err('maya', $$select public.leave_plan(t.id('plan'))$$), '22023', 'the maker can''t leave');
select t.is(t.err('omar', $$select public.settle_plan(t.id('plan'), t.id('opt1'))$$), 'P0002', 'only the maker settles');
select t.is(t.err('maya', $$select public.settle_plan(t.id('plan'), t.id('opt2'))$$), '22023', 'and only on a place of the plan');
select t.is(t.err('maya', $$select public.settle_plan(t.id('plan'), t.id('opt3'))$$) , null, 'maya settles it');
select t.is(concat_ws('/', coalesce(t.err('maya', $$select public.settle_plan(t.id('plan'), t.id('opt3'))$$), 'fine'), t.err('maya', $$select public.settle_plan(t.id('plan'), t.id('opt1'))$$)),
  'fine/22023', 'once: again is fine, another place is not');
select t.is(concat_ws('/', coalesce(t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '3 days', t.options('opt1', 'opt3'), array[t.id('omar')])$$), 'fine'),
  t.err('maya', $$select public.save_plan(t.id('plan'), now() + interval '4 days', t.options('opt1', 'opt3'), array[t.id('omar')])$$)),
  'fine/22023', 'a settled plan sent again is fine, changed it is not');
select t.is(t.together('omar', 'plans') -> 0 ->> 'settled_option_id', t.id('opt3')::text, 'omar sees where');
select t.is(t.err('omar', $$select public.cancel_plan(t.id('plan'))$$), null, 'omar calling it off');
select t.is(t.together('omar', 'plans') -> 0 ->> 'status', 'settled', 'does nothing');
select t.is(t.err('maya', $$select public.cancel_plan(t.id('plan'))$$), null, 'maya calls it off');
select t.is((t.together('omar', 'plans') -> 0 ->> 'status') || jsonb_array_length(t.together('omar', 'plans') -> 0 -> 'options'), 'cancelled0', 'he hears of that, and no longer where');
select t.is(t.err('omar', $$select public.answer_plan(t.id('plan'), 'in', '{}')$$), '22023', 'and can''t answer it any more');
update public.plans set starts_at = now() - interval '23 hours' where id = t.id('plan');
select t.is(jsonb_array_length(t.together('omar', 'plans')), 1, 'a plan is there for a day after its time');
update public.plans set starts_at = now() - interval '25 hours' where id = t.id('plan');
select t.is(jsonb_array_length(t.together('omar', 'plans')), 0, 'and then it isn''t');
update private.limits set value = 1 where name = 'plans_per_day';
select t.is(t.err('maya', $$select public.save_plan(t.id('plan2'), now() + interval '1 day', t.options('opt1'), array[t.id('omar')])$$), '54000', 'a day has its limit of plans');
update private.limits set value = 20 where name = 'plans_per_day';

-- Left notes -----------------------------------------------------------------
select t.is(t.err('maya', $$select public.leave_note(t.id('note'), t.id('omar'), t.id('p_ten_apple'), '  Try the podi  ', 'My corner', 12.9, 77.6)$$), null, 'maya leaves omar a note');
select t.is(t.err('maya', $$select public.leave_note(t.id('note'), t.id('omar'), t.id('p_ten_apple'), 'Other words')$$), null, 'sent again');
select t.is((select text from public.left_notes where id = t.id('note')), 'Try the podi', 'it is the same note');
select t.is(
  concat_ws('/', t.err('maya', $$select public.leave_note(t.id('note2'), t.id('raj'), t.id('p_seed'), 'Hello')$$), t.err('maya', $$select public.leave_note(t.id('note2'), t.id('maya'), t.id('p_seed'), 'Hello')$$),
    t.err('maya', $$select public.leave_note(t.id('note2'), t.id('omar'), t.id('p_seed'), '   ')$$), t.err('maya', $$select public.leave_note(t.id('note2'), t.id('omar'), t.id('p_seed'), repeat('a', 141))$$),
    t.err('maya', $$select public.leave_note(t.id('note2'), t.id('omar'), t.id('p_seed'), 'You id-iot')$$), t.err('maya', $$select public.leave_note(t.id('note2'), t.id('omar'), t.id('p_raj'), 'Hello')$$)),
  'P0002/P0002/22023/22023/23514/P0002', 'not to a stranger or oneself, not empty, too long or rude, and not at a stranger''s own place');
select t.is(t.together('omar', 'notes') -> 0 ->> 'text', null, 'sealed, omar gets no words');
select t.is((t.together('omar', 'notes') -> 0 -> 'author' ->> 'handle') || ' ' || (t.together('omar', 'notes') -> 0 -> 'place' ->> 'provider_place_id'), 'maya_ten ITENAPPLE', 'only who and where');
select t.is(t.together('maya', 'notes') -> 0 ->> 'text', 'Try the podi', 'maya has her own words');
select t.is(jsonb_array_length(t.together('pia', 'notes')), 0, 'and pia has nothing');
select t.is(t.err('omar', $$select public.thank_note(t.id('note'))$$), '22023', 'no thanks for a sealed note');
select t.is(concat_ws('/', t.err('pia', $$select public.open_note(t.id('note'))$$), t.err('maya', $$select public.open_note(t.id('note'))$$)), 'P0002/P0002', 'only the reader opens it');
select t.is(t.value('omar', $$select public.open_note(t.id('note'))$$), 'Try the podi', 'omar opens it and gets the words');
select t.is(t.value('omar', $$select public.open_note(t.id('note'))$$), 'Try the podi', 'as often as his phone asks');
select t.is((t.together('omar', 'notes') -> 0 ->> 'text') || (t.together('omar', 'notes') -> 0 ->> 'opened_at' is not null), 'Try the poditrue', 'his other phone has them too');
select t.is(jsonb_strip_nulls(t.together('maya', 'notes') -> 0) ? 'opened_at', false, 'maya is not told that it was opened');
select t.is(t.err('omar', $$select public.thank_note(t.id('note'))$$), null, 'omar says thanks');
select t.ok(t.together('maya', 'notes') -> 0 ->> 'thanked_at' is not null and t.together('maya', 'notes') -> 0 ->> 'opened_at' is null, 'and only that reaches her');
select t.is(t.err('pia', $$select public.remove_note(t.id('note'))$$), null, 'pia can''t remove it');
select t.is((select count(*) from public.left_notes where id = t.id('note')), 1::bigint, 'it is still there');
select t.is(t.err('omar', $$select public.remove_note(t.id('note'))$$), null, 'the reader can');
select t.is(jsonb_array_length(t.together('maya', 'notes')), 0, 'and then it is gone for both');
update private.limits set value = 1 where name = 'notes_per_day';
select t.is(t.err('maya', $$select public.leave_note(t.id('note2'), t.id('omar'), t.id('p_seed'), 'One more')$$), '54000', 'a day has its limit of notes');
update private.limits set value = 20 where name = 'notes_per_day';

-- Replies --------------------------------------------------------------------
select t.is(t.err('omar', $$select public.send_reply(t.id('r1'), t.id('v_maya'), t.id('omar'), ' Without me? ')$$), null, 'omar writes about maya''s visit');
select t.is(t.err('omar', $$select public.send_reply(t.id('r1'), t.id('v_maya'), t.id('omar'), 'Without me?')$$), null, 'twice is once');
select t.is(t.err('maya', $$select public.send_reply(t.id('r2'), t.id('v_maya'), t.id('omar'), 'Saturday')$$), null, 'and she writes back');
select t.is((select string_agg(r ->> 'text', '|') from jsonb_array_elements(t.together('omar', 'replies')) r), 'Without me?|Saturday', 'he reads both');
select t.is((select count(*) from jsonb_array_elements(t.together('maya', 'replies'))), 2::bigint, 'so does she');
select t.is(jsonb_array_length(t.together('pia', 'replies')), 0, 'and pia, who sees the same visit, reads neither');
select t.is(
  concat_ws('/', t.err('pia', $$select public.send_reply(t.id('r3'), t.id('v_maya'), t.id('omar'), 'Me too')$$), t.err('pia', $$select public.send_reply(t.id('r3'), t.id('v_omar'), t.id('pia'), 'Hello')$$),
    t.err('maya', $$select public.send_reply(t.id('r3'), t.id('v_maya'), t.id('maya'), 'Me')$$), t.err('maya', $$select public.send_reply(t.id('r3'), t.id('v_maya'), t.id('raj'), 'Hello')$$),
    t.err('omar', $$select public.send_reply(t.id('r3'), t.id('v_maya'), t.id('omar'), '')$$), t.err('omar', $$select public.send_reply(t.id('r3'), t.id('v_maya'), t.id('omar'), repeat('a', 201))$$),
    t.err('omar', $$select public.send_reply(t.id('r3'), t.id('v_maya'), t.id('omar'), 'M O R O N')$$)),
  'P0002/P0002/P0002/P0002/22023/22023/23514', 'nobody joins in, writes to a stranger or oneself, and the text has its rules');
select t.is(t.err('omar', $$select public.remove_reply(t.id('r2'))$$), null, 'omar can''t remove her line');
select t.is(t.err('omar', $$select public.remove_reply(t.id('r1'))$$), null, 'only his own');
select t.is((select string_agg(r ->> 'text', '|') from jsonb_array_elements(t.together('omar', 'replies')) r), 'Saturday', 'and that is what is left');
update private.limits set value = 1 where name = 'replies_per_day';
select t.is(t.err('maya', $$select public.send_reply(t.id('r3'), t.id('v_omar'), t.id('maya'), 'One more')$$), '54000', 'a day has its limit of replies');
update private.limits set value = 200 where name = 'replies_per_day';

-- Reports --------------------------------------------------------------------
select t.is(concat_ws('/', t.err('pia', $$select public.report('reply', t.id('r2'), 'Rude')$$), t.err('maya', $$select public.report('reply', t.id('r2'), 'Rude')$$)), 'P0002/22023', 'only who can read a line reports it, and not one''s own');
select t.is(t.err('omar', $$select public.report('reply', t.id('r2'), 'Rude')$$), null, 'omar reports hers');
select t.is(jsonb_array_length(t.together('omar', 'replies')) || '/' || jsonb_array_length(t.together('maya', 'replies')), '0/1', 'one report hides it from him at once, and tells her nothing');
select t.is(t.err('maya', $$select public.leave_note(t.id('note2'), t.id('omar'), t.id('p_seed'), 'Read this')$$), null, 'another note');
select t.is(concat_ws('/', t.err('pia', $$select public.report('note', t.id('note2'), 'Rude')$$), t.err('maya', $$select public.report('note', t.id('note2'), 'Rude')$$), coalesce(t.err('omar', $$select public.report('note', t.id('note2'), 'Rude')$$), 'taken')),
  'P0002/22023/taken', 'the same for a note');
select t.is(jsonb_array_length(t.together('omar', 'notes')) || '/' || jsonb_array_length(t.together('maya', 'notes')), '0/1', 'which leaves his screens too');
select t.is((select string_agg(target_type, ',' order by target_type) from public.reports where target_user = t.id('maya')), 'note,reply', 'the moderator finds whose they are');

-- A deleted visit takes its replies along.
select t.is(t.err('omar', $$select public.send_reply(t.id('r3'), t.id('v_omar'), t.id('maya'), 'Come next time')$$), null, 'omar writes to maya about his own visit');
select t.is(t.err('omar', $$update public.visits set deleted_at = now() where id = t.id('v_omar')$$), null, 'and deletes the visit');
select t.is((select count(*) from public.replies where id = t.id('r3')), 0::bigint, 'the line went with it');

-- Favourites -----------------------------------------------------------------
select t.is(t.err('maya', $$select public.set_favourites(t.options('opt3', 'opt1', 'opt3', 'opt2'))$$), null, 'maya has favourites');
select t.is((select string_agg((f ->> 'position') || coalesce(f ->> 'place_label', '-'), ',') from jsonb_array_elements(t.together('omar', 'favourites')) f), '0Where we met,1-,2-', 'in her order, each once, for friends to see');
select t.is(jsonb_array_length(t.together('raj', 'favourites')) || '/' || jsonb_array_length(t.together('maya', 'favourites')), '0/3', 'not for others, and for herself');
select t.is(concat_ws('/', t.err('maya', $$select public.set_favourites(t.options('opt1', 'opt1', 'opt1', 'opt1', 'opt1'))$$), t.err('maya', $$select public.set_favourites('{}')$$),
  t.err('maya', $$select public.set_favourites(jsonb_build_array(jsonb_build_object('place_id', t.id('p_raj'))))$$)), '22023/22023/P0002', 'four at most, a list, and no stranger''s own place');
select t.is(jsonb_array_length(t.together('maya', 'favourites')), 3, 'a refusal leaves them as they were');

-- What ends with a friendship, and with a block -------------------------------
create function t.meet() returns void language plpgsql as $$
begin
  delete from public.plans; delete from public.left_notes; delete from public.replies; delete from public.reports where target_type in ('note', 'reply');
  insert into public.friendships (user_a, user_b, requested_by, status) values
    (t.id('maya'), t.id('omar'), t.id('maya'), 'accepted'), (t.id('maya'), t.id('pia'), t.id('pia'), 'accepted'), (t.id('omar'), t.id('pia'), t.id('pia'), 'accepted')
  on conflict do nothing;
  insert into public.plans (id, owner_id, starts_at) values (t.id('plan'), t.id('maya'), now() + interval '1 day'), (t.id('plan2'), t.id('omar'), now() + interval '1 day'), (t.id('plan3'), t.id('pia'), now() + interval '1 day');
  insert into public.plan_options (id, plan_id, position, place_id) values (t.id('opt1'), t.id('plan'), 0, t.id('p_seed')), (t.id('opt2'), t.id('plan2'), 0, t.id('p_seed')), (t.id('opt3'), t.id('plan3'), 0, t.id('p_seed'));
  insert into public.plan_people (plan_id, user_id, answer) select p, u, 'in' from unnest(array[t.id('plan'), t.id('plan2'), t.id('plan3')]) p, unnest(array[t.id('maya'), t.id('omar'), t.id('pia')]) u;
  insert into public.plan_votes (option_id, plan_id, user_id) select o.id, o.plan_id, u from public.plan_options o, unnest(array[t.id('maya'), t.id('omar'), t.id('pia')]) u;
  insert into public.left_notes (id, author_id, reader_id, place_id, text) values
    (t.id('note'), t.id('maya'), t.id('omar'), t.id('p_seed'), 'One'), (t.id('note2'), t.id('omar'), t.id('maya'), t.id('p_seed'), 'Two'), (gen_random_uuid(), t.id('pia'), t.id('maya'), t.id('p_seed'), 'Three');
  insert into public.replies (id, visit_id, guest_id, sender_id, text) values
    (t.id('r1'), t.id('v_maya'), t.id('omar'), t.id('omar'), 'One'), (t.id('r2'), t.id('v_maya'), t.id('omar'), t.id('maya'), 'Two'), (t.id('r3'), t.id('v_maya'), t.id('pia'), t.id('pia'), 'Three');
end $$;
create function t.left_over() returns text language sql as $$
  select (select string_agg(n.text, ',' order by n.text) from public.left_notes n) || ' ' || (select string_agg(r.text, ',' order by r.text) from public.replies r)
    || ' ' || (select string_agg(i.name || ':' || x.c || '+' || x.v, ' ' order by i.name)
      from (select p.plan_id, count(*) c, (select count(*) from public.plan_votes v where v.plan_id = p.plan_id) v from public.plan_people p group by p.plan_id) x join t.ids i on i.id = x.plan_id);
$$;
select t.meet();
select t.is(t.value('maya', $$select public.remove_friend(t.id('omar'))$$), 'true', 'maya and omar are friends no longer');
select t.is(t.left_over(), 'Three Three plan:2+2 plan2:2+2 plan3:3+3',
  'their notes and replies are gone both ways, and each from the other''s plan; what is with pia stays');
select t.is((select count(*) from jsonb_array_elements(t.together('maya', 'plans')) p, jsonb_array_elements(p -> 'people') x where p ->> 'id' = t.id('plan3')::text), 3::bigint,
  'in pia''s plan they still see each other');
select t.is(jsonb_array_length(t.together('omar', 'favourites')), 0, 'and her favourites are no longer his to see');

select t.meet();
select t.is(t.err('omar', $$select public.block_user(t.id('maya'))$$), null, 'omar blocks maya');
select t.is(t.left_over(), 'Three Three plan:2+2 plan2:2+2 plan3:3+3', 'a block removes as much');
select t.is(
  (select string_agg(x -> 'profile' ->> 'handle', ',' order by x -> 'profile' ->> 'handle') from jsonb_array_elements(t.together('maya', 'plans')) p, jsonb_array_elements(p -> 'people') x where p ->> 'id' = t.id('plan3')::text)
  || '/' || (select string_agg(x -> 'profile' ->> 'handle', ',' order by x -> 'profile' ->> 'handle') from jsonb_array_elements(t.together('omar', 'plans')) p, jsonb_array_elements(p -> 'people') x where p ->> 'id' = t.id('plan3')::text),
  'maya_ten,pia_ten/omar_ten,pia_ten', 'and in pia''s plan neither is shown to the other');
select t.is(t.err('maya', $$select public.leave_note(gen_random_uuid(), t.id('omar'), t.id('p_seed'), 'Still here')$$), 'P0002', 'nothing new gets across');
delete from public.blocks where blocker = t.id('omar');

-- Suspending -------------------------------------------------------------------
select t.meet();
select t.is(concat_ws('/', t.err('maya', $$select private.suspend(t.id('omar'), 'No')$$), t.err('service', $$select private.suspend(t.id('omar'), 'No')$$)), '42501/42501', 'only the owner suspends someone');
insert into public.reactions (visit_id, user_id) values (t.id('v_maya'), t.id('omar'));
select private.suspend(t.id('omar'), 'Made up');
select t.is(
  (select count(*) from jsonb_array_elements(t.value('maya', 'select public.changes_since()')::jsonb -> 'friendships') f where f ->> 'user_id' = t.id('omar')::text)
  + (select count(*) from jsonb_array_elements(t.value('maya', 'select public.changes_since()')::jsonb -> 'profiles') f where f ->> 'id' = t.id('omar')::text)
  + t.rows('maya', $$select 1 from public.reactions where user_id = t.id('omar')$$)
  + t.rows('maya', $$select 1 from public.find_profiles('omar_ten')$$)
  + (select count(*) from jsonb_array_elements(t.together('maya', 'plans')) p where p ->> 'owner_id' = t.id('omar')::text)
  + (select count(*) from jsonb_array_elements(t.together('maya', 'plans')) p, jsonb_array_elements(p -> 'people') x where x -> 'profile' ->> 'handle' = 'omar_ten'),
  0::bigint, 'nobody sees a suspended person: not as a friend, by a paw, in a search or in a plan');
select t.is((select string_agg(n ->> 'text', ',') from jsonb_array_elements(t.together('maya', 'notes')) n where n -> 'reader' ->> 'handle' = 'omar_ten' or n -> 'author' ->> 'handle' = 'omar_ten'), null, 'nor any note of theirs');
select t.is(
  concat_ws('/', t.err('omar', $$update public.profiles set display_name = 'Omar Two' where id = t.id('omar')$$), t.err('omar', $$select public.upsert_place('manual', null, 'New', 12.9, 77.6)$$),
    t.err('omar', $$insert into public.visits (id, user_id, place_id, visited_at) values (gen_random_uuid(), t.id('omar'), t.id('p_seed'), now() - interval '1 day')$$),
    t.err('omar', $$select public.request_friend(t.id('raj'))$$), t.err('omar', $$select public.block_user(t.id('raj'))$$), t.err('omar', $$select public.report('profile', t.id('omar'), 'x')$$),
    t.err('omar', $$select public.set_favourites('[]')$$), t.err('omar', $$select public.cancel_plan(t.id('plan2'))$$), t.err('omar', $$select public.remove_note(t.id('note'))$$),
    t.err('omar', $$insert into storage.objects (bucket_id, name) values ('moments', t.id('omar')::text || '/avatar-Ten00009.jpg')$$)),
  '42501/42501/42501/P0002/42501/22023/42501/42501/42501/42501', 'and they can write nothing, not even a picture');
select t.is(t.rows('omar', $$select 1 from public.profiles$$) || '/' || t.rows('omar', $$select 1 from public.visits where user_id <> t.id('omar')$$) || '/' || t.rows('omar', $$select 1 from public.friendships$$), '1/0/0', 'they read their own and nobody else''s');
select t.is(t.err('omar', $$delete from public.push_tokens where user_id = t.id('omar')$$), null, 'and can sign out');
select private.unsuspend(t.id('omar'));
select t.is((select count(*) from jsonb_array_elements(t.together('maya', 'plans')) p where p ->> 'owner_id' = t.id('omar')::text), 1::bigint, 'taken back, everything is there again');
select t.ok((select accepted_at > now() from public.friendships where user_a = t.id('maya') and user_b = t.id('omar')), 'and the friendship is new to both phones, which dropped each other''s visits');
select t.is(t.err('omar', $$select public.set_favourites('[]')$$), null, 'and they can write');

-- Housekeeping and leaving -------------------------------------------------------
update public.places set created_at = now() - interval '2 days' where id in (t.id('p_ten_apple'), t.id('p_ten_own'));
update public.plans set starts_at = now() - interval '25 hours' where id = t.id('plan');
select t.is(t.err('omar', $$select public.report('note', t.id('note'), 'Gone soon')$$), null, 'a report about a note');
delete from public.left_notes where id = t.id('note');
select t.is(t.err('service', $$select public.purge_expired()$$), null, 'the daily clean-up runs');
select t.is((select count(*) from public.plans) || '/' || (select count(*) from public.reports where target_type = 'note') || '/' || (select count(*) from public.places where id in (t.id('p_ten_apple'), t.id('p_ten_own'))),
  '2/0/2', 'it takes plans a day past and reports about nothing, and keeps the places favourites are at');
select private.suspend(t.id('maya'), 'And then she leaves');
delete from auth.users where id = t.id('maya');
select t.is(
  (select count(*) from public.plans where owner_id = t.id('maya')) + (select count(*) from public.plan_people where user_id = t.id('maya')) + (select count(*) from public.plan_votes where user_id = t.id('maya'))
  + (select count(*) from public.left_notes where t.id('maya') in (author_id, reader_id)) + (select count(*) from public.replies) + (select count(*) from public.favourites where user_id = t.id('maya'))
  + (select count(*) from private.suspended),
  0::bigint, 'a deleted account takes its plans, answers, votes, notes, replies and favourites with it, suspended or not');
select t.is((select count(*) from public.plan_people where plan_id = t.id('plan2')), 2::bigint, 'and the plans of others go on without them');

select t.finish();
rollback;
