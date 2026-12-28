-- What the first test on real phones asked for: a phone that is behind never
-- shares a visit with more people, old visits don't wait, plans can be moved
-- and talked about, a reported picture stays, and everybody can have a copy.
--
-- Plain SQL that prints TAP, as rules_test.sql. Everything is rolled back.

\set ON_ERROR_STOP 1
begin;

\ir kit.psql

insert into t.ids (name, id) values
  ('ana',    '11111111-1111-4111-8111-1111111111a7'), ('bala', '22222222-2222-4222-8222-2222222222a7'),
  ('chitra', '33333333-3333-4333-8333-3333333333a7'), ('dev',  '44444444-4444-4444-8444-4444444444a7'),
  ('esha',   '55555555-5555-4555-8555-5555555555a7'),
  ('v_ana',  'aaaaaaaa-0000-4000-8000-0000000000a1'), ('v_old', 'aaaaaaaa-0000-4000-8000-0000000000a2'),
  ('v_day',  'aaaaaaaa-0000-4000-8000-0000000000a3'), ('v_sly', 'aaaaaaaa-0000-4000-8000-0000000000a4'),
  ('v_bala', 'aaaaaaaa-0000-4000-8000-0000000000a5'), ('v_gone', 'aaaaaaaa-0000-4000-8000-0000000000a6'),
  ('plan',   'cccccccc-0000-4000-8000-0000000000a1'), ('opt1',  'cccccccc-0000-4000-8000-0000000000a2'),
  ('opt2',   'cccccccc-0000-4000-8000-0000000000a3'), ('opt3',  'cccccccc-0000-4000-8000-0000000000a4'),
  ('l1',     'dddddddd-0000-4000-8000-0000000000a1'), ('l2',    'dddddddd-0000-4000-8000-0000000000a2'),
  ('l3',     'dddddddd-0000-4000-8000-0000000000a3'), ('l4',    'dddddddd-0000-4000-8000-0000000000a4'),
  ('n1',     'eeeeeeee-0000-4000-8000-0000000000a1');
insert into auth.users (id, email) select id, name || '@example.test' from t.ids where name in ('ana', 'bala', 'chitra', 'dev', 'esha');
insert into auth.identities (user_id, provider, provider_id) select id, 'apple', '000001.' || name || '.0001' from t.ids where name in ('ana', 'bala');
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
select id, name || '_first', initcap(name), now() - interval '9 days', now() - interval '9 days' from t.ids where name in ('ana', 'bala', 'chitra', 'dev', 'esha');
-- ana's friends. bala and chitra don't know each other.
insert into public.friendships (user_a, user_b, requested_by, status)
select least(t.id('ana'), t.id(w)), greatest(t.id('ana'), t.id(w)), t.id('ana'), 'accepted' from unnest(array['bala', 'chitra', 'dev']) w;
insert into t.ids select 'p1', t.value('ana', $$select public.upsert_place('manual', null, 'Corner Kaapi', 12.95, 77.61)$$)::uuid;
insert into t.ids select 'p2', t.value('ana', $$select public.upsert_place('manual', null, 'Bun Counter', 12.99, 77.66)$$)::uuid;
insert into public.push_tokens (user_id, device_id, apns_token, environment)
select id, 'PHONE-' || upper(name), repeat(left(md5(name), 2), 32), 'production' from t.ids where name in ('ana', 'bala', 'chitra', 'dev');
insert into public.notice_choices (user_id, quiet_from, quiet_to) select id, 0, 0 from t.ids where name in ('ana', 'bala', 'chitra', 'dev');

-- The revision save_visit() answers with, or the word it refuses with.
create function t.save(visit text, audience text, ago interval, photo text, revision integer default null, again boolean default false) returns text language plpgsql as $$
begin
  return t.value('ana', format('select public.save_visit(%L::jsonb, %L, %L, %L)', jsonb_build_object(
    'id', t.id(visit), 'place_id', t.id('p1'), 'visited_at', now() - ago, 'note', 'Bun butter jam', 'photo_path', t.path('ana', visit, photo || '.jpg')), audience, revision, again));
exception when others then
  return sqlerrm || ' ' || sqlstate;
end $$;
create function t.state(visit text) returns text language sql as $$
  select v.audience || '/' || (v.deleted_at is not null) || '/' || v.revision from public.visits v where v.id = t.id(visit);
$$;
create function t.sees(who text, visit text) returns text language sql as $$
  select t.rows(who, format('select id, note from public.visits where id = %L', t.id(visit)))
    || '/' || t.rows(who, format('select 1 from storage.objects where name like %L', '%/' || t.id(visit)::text || '-%'));
$$;
create function t.plan(days integer, options text[], people text[], again text[] default '{}') returns text language sql as $$
  select t.err('ana', format('select public.save_plan(%L, now() + interval ''%s days'', %L, %L, %L)', t.id('plan'), days,
    (select jsonb_agg(jsonb_build_object('id', t.id(split_part(o, '@', 1)), 'place_id', t.id(split_part(o, '@', 2))) order by n) from unnest(options) with ordinality u (o, n)),
    array(select t.id(x) from unnest(people) x), array(select t.id(x) from unnest(again) x)));
$$;
create function t.answer(who text, answer text) returns text language sql as $$
  select t.err(who, format('select public.answer_plan(t.id(''plan''), %L, array[t.id(''opt1'')])', answer));
$$;
create function t.shown(who text) returns jsonb language sql as $$ select t.value(who, 'select public.together()')::jsonb -> 'plans' -> 0; $$;
-- "open: bala in, chitra -", without the maker.
create function t.guests() returns text language sql as $$
  select (select status from public.plans where id = t.id('plan')) || ': ' || string_agg(i.name || ' ' || case when x.left_at is not null then 'left' else coalesce(x.answer, '-') end, ', ' order by i.name)
  from public.plan_people x join t.ids i on i.id = x.user_id where x.plan_id = t.id('plan') and i.name <> 'ana';
$$;
create function t.lines(who text) returns text language sql as $$
  select coalesce(string_agg(l ->> 'text', '|' order by n), '') from jsonb_array_elements(t.shown(who) -> 'lines') with ordinality x (l, n);
$$;
create function t.told() returns text language plpgsql as $$
declare
  claimed jsonb := t.value('service', 'select public.claim_pushes()')::jsonb;
begin
  perform t.err('service', format('select public.finish_pushes(%L::bigint[], null)', (select array_agg(i::text::bigint) from jsonb_array_elements(claimed) e, jsonb_array_elements(e -> 'ids') i)));
  return coalesce((
    select string_agg((e ->> 'kind') || '>' || i.name, ' ' order by e ->> 'kind', i.name)
    from jsonb_array_elements(claimed) e join public.push_tokens p on p.apns_token = e -> 'tokens' -> 0 ->> 'token' join t.ids i on i.id = p.user_id
  ), '');
end $$;
-- Everybody's clock but the server's: the visit was deleted this long ago, and the clean-up runs.
create function t.purge(visit text, how_long interval) returns text language plpgsql as $$
begin
  alter table public.visits disable trigger visits_before_write;
  alter table public.visits disable trigger visits_revision;
  update public.visits set visited_at = now() - how_long, deleted_at = now() - how_long, updated_at = now() - how_long where id = t.id(visit) and deleted_at is not null;
  alter table public.visits enable trigger visits_before_write;
  alter table public.visits enable trigger visits_revision;
  return t.value('service', $q$select public.purge_expired() ->> 'visits'$q$);
end $$;
create function t.reads(who text, visit text) returns text language sql as $$
  select (select count(*) from jsonb_array_elements(a -> 'visits') e where e ->> 'id' = t.id(visit)::text) || '/'
    || coalesce((select string_agg(e::text, ' ') from jsonb_array_elements(a -> 'tombstones') e where e ->> 'id' = t.id(visit)::text), '')
  from (select t.value(who, 'select public.changes_since()')::jsonb) x (a);
$$;
create function t.used(who text, what text) returns integer language sql as $$
  select coalesce((select c.n from private.daily_counts c where c.user_id = t.id(who) and c.what = used.what), 0);
$$;
create function t.clean() returns text language sql as $$ select '# cleaned ' || t.value('service', 'select public.purge_expired()'); $$;
grant execute on all functions in schema t to public;

-- ---------------------------------------------------------------------------
-- A. A stale phone never widens who sees a visit
-- ---------------------------------------------------------------------------
select t.is(t.save('v_ana', 'friends', '5 hours', 'First001'), '1', 'a new visit has revision one');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Other001', 1), '1', 'another picture is not another revision');
select t.is(t.save('v_ana', 'close', '5 hours', 'Other001', 1), '2', 'for close friends only is');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Stale001', 1), 'visit_changed P0001', 'a phone that hasn''t read that can''t give it back to all friends');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Stale001'), 'visit_changed P0001', 'nor one that doesn''t say what it knows');
select t.is(t.state('v_ana') || (select photo_path like '%Other001.jpg' from public.visits where id = t.id('v_ana')), 'close/false/2true', 'and nothing of what it sent is kept');
select t.is(t.save('v_ana', 'close', '5 hours', 'Edited01', 1), '2', 'what doesn''t widen it is taken from any phone');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Edited01', 2), '3', 'who knows the newest revision may');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Edited01', 2), '3', 'sent again after its answer was lost, it is the same');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_ana')$$) || t.state('v_ana'), '1friends/true/4', 'deleting is a revision too');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_ana')$$) || t.state('v_ana'), '1friends/true/4', 'once');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Edited01', 3) || '/' || t.save('v_ana', 'close', '5 hours', 'Edited01', 3), 'visit_changed P0001/visit_changed P0001', 'a phone that missed it brings it back to nobody');
select t.is(t.state('v_ana'), 'friends/true/4', 'it stays deleted');
select t.settle();
select t.keep('gone', t.value('ana', 'select public.changes_since()'));
select t.is(t.kept('gone') -> 'tombstones' -> 0, jsonb_build_object('id', t.id('v_ana'), 'revision', 4), 'her other phone reads the revision with the tombstone');
select t.is(t.save('v_ana', 'friends', '5 hours', 'Again001', 3, true), '5', 'when she herself shares it again it is back');
select t.is(t.save('v_ana', 'close', '5 hours', 'Again001', 5) || t.save('v_ana', 'friends', '5 hours', 'Again001', null, true), '67', 'and so she can open one for close friends');
select t.age('v_ana', interval '3 hours');
select t.settle();
select t.is((t.value('ana', 'select public.changes_since()')::jsonb -> 'visits' -> 0 ->> 'revision') || '/' || (t.value('bala', 'select public.changes_since()')::jsonb -> 'visits' -> 0 ? 'revision'), '7/false', 'the revision comes with her own visit, and not to a friend');
select t.is(t.rows('bala', 'select revision from public.visits'), -1::bigint, 'who can''t ask for it either');
select t.is(concat_ws('/', t.err('bala', format('select public.save_visit(%L::jsonb, ''friends'', 7, true)', jsonb_build_object('id', t.id('v_ana'), 'place_id', t.id('p1'), 'visited_at', now()))),
  t.err('ana', $$update public.visits set revision = 99 where id = t.id('v_ana')$$)), '42501/42501', 'nobody writes over somebody else''s, and no phone writes a revision');
select t.is((select count(*) from pg_proc where proname in ('save_visit', 'save_plan')), 2::bigint, 'there is one of each function, so that a call is never ambiguous');

-- However long ago it was deleted.
select t.is(t.save('v_gone', 'friends', '5 hours', 'First001'), '1', 'ana shares a visit');
select t.age('v_gone', interval '3 hours');
select t.settle();
select t.is(t.reads('bala', 'v_gone'), '1/', 'bala has it');
select t.is(t.err('chitra', $$select public.report('visit', t.id('v_gone'), 'Not nice')$$) is null and t.err('dev', $$select public.report('visit', t.id('v_gone'), 'Not nice')$$) is null, true, 'two friends report it');
update public.reports set status = 'reviewed' where reporter = t.id('chitra');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_gone')$$) || t.state('v_gone'), '1friends/true/2', 'she deletes it');
select t.is(t.purge('v_gone', interval '29 days'), '0', 'it is a blank row for thirty days');
select t.is(t.reads('bala', 'v_gone'), '0/' || jsonb_build_object('id', t.id('v_gone'))::text, 'and bala is told to drop it');
select t.is(t.purge('v_gone', interval '31 days') || t.changed('service', $$select 1 from public.visits where id = t.id('v_gone')$$), '10', 'then the row goes');
select t.is((select jsonb_object_agg(k, 1) from private.gone_visits g, jsonb_object_keys(to_jsonb(g)) k where g.id = t.id('v_gone')), '{"id": 1, "user_id": 1, "revision": 1, "gone_at": 1}'::jsonb, 'and leaves whose it was, its revision and when');
select t.is((select string_agg(status, ',') from public.reports where target_type = 'visit' and target_id = t.id('v_gone')), 'open', 'the closed report about it goes as before, the open one stays');
delete from public.reports;
select t.is(t.reads('bala', 'v_gone'), '0/', 'bala hears no more of it');
select t.is(t.reads('ana', 'v_gone'), '0/' || jsonb_build_object('id', t.id('v_gone'), 'revision', 2)::text, 'ana''s own phones do, with the revision');
select t.keep('first', t.value('ana', 'select public.changes_since(null, 1)'));
select t.is(t.kept('first') -> 'tombstones' -> 0 ->> 'id', t.id('v_gone')::text, 'in its turn, the oldest first');
select t.is(t.value('ana', format('select public.changes_since(%L::jsonb)', t.kept('first') -> 'next_cursor')) like '%' || t.id('v_gone')::text || '%', false, 'and once');
select t.keep('counted', coalesce(t.used('ana', 'visits'), 0)::text);
select t.is(concat_ws('/', t.save('v_gone', 'friends', '40 days', 'Stale001', 1), t.save('v_gone', 'friends', '40 days', 'Stale001'), t.save('v_gone', 'close', '40 days', 'Stale001', 1)),
  'visit_changed P0001/visit_changed P0001/visit_changed P0001', 'a phone that was away all that time brings it back to nobody');
select t.is((select count(*) from public.visits where id = t.id('v_gone')) || '/' || (t.used('ana', 'visits') - t.kept('counted')::text::integer), '0/0', 'nothing is kept of it, and nothing counted');
select t.is(concat_ws('/', t.err('bala', format('select public.save_visit(%L::jsonb, ''friends'', 2, true)', jsonb_build_object('id', t.id('v_gone'), 'place_id', t.id('p1'), 'visited_at', now()))), t.rows('ana', 'select 1 from private.gone_visits')),
  '42501/-1', 'nobody else takes its number, and no phone reads that table');
select t.is(t.save('v_gone', 'friends', '40 days', 'Again001', 1, true) || t.state('v_gone'), '3friends/false/3', 'when she herself shares it again it is back, and goes on counting');
select t.is(t.sees('bala', 'v_gone') || '/' || (select count(*) from private.gone_visits), '0/0/0', 'it waits two hours, however old, and nothing says any more that it is gone');
select t.settle();
select t.is(t.reads('ana', 'v_gone'), '1/', 'her other phones get it back');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_gone')$$) || t.purge('v_gone', interval '31 days') || t.save('v_gone', 'friends', '40 days', 'Stale001', 3), '11visit_changed P0001', 'deleted a second time it holds again');
select t.is(t.save('v_gone', 'friends', '40 days', 'Again002', 4), '5', 'who has read the newest revision may share it');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_gone')$$) || t.purge('v_gone', interval '31 days'), '11', 'and it goes once more');
select t.is((select revision from private.gone_visits), 6, 'with its newest revision');

-- ---------------------------------------------------------------------------
-- B. Old visits don't wait
-- ---------------------------------------------------------------------------
insert into storage.objects (bucket_id, name) select 'moments', t.path('ana', v, 'Photo001.jpg') from unnest(array['v_old', 'v_day', 'v_sly']) v;
select t.is(t.save('v_old', 'friends', '25 hours', 'Photo001'), '1', 'a visit from more than a day ago, sent now');
select t.is(t.sees('bala', 'v_old') || ' ' || t.sees('esha', 'v_old'), '1/1 0/0', 'is there for a friend at once, with its picture, and for no stranger');
select t.is(t.save('v_day', 'friends', '24 hours', 'Photo001') || t.sees('bala', 'v_day'), '10/0', 'one from just a day ago waits');
select t.is(t.save('v_day', 'friends', '3 days', 'Photo001') || t.sees('bala', 'v_day'), '10/0', 'and saying later that it was longer ago doesn''t open it');
select t.is(t.save('v_old', 'friends', '26 hours', 'Photo001') || t.sees('bala', 'v_old'), '11/1', 'the old one stays when its date is put right');
update storage.objects set created_at = now() + interval '1 minute' where name = t.path('ana', 'v_old', 'Photo001.jpg');
select t.is(t.sees('bala', 'v_old'), '1/0', 'a file put there after the visit waits its two hours');
update storage.objects set created_at = now() where name = t.path('ana', 'v_old', 'Photo001.jpg');
select t.is(t.save('v_old', 'friends', '26 hours', 'Retake01') || t.sees('bala', 'v_old'), '10/0', 'and so does an old visit with another picture');
select t.is(t.save('v_sly', 'friends', '3 days', 'Photo001') || t.save('v_sly', 'friends', '10 minutes', 'Photo001') || t.sees('bala', 'v_sly'), '110/0', 'one that turns out to be from just now is taken back');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_sly')$$) || t.save('v_sly', 'friends', '3 days', 'Photo001', null, true) || t.sees('bala', 'v_sly'), '130/0', 'and one that comes back after a delete waits, however old');

-- ---------------------------------------------------------------------------
-- C. Plans
-- ---------------------------------------------------------------------------
delete from private.unannounced;
select t.is(t.plan(2, '{opt1@p1}', '{bala,chitra}'), null, 'ana asks bala and chitra');
select t.is(t.told(), 'plan_asked>bala plan_asked>chitra', 'who hear of it');
select t.is(concat_ws('/', t.answer('bala', 'in'), t.answer('chitra', 'in'), t.err('chitra', $$select public.leave_plan(t.id('plan'))$$)) || t.guests(), 'open: bala in, chitra left', 'chitra leaves it');
select t.told();
select t.is(coalesce(t.plan(2, '{opt1@p1}', '{bala,chitra}'), '') || t.guests() || t.told(), 'open: bala in, chitra left', 'the plan sent again doesn''t put her back');
select t.is(t.used('ana', 'plan_notices'), 1, 'and counts nothing');
select t.is(coalesce(t.plan(2, '{opt1@p1}', '{bala,chitra}', '{chitra}'), '') || t.guests(), 'open: bala in, chitra -', 'asking her again does, unanswered');
select t.is(t.told() || t.used('ana', 'plan_notices'), 'plan_asked>chitra2', 'she alone is told, and it counts');
select t.is(coalesce(t.plan(2, '{opt1@p1}', '{bala,chitra}', '{chitra}'), '') || t.told() || t.used('ana', 'plan_notices'), '2', 'sent twice it is once');
select t.is(coalesce(t.plan(2, '{opt1@p1}', '{bala,chitra}', '{esha}'), '') || t.guests(), 'open: bala in, chitra -', 'a stranger isn''t asked that way');

select t.is(coalesce(t.plan(2, '{opt1@p1,opt2@p2}', '{bala,chitra}'), '') || t.guests() || ' ' || t.told(), 'open: bala -, chitra - plan_asked>bala plan_asked>chitra', 'another place asks everybody again, and tells them');
select t.is(t.used('ana', 'plan_notices'), 3, 'which counts like another time');
select t.is(concat_ws('/', t.answer('bala', 'in'), t.plan(2, '{opt1@p1}', '{bala,chitra}')) || t.guests(), 'open: bala in, chitra -', 'one place fewer asks nobody');
select t.is(coalesce(t.plan(2, '{opt1@p2}', '{bala,chitra}'), '') || t.guests(), 'open: bala -, chitra -', 'the same choice at another place does');
select t.is((select count(*) from public.plan_votes where user_id = t.id('bala')), 0::bigint, 'and forgets the votes for it');

select t.is(concat_ws('/', t.answer('bala', 'in'), t.err('ana', $$select public.settle_plan(t.id('plan'), t.id('opt1'))$$)) || t.guests(), 'settled: bala in, chitra -', 'ana settles it');
select t.told();
select t.is(coalesce(t.plan(2, '{opt1@p2}', '{bala,chitra}'), '') || t.guests() || t.told(), 'settled: bala in, chitra -', 'sent again it stays settled');
select t.is(coalesce(t.err('chitra', $$select public.leave_plan(t.id('plan'))$$), '') || coalesce(t.plan(2, '{opt1@p2}', '{bala,chitra}', '{chitra}'), '') || t.guests() || ' ' || t.told(),
  'settled: bala in, chitra - plan_asked>chitra', 'somebody can be asked again to a settled plan, which stays settled');
select t.is(coalesce(t.plan(3, '{opt1@p2}', '{bala,chitra}'), '') || t.guests(), 'open: bala -, chitra -', 'another time opens it');
select t.is((select settled_option_id from public.plans where id = t.id('plan')), null, 'with no place settled');
select t.is(t.told(), 'plan_asked>bala plan_asked>chitra', 'and asks everybody');
select t.is(concat_ws('/', t.err('ana', $$select public.settle_plan(t.id('plan'), t.id('opt1'))$$)) || t.told(), 'plan_settled>bala plan_settled>chitra', 'settled a second time they hear of it a second time');
select t.is(coalesce(t.plan(3, '{opt3@p1}', '{bala,chitra}'), '') || t.guests() || ' ' || t.told(), 'open: bala -, chitra - plan_asked>bala plan_asked>chitra', 'other places open it as well');
select t.is(t.err('bala', format('select public.save_plan(%L, now() + interval ''4 days'', ''[]'', array[%L]::uuid[])', t.id('plan'), t.id('ana'))), '22023', 'by its maker alone');

-- One more friend on a settled plan.
select t.is(concat_ws('/', t.err('ana', $$select public.settle_plan(t.id('plan'), t.id('opt3'))$$)) || t.told(), 'plan_settled>bala plan_settled>chitra', 'it is settled again');
select t.keep('spent', t.used('ana', 'plan_notices')::text);
select t.is(coalesce(t.plan(3, '{opt3@p1}', '{bala,chitra,dev}'), '') || t.guests() || ' ' || t.told(), 'settled: bala -, chitra -, dev - plan_asked>dev', 'dev, never asked before, is asked to the settled plan, and nobody else hears of it');
select t.is(coalesce(t.plan(3, '{opt3@p1}', '{bala,chitra,dev}'), '') || t.told() || (t.used('ana', 'plan_notices') - t.kept('spent')::text::integer), '1', 'sent twice he is asked once, and it counts once');
select t.is(coalesce(t.err('dev', $$select public.leave_plan(t.id('plan'))$$), '') || coalesce(t.plan(3, '{opt3@p1}', '{bala,chitra,dev,esha}'), '') || t.guests() || t.told(), 'settled: bala -, chitra -, dev left', 'once he left it doesn''t put him back, nor a stranger on it');
insert into t.ids select 'more' || n, gen_random_uuid() from generate_series(1, 10) n;
insert into auth.users (id) select id from t.ids where name like 'more%';
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at) select id, name || '_first', 'More K', now(), now() from t.ids where name like 'more%';
insert into public.friendships (user_a, user_b, requested_by, status) select least(t.id('ana'), id), greatest(t.id('ana'), id), id, 'accepted' from t.ids where name like 'more%';
select t.is(coalesce(t.err('bala', $$select public.answer_plan(t.id('plan'), 'in', array[t.id('opt3')])$$), '') || t.told(), 'plan_in>ana', 'bala is in');
select t.is(coalesce(t.plan(3, '{opt3@p1}', '{bala}'), '') || t.guests() || t.told(), 'settled: bala in, dev left', 'chitra is taken off the settled plan, which stays settled, and nobody hears of it');
select t.is((t.shown('chitra') is null) || '/' || (select settled_option_id = t.id('opt3') from public.plans where id = t.id('plan')) || '/' || (t.used('ana', 'plan_notices') - t.kept('spent')::text::integer), 'true/true/1', 'she sees it no more, its place stays, and it counts nothing');
select t.is(coalesce(t.plan(3, '{opt3@p1}', '{bala}', '{chitra}'), '') || t.guests() || ' ' || t.told(), 'settled: bala in, chitra -, dev left plan_asked>chitra', 'named only among those to ask again she is on it');
select t.is(t.plan(3, '{opt3@p1}', '{esha}') || t.guests(), 'P0002settled: bala in, chitra -, dev left', 'with no friend left on it nothing changes');
select t.is(t.plan(3, '{opt3@p1}', array(select 'more' || n from generate_series(1, 10) n) || '{bala,chitra}'::text[]), '22023', 'twelve are too many');
select t.is(t.plan(3, '{opt3@p1}', array(select 'more' || n from generate_series(1, 10) n) || '{bala}'::text[]), null, 'eleven are not, when one goes as ten come');
select t.is((select count(*) from public.plan_people where plan_id = t.id('plan') and left_at is null and user_id <> t.id('ana')), 11::bigint, 'and all eleven are on it');
delete from auth.users where id in (select id from t.ids where name like 'more%');
select t.plan(3, '{opt3@p1}', '{bala,chitra}');

-- Bala mutes ana.
select t.told();
delete from public.plan_people where plan_id = t.id('plan') and user_id = t.id('dev');
select t.is(t.err('bala', $$update public.notice_choices set silent = array[t.id('ana')] where user_id = auth.uid()$$), null, 'bala mutes ana');
select t.is(coalesce(t.plan(4, '{opt3@p1}', '{bala,chitra}'), '') || t.told(), 'plan_asked>bala plan_asked>chitra', 'that the plan he is on has another time is told all the same');
select t.is(coalesce(t.plan(4, '{opt3@p2}', '{bala,chitra}'), '') || t.told(), 'plan_asked>bala plan_asked>chitra', 'and another place');
select t.is(concat_ws('/', t.err('ana', $$select public.settle_plan(t.id('plan'), t.id('opt3'))$$), t.err('ana', $$select public.say_in_plan(t.id('plan'), t.id('l4'), 'Bring cash')$$)) || t.told(), 'plan_line>chitra plan_settled>chitra', 'that it is settled isn''t, nor what she says there');
select t.is(coalesce(t.err('bala', $$select public.leave_plan(t.id('plan'))$$), '') || coalesce(t.plan(4, '{opt3@p2}', '{bala,chitra}', '{bala}'), '') || t.guests() || t.told(), 'settled: bala -, chitra -', 'nor that he is asked again after he left');
select t.is(coalesce(t.plan(5, '{opt3@p2}', '{chitra}'), '') || t.told() || coalesce(t.plan(5, '{opt3@p2}', '{bala,chitra}'), '') || t.told(), 'plan_asked>chitra', 'nor that he is asked for the first time');
update public.notice_choices set off = '{plans}' where user_id = t.id('bala');
select t.is(coalesce(t.plan(6, '{opt3@p2}', '{bala,chitra}'), '') || t.told(), 'plan_asked>chitra', 'with plans switched off he hears of no move either');
update public.notice_choices set off = '{}', silent = '{}' where user_id = t.id('bala');
delete from public.plan_lines;
select t.is(coalesce(t.plan(3, '{opt3@p1}', '{bala,chitra}'), '') || t.guests() || ' ' || t.told(), 'open: bala -, chitra - plan_asked>bala plan_asked>chitra', 'unmuted he hears of all of it');

-- Lines.
select t.is(concat_ws('/', t.err('bala', $$select public.say_in_plan(t.id('plan'), t.id('l1'), '  Running late  ')$$), t.err('bala', $$select public.say_in_plan(t.id('plan'), t.id('l1'), 'Twice')$$)), '', 'bala says something in the plan, and his phone sends it twice');
select t.is(t.lines('ana') || '/' || t.lines('chitra') || '/' || t.lines('bala'), 'Running late/Running late/Running late', 'everybody on it reads it, friends of his or not');
select t.is(t.shown('chitra') -> 'lines' -> 0, (select jsonb_build_object('id', id, 'author_id', author_id, 'text', text, 'at', created_at) from public.plan_lines), 'with who and when');
select t.is(t.told(), 'plan_line>ana plan_line>chitra', 'and hears of it');
select t.is(concat_ws('/', t.err('esha', $$select public.say_in_plan(t.id('plan'), t.id('l2'), 'Me too')$$), t.err('dev', $$select public.say_in_plan(t.id('plan'), t.id('l2'), 'Me too')$$),
  t.err('chitra', $$select public.say_in_plan(t.id('plan'), t.id('l1'), 'Mine')$$), t.err('ana', $$select public.say_in_plan(t.id('plan'), t.id('l2'), ' ')$$),
  t.err('ana', $$select public.say_in_plan(t.id('plan'), t.id('l2'), repeat('a', 201))$$), t.err('ana', $$select public.say_in_plan(t.id('plan'), t.id('l2'), 'You id-iot')$$)),
  'P0002/P0002/42501/22023/22023/23514', 'nobody else says anything there, nobody takes another''s line, and none is empty, too long or rude');
select t.is(concat_ws('/', t.err('anon', $$select public.say_in_plan(t.id('plan'), t.id('l2'), 'x')$$), t.rows('ana', 'select 1 from public.plan_lines')), '42501/-1', 'the functions are the only door');
select t.is(t.err('ana', $$select public.say_in_plan(t.id('plan'), t.id('l2'), repeat('🍛', 200))$$), null, 'two hundred of anything fit');
select t.told();
select t.is(concat_ws('/', t.err('chitra', $$select public.block_user(t.id('bala'))$$), t.err('bala', $$select public.say_in_plan(t.id('plan'), t.id('l3'), 'A nasty line')$$)) || t.told(), 'plan_line>ana', 'chitra blocks bala, and isn''t told of what he says next');
select t.is((t.lines('chitra') = t.lines('ana')) || '/' || (t.lines('chitra') like '%nasty%'), 'false/false', 'nor does she read it');
select t.is(t.err('ana', $$select public.report('plan_line', t.id('l3'), 'Look at this')$$), null, 'ana reports it');
select t.is(t.lines('ana') like '%nasty%', false, 'it is gone for her');
select t.is((select evidence || '/' || (target_user = t.id('bala')) from public.reports where target_type = 'plan_line'), 'A nasty line/true', 'and the report has the words');
select t.is(coalesce(t.err('bala', $$select public.remove_plan_line(t.id('l3'))$$), '') || t.lines('bala') like 'Running late|%', true, 'he takes it back');
select t.is(concat_ws('/', coalesce(t.err('chitra', $$select public.report('plan_line', t.id('l3'), 'And me')$$), 'taken'), t.err('dev', $$select public.report('plan_line', t.id('l3'), 'x')$$)), 'taken/P0002', 'who was on the plan can still report it, and nobody else');
select t.err('chitra', $$select public.remove_plan_line(t.id('l1'))$$);
select t.is((select count(*) from public.plan_lines where id = t.id('l1')), 1::bigint, 'nobody takes back what another said');
select t.is(t.err('ana', $$select public.report('profile', t.id('bala'), 'Him')$$), null, 'ana reports him, too');
select t.is((select evidence like '%A nasty line%Running late%' from public.reports where target_type = 'profile'), true, 'with what he said there');

update private.limits set value = 1 where name = 'plan_lines_per_day';
select t.is(t.err('chitra', $$select public.say_in_plan(t.id('plan'), t.id('l4'), 'Hello')$$) is null and t.err('chitra', $$select public.say_in_plan(t.id('plan'), gen_random_uuid(), 'Hello')$$) = '54000', true, 'a day has its limit of lines');
update private.limits set value = 200 where name = 'plan_lines_per_day';
select private.suspend(t.id('chitra'), 'Made up');
select t.is(t.lines('ana') like '%Hello%', false, 'somebody suspended isn''t read');
select t.is(t.err('chitra', $$select public.say_in_plan(t.id('plan'), gen_random_uuid(), 'x')$$) is not null, true, 'and says nothing');
select private.unsuspend(t.id('chitra'));
select t.is(t.err('chitra', $$select public.leave_plan(t.id('plan'))$$) is null and t.shown('chitra') is null, true, 'who left reads no more');
insert into public.plan_lines (id, plan_id, author_id, text, created_at) select gen_random_uuid(), t.id('plan'), t.id('ana'), 'Line ' || n, clock_timestamp() + n * interval '1 second' from generate_series(1, 120) n;
select t.is(jsonb_array_length(t.shown('bala') -> 'lines') || (t.shown('bala') -> 'lines' -> 0 ->> 'text') || (t.shown('bala') -> 'lines' -> 99 ->> 'text'), '100Line 21Line 120', 'the newest hundred, the oldest of them first');
delete from public.plan_lines where text like 'Line %';

-- When it has begun, and when it is over.
delete from private.push_outbox;
update public.plans set starts_at = now() - interval '1 hour' where id = t.id('plan');
select t.is(t.err('bala', $$select public.say_in_plan(t.id('plan'), gen_random_uuid(), 'Ten minutes')$$) is null and t.told() = 'plan_line>ana', true, 'a line is told when the plan has begun');
update public.plans set starts_at = now() - interval '7 hours' where id = t.id('plan');
select t.is(coalesce(t.err('bala', $$select public.say_in_plan(t.id('plan'), gen_random_uuid(), 'That was good')$$), '') || t.told(), '', 'when it is over it is there to read, and not told');
update public.plans set starts_at = now() - interval '25 hours' where id = t.id('plan');
select t.is(t.err('bala', $$select public.say_in_plan(t.id('plan'), gen_random_uuid(), 'x')$$), '22023', 'a day later there is nothing more to say');

-- D. Called off overnight.
update public.plans set starts_at = now() - interval '11 hours' where id = t.id('plan');
select t.is(t.err('ana', $$select public.cancel_plan(t.id('plan'))$$), null, 'ana calls it off');
select t.is(t.told(), 'plan_cancelled>bala', 'which is told until twelve hours after its time');
update public.notice_choices set silent = array[t.id('ana')] where user_id = t.id('bala');
select private.tell(t.id('bala'), t.id('ana'), 'plan_cancelled', t.id('plan'), again => true);
select t.is(t.told(), 'plan_cancelled>bala', 'also to somebody who muted her');
update public.notice_choices set silent = '{}' where user_id = t.id('bala');
update public.plans set starts_at = now() - interval '13 hours' where id = t.id('plan');
select private.tell(t.id('bala'), t.id('ana'), 'plan_cancelled', t.id('plan'), again => true);
select t.is(t.told(), '', 'and then not any more');
select t.is(t.err('bala', $$select public.say_in_plan(t.id('plan'), gen_random_uuid(), 'Next week then')$$) is null and t.told() = '', true, 'a line on a plan called off is not told either');
select t.is(t.plan(2, '{opt1@p1}', '{bala}'), '22023', 'a plan called off stays off');
select t.is(t.value('ana', $$select public.remove_friend(t.id('bala'))$$), 'true', 'ana and bala are friends no more');
select t.is((select count(*) from public.plan_lines where author_id = t.id('bala')), 0::bigint, 'and what he said in her plan goes with it');

-- They go with the plan. The reports are closed first, an open one stays.
delete from private.removed_lines;
update public.plans set starts_at = now() - interval '2 days' where id = t.id('plan');
select t.clean();
select t.is((select count(*) from public.plan_lines) + (select count(*) from private.removed_lines), 0::bigint, 'the lines go with the plan, and leave nothing');
select t.is((select count(*) from public.reports where target_type = 'plan_line'), 2::bigint, 'open reports about them stay');
update public.reports set status = 'dismissed' where target_type = 'plan_line';
select t.clean();
select t.is((select count(*) from public.reports where target_type = 'plan_line'), 0::bigint, 'until they are closed');

-- ---------------------------------------------------------------------------
-- E. Reported pictures, and files nobody needs
-- ---------------------------------------------------------------------------
delete from storage.objects;
insert into storage.objects (bucket_id, name) values
  ('moments', t.path('ana', 'v_ana', 'Again001.jpg')), ('moments', t.path('ana', 'v_ana', 'Unused01.jpg')), ('moments', t.id('ana') || '/avatar-Old00001.jpg');
create function t.remove(who text, file text) returns bigint language sql as $$ select t.changed(who, format('delete from storage.objects where name = %L', file)); $$;
create function t.unused() returns text language sql as $$ select coalesce(t.value('service', $q$select string_agg(right(f, 12), ',' order by f) from public.unused_files() f$q$), ''); $$;
select t.is(t.err('dev', $$select public.report('visit', t.id('v_ana'), 'Not nice')$$), null, 'dev reports a visit');
select t.is(t.remove('ana', t.path('ana', 'v_ana', 'Again001.jpg')), 0::bigint, 'ana can''t remove its picture');
select t.is(t.remove('ana', t.path('ana', 'v_ana', 'Unused01.jpg')), 1::bigint, 'but any other');
-- Somebody writes the path of another's picture into a note and has it reported.
insert into public.reports (reporter, target_type, target_id, target_user, reason, evidence) values (t.id('dev'), 'note', gen_random_uuid(), t.id('bala'), 'x', 'See ' || t.id('ana') || '/avatar-Old00001.jpg');
select t.is(t.remove('ana', t.id('ana') || '/avatar-Old00001.jpg'), 1::bigint, 'a path in somebody else''s words keeps nothing');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_ana')$$), 1::bigint, 'she deletes the visit');
update storage.objects set created_at = now() - interval '3 days';
select t.is(t.unused(), '', 'its picture is still needed');
update public.reports set status = 'reviewed' where target_type = 'visit';
select t.is(t.unused(), 'Again001.jpg', 'until the report is closed, and then it is swept');
select t.is(t.remove('ana', t.path('ana', 'v_ana', 'Again001.jpg')), 1::bigint, 'or removed by her');

insert into storage.objects (bucket_id, name, created_at)
select 'moments', f, now() - interval '3 days' from unnest(array[t.path('ana', 'v_old', 'Retake01.jpg'), t.path('ana', 'v_old', 'Thumb001-t.jpg'), t.id('ana') || '/avatar-New00001.jpg', t.id('ana') || '/avatar-Lost0001.jpg']) f;
insert into storage.objects (bucket_id, name) values ('moments', t.path('ana', 'v_day', 'JustNow1.jpg'));
insert into storage.buckets (id, name) values ('other', 'other');
insert into storage.objects (bucket_id, name, created_at) values ('other', 'something.jpg', now() - interval '3 days');
update public.visits set thumb_path = t.path('ana', 'v_old', 'Thumb001-t.jpg') where id = t.id('v_old');
update public.profiles set avatar_path = t.id('ana') || '/avatar-New00001.jpg' where id = t.id('ana');
select t.is(t.unused(), 'Lost0001.jpg', 'what no visit and no profile names is unused after two days');
select t.is(concat_ws('/', t.err('ana', 'select public.unused_files()'), t.err('anon', 'select public.unused_files()')), '42501/42501', 'only the server asks for it');

-- ---------------------------------------------------------------------------
-- F. The agreement
-- ---------------------------------------------------------------------------
select t.is(t.value('ana', 'select consent_version from public.profiles'), '1', 'everybody starts with the first version');
select t.is(concat_ws('/', t.err('ana', 'select public.agree(2)'), t.value('ana', 'select consent_version || (consent_at = now())::text from public.profiles')), '2true', 'ana agrees to the second, now');
select t.is(concat_ws('/', t.err('ana', 'select public.agree(1)'), t.value('ana', 'select consent_version from public.profiles')), '2', 'an older phone doesn''t take that back');
select t.is(concat_ws('/', t.err('ana', 'select public.agree(null)'), t.err('ana', 'select public.agree(0)'), t.err('ana', 'update public.profiles set consent_version = 3 where id = auth.uid()'), t.err('anon', 'select public.agree(2)')),
  '22023/22023/42501/42501', 'nothing else is a version, and nothing else writes it');

-- ---------------------------------------------------------------------------
-- G. A copy of one's own
-- ---------------------------------------------------------------------------
select t.is(concat_ws('/', t.err('ana', $$select public.leave_note(t.id('n1'), t.id('dev'), t.id('p1'), 'Sealed for dev')$$), t.err('bala', $$select public.report('profile', t.id('ana'), 'Told on by bala')$$)), '', 'ana leaves a note, and bala reports her');
insert into public.apple_tokens (user_id, refresh_token) values (t.id('ana'), 'made-up-refresh');
insert into public.saved_places (user_id, place_id, note) values (t.id('ana'), t.id('p2'), 'The bun');
select t.is(t.err('bala', $$select public.block_user(t.id('ana'))$$), null, 'then he blocks her');
insert into private.friend_asks (requester, asked) values (t.id('ana'), t.id('bala')) on conflict do nothing;
select t.keep('copy', t.value('ana', 'select public.export_me()'));
select t.is(
  (select string_agg(k, ',' order by k) from jsonb_object_keys(t.kept('copy') - 'blocks_kept_after_the_account_went') k),
  'answers_to_plans,counted_today,earlier_handles,favourites,friends,left_out,made_at,notes,notifications,people_you_blocked,pictures,places_you_added,places_you_saved,plans,profile,'
    || 'reactions_you_gave,replies,reports_you_made,requests_you_sent,sign_in,suspended_since,visits,visits_deleted_before,words_you_wrote', 'ana gets all of hers, under plain names');
select t.is(concat_ws('|', t.kept('copy') -> 'profile' ->> 'handle', t.kept('copy') -> 'profile' ->> 'consent_version', t.kept('copy') -> 'sign_in' -> 'identifiers' -> 0 ->> 'identifier',
    jsonb_array_length(t.kept('copy') -> 'visits'), (select string_agg(p ->> 'name', '+' order by p ->> 'name') from jsonb_array_elements(t.kept('copy') -> 'places_you_added') p), t.kept('copy') -> 'places_you_saved' -> 0 ->> 'note',
    (select string_agg(w ->> 'text', '+') from jsonb_array_elements(t.kept('copy') -> 'words_you_wrote') w where w ->> 'in' = 'note')),
  'ana_first|2|000001.ana.0001|' || (select count(*) from public.visits where user_id = t.id('ana')) || '|Bun Counter+Corner Kaapi|The bun|Sealed for dev', 'who she is, her visits, places and words');
select t.is((select string_agg((e ->> 'id') || (e ->> 'revision'), ',') from jsonb_array_elements(t.kept('copy') -> 'visits_deleted_before') e), t.id('v_gone') || '6', 'also what is left of a visit deleted long ago');
select t.is((select string_agg(f ->> 'handle', ',' order by f ->> 'handle') from jsonb_array_elements(t.kept('copy') -> 'friends') f), 'chitra_first,dev_first', 'and her friends');
select t.is(t.kept('copy')::text ~ ('made-up-refresh|Told on|bala|' || t.id('bala')::text), false, 'not the key from Apple, not who reported her, and nothing of somebody who blocked her');
select t.is(t.value('dev', 'select public.export_me()') like '%Sealed for dev%', false, 'and dev''s copy doesn''t open his note before its time');
select t.is(t.kept('copy')::text ~* '"[^"]*(amount|paise|rupee|card|account_number|merchant)[^"]*":', false, 'there is no money in it');
select private.suspend(t.id('ana'), 'Private reason');
select t.is((t.value('ana', 'select public.export_me()')::jsonb ->> 'suspended_since') is not null and t.value('ana', 'select public.export_me()') not like '%Private reason%', true, 'somebody suspended gets a copy too, which says so');
select t.is(t.err('anon', 'select public.export_me()'), '42501', 'nobody gets one without a session');


-- Deleting the account.
select t.is((select count(*) from private.gone_visits where user_id = t.id('ana')), 1::bigint, 'one of ana''s visits is long gone');
select t.is(t.err('service', $$delete from public.profiles where id = t.id('ana')$$), null, 'she deletes her account');
select t.is((select count(*) from private.gone_visits), 0::bigint, 'and nothing is left of that either');

select t.finish();
rollback;
