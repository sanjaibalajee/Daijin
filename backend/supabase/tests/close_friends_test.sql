-- Close friends and the line about oneself, by trying things as each person.
-- Above all: a visit for close friends isn't there, in any way, for a friend
-- who isn't on the list, and nothing tells them that there is a list.
--
-- Plain SQL that prints TAP, as rules_test.sql. Everything is rolled back.

\set ON_ERROR_STOP 1
begin;

\ir kit.psql

insert into t.ids (name, id) values
  ('ana',    '11111111-1111-4111-8111-1111111111c1'),  -- owns the visits
  ('bala',   '22222222-2222-4222-8222-2222222222c2'),  -- friend, on her list
  ('chitra', '33333333-3333-4333-8333-3333333333c3'),  -- friend, not on it
  ('esha',   '55555555-5555-4555-8555-5555555555c5'),  -- stranger
  ('v_open',  'aaaaaaaa-0000-4000-8000-0000000000c1'),  -- for friends
  ('v_close', 'aaaaaaaa-0000-4000-8000-0000000000c2'),  -- for close friends
  ('v_wait',  'aaaaaaaa-0000-4000-8000-0000000000c3'),  -- for close friends, just sent
  ('v_turn',  'aaaaaaaa-0000-4000-8000-0000000000c4'),  -- for friends first, close friends later
  ('v_chitra','aaaaaaaa-0000-4000-8000-0000000000c5'),
  ('r1', 'bbbbbbbb-0000-4000-8000-0000000000c1'), ('r2', 'bbbbbbbb-0000-4000-8000-0000000000c2'),
  ('r3', 'bbbbbbbb-0000-4000-8000-0000000000c3'), ('r4', 'bbbbbbbb-0000-4000-8000-0000000000c4');
insert into auth.users (id) select id from t.ids where name in ('ana', 'bala', 'chitra', 'esha');
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
select id, name || '_close', initcap(name), now(), now() from t.ids where name in ('ana', 'bala', 'chitra', 'esha');
insert into public.friendships (user_a, user_b, requested_by, status)
select least(t.id('ana'), t.id(w)), greatest(t.id('ana'), t.id(w)), t.id('ana'), 'accepted' from unnest(array['bala', 'chitra']) w;
insert into t.ids select 'p_open', t.value('ana', $$select public.upsert_place('manual', null, 'Open Kitchen', 12.95, 77.61)$$)::uuid;
insert into t.ids select 'p_secret', t.value('ana', $$select public.upsert_place('manual', null, 'Quiet Corner', 12.91, 77.65)$$)::uuid;

-- What the phone sends for a visit.
create function t.visit(who text, visit text, place text, tail text default 'Photo001') returns text language sql stable as $$
  select format('select public.save_visit(%L::jsonb, ', jsonb_build_object(
    'id', t.id(visit), 'place_id', t.id(place), 'visited_at', now() - interval '20 hours', 'note', 'Dosa',
    'photo_path', t.path(who, visit, tail || '.jpg'), 'thumb_path', t.path(who, visit, tail || '-t.jpg')
  ));
$$;
create function t.save(who text, visit text, place text, audience text, tail text default 'Photo001', again boolean default false) returns text language sql as $$
  select t.err(who, t.visit(who, visit, place, tail) || quote_literal(audience) || ', null, ' || again || ')');
$$;
create function t.sync(who text, label text, since text default null) returns text language sql as $$
  select t.keep(label, t.value(who, format('select public.changes_since(%L::jsonb)', case when since is null then null else (t.kept(since) -> 'next_cursor')::text end)));
$$;
create function t.sees(who text, visit text) returns bigint language sql as $$
  select t.rows(who, format('select id, note, photo_path from public.visits where id = %L', t.id(visit)));
$$;
create function t.files(who text, visit text) returns bigint language sql as $$
  select t.rows(who, format('select 1 from storage.objects where name like %L', '%/' || t.id(visit)::text || '-%'));
$$;
grant execute on all functions in schema t to public;

-- ---------------------------------------------------------------------------
-- One line about oneself
-- ---------------------------------------------------------------------------
select t.is(t.err('ana', $$update public.profiles set about = E'  Dosa first,\n questions   later ' where id = auth.uid()$$), null, 'ana writes a line about herself');
select t.is((select about from public.profiles where id = t.id('ana')), 'Dosa first, questions later', 'it is kept as one line');
select t.is(
  concat_ws('/', t.err('ana', $$update public.profiles set about = repeat('a', 81) where id = auth.uid()$$), t.err('ana', $$update public.profiles set about = 'Such an id-iot' where id = auth.uid()$$),
    t.changed('bala', $$update public.profiles set about = 'Hers' where id = t.id('ana')$$)),
  '23514/23514/0', 'not longer than eighty, not rude, and not someone else''s');
select t.is(
  concat_ws('/', t.value('bala', $$select about from public.find_profiles('ana_close')$$), t.value('bala', $$select about from private.cards_for(array[t.id('ana')])$$), t.rows('esha', $$select 1 from private.cards_for(array[t.id('ana')])$$)),
  'Dosa first, questions later/Dosa first, questions later/0', 'it goes with her card, to whoever gets that');
select t.is(t.err('ana', $$update public.profiles set about = null where id = auth.uid()$$), null, 'taken away again');
select t.is((select about from public.profiles where id = t.id('ana')), '', 'it is empty');

-- ---------------------------------------------------------------------------
-- The list
-- ---------------------------------------------------------------------------
select t.is(t.err('ana', $$select public.set_close_friend(t.id('bala'), true)$$), null, 'ana puts bala on her list');
select t.is(t.err('ana', $$select public.set_close_friend(t.id('bala'), true)$$), null, 'twice is once');
select t.is(concat_ws('/', t.err('ana', $$select public.set_close_friend(t.id('esha'), true)$$), t.err('ana', $$select public.set_close_friend(t.id('ana'), true)$$), t.err('ana', $$select public.set_close_friend(t.id('chitra'), null)$$),
  t.err('anon', $$select public.set_close_friend(t.id('bala'), true)$$)), 'P0002/P0002/22023/42501', 'only a friend, and only by someone signed in');
select t.is(t.err('ana', $$select public.set_close_friend(t.id('esha'), false)$$), null, 'taking off somebody who isn''t on it does nothing');
select t.is(
  concat_ws('/', t.rows('ana', 'select 1 from public.close_friends'), t.rows('bala', 'select 1 from public.close_friends'), t.rows('bala', 'select 1 from private.taken_back'),
    t.err('bala', $$insert into public.close_friends (owner_id, friend_id) values (t.id('bala'), t.id('ana'))$$)),
  '-1/-1/-1/42501', 'the tables can''t be read or written from the app');

-- ---------------------------------------------------------------------------
-- A visit for close friends
-- ---------------------------------------------------------------------------
select t.is(t.save('ana', 'v_open', 'p_open', 'friends'), null, 'ana shares a visit with friends');
select t.is(t.save('ana', 'v_close', 'p_secret', 'close'), null, 'one with close friends');
select t.is(t.save('ana', 'v_wait', 'p_secret', 'close'), null, 'another one just now');
select t.is(t.save('ana', 'v_turn', 'p_open', 'friends'), null, 'and one more with friends');
select t.is(t.save('ana', 'v_none', 'p_open', 'nobody'), '22023', 'there is no other audience');
select t.is(t.err('chitra', $$insert into public.visits (id, user_id, place_id, visited_at) values (t.id('v_chitra'), t.id('chitra'), (select id from public.places limit 1), now() - interval '1 day')$$),
  '42501', 'a visit needs a place one may name');
select t.is(t.err('chitra', format('select public.save_visit(%L::jsonb, %L)', jsonb_build_object('id', t.id('v_open'), 'place_id', t.id('p_open'), 'visited_at', now(), 'note', 'Mine'), 'friends')),
  '42501', 'nobody writes over somebody else''s visit');
insert into storage.objects (bucket_id, name)
select 'moments', t.path('ana', v, 'Photo001' || e) from unnest(array['v_open', 'v_close', 'v_wait', 'v_turn']) v, unnest(array['.jpg', '-t.jpg']) e;
select t.age(v, interval '2 days') from unnest(array['v_open', 'v_close', 'v_turn']) v;
select t.settle();

select t.is(t.sees('bala', 'v_close') || '/' || t.files('bala', 'v_close') || '/' || t.rows('bala', $$select 1 from public.places where id = t.id('p_secret')$$), '1/2/1', 'bala reads it: the row, its two files and the place');
select t.is(t.sees('bala', 'v_wait') || '/' || t.files('bala', 'v_wait'), '0/0', 'but not before its two hours are over');
select t.is(t.sees('ana', 'v_close') || '/' || t.sees('ana', 'v_wait'), '1/1', 'ana reads all of hers');

select t.is(t.sees('chitra', 'v_open') || '/' || t.files('chitra', 'v_open'), '1/2', 'chitra reads what is for friends');
select t.is(t.sees('chitra', 'v_close') || '/' || t.files('chitra', 'v_close') || '/' || t.rows('chitra', $$select 1 from public.places where id = t.id('p_secret')$$), '0/0/0', 'of the other there is no row, no file and no place');
select t.is(t.value('chitra', $$select count(*) from public.visits where user_id = t.id('ana')$$), '2', 'it isn''t counted either');

-- Paws, wants, replies, reports: the answers are those for a visit that never was.
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_close'), t.id('bala'))$$), null, 'bala leaves a paw');
select t.is(t.err('bala', $$select public.send_reply(t.id('r1'), t.id('v_close'), t.id('bala'), 'Without me?')$$), null, 'and writes to her');
select t.is(t.err('ana', $$select public.send_reply(t.id('r2'), t.id('v_close'), t.id('bala'), 'Saturday')$$), null, 'and she writes back');
select t.is(t.rows('chitra', $$select 1 from public.reactions where visit_id = t.id('v_close')$$), 0::bigint, 'chitra sees no paw on it');
select t.is(
  concat_ws('/', t.err('chitra', $$insert into public.reactions (visit_id, user_id) values (t.id('v_close'), t.id('chitra'))$$), t.err('chitra', $$select public.send_reply(t.id('r3'), t.id('v_close'), t.id('chitra'), 'Me too')$$),
    t.err('chitra', $$select public.report('visit', t.id('v_close'), 'Rude')$$), t.err('chitra', $$select public.report('reply', t.id('r1'), 'Rude')$$)),
  concat_ws('/', t.err('chitra', $$insert into public.reactions (visit_id, user_id) values (gen_random_uuid(), t.id('chitra'))$$), t.err('chitra', $$select public.send_reply(t.id('r3'), gen_random_uuid(), t.id('chitra'), 'Me too')$$),
    t.err('chitra', $$select public.report('visit', gen_random_uuid(), 'Rude')$$), t.err('chitra', $$select public.report('reply', gen_random_uuid(), 'Rude')$$)),
  'a paw, a line and a report are refused as for a visit that never was');
select t.is(t.err('ana', $$select public.send_reply(t.id('r3'), t.id('v_close'), t.id('chitra'), 'You should know')$$), 'P0002', 'and ana can''t give it away by writing to her about it');

-- What a phone is sent.
select t.settle();
select t.sync('bala', 'bala_1');
select t.sync('chitra', 'chitra_1');
select t.sync('ana', 'ana_1');
select t.is(t.names(t.kept('bala_1'), 'visits'), 'v_close,v_open,v_turn', 'bala''s phone gets it');
select t.is(t.names(t.kept('chitra_1'), 'visits') || '/' || t.names(t.kept('chitra_1'), 'tombstones'), 'v_open,v_turn/', 'chitra''s gets neither the visit nor a tombstone');
select t.is(t.kept('chitra_1')::text ~ (t.id('v_close')::text || '|' || t.id('p_secret')::text || '|Quiet Corner'), false, 'and nothing in her answer names it or its place');
select t.is(
  (select string_agg(distinct e ->> 'audience', ',') from jsonb_array_elements(t.kept('bala_1') -> 'visits') e)
    || (select string_agg(e::text, ',') from jsonb_array_elements(t.kept('bala_1') -> 'close_friends') e),
  null, 'bala isn''t told that it is for close friends, or that he is one');
select t.is(t.kept('bala_1') -> 'close_friends', t.kept('chitra_1') -> 'close_friends', 'both are told the same about a list: their own, which is empty');
select t.is(
  (select string_agg(i.name || ':' || (e ->> 'audience'), ' ' order by i.name) from jsonb_array_elements(t.kept('ana_1') -> 'visits') e join t.ids i on i.id = (e ->> 'id')::uuid),
  'v_close:close v_open:friends v_turn:friends v_wait:close', 'ana''s own phones know');
select t.is(t.kept('ana_1') -> 'close_friends', jsonb_build_array(t.id('bala')), 'and have her list');
select t.is(
  concat_ws('/', t.rows('bala', 'select audience from public.visits'), t.rows('chitra', $$select 1 from public.visits where audience = 'close'$$), t.rows('ana', 'select audience from public.visits'), t.rows('bala', 'select * from public.visits')),
  '-1/-1/-1/-1', 'who a visit is for can''t be selected or asked about');

-- ---------------------------------------------------------------------------
-- A visit deleted, hidden or changed: who hears of it
-- ---------------------------------------------------------------------------
select t.is(t.changed('ana', $$update public.visits set note = 'Two dosas' where id = t.id('v_close')$$), 1::bigint, 'ana changes the note');
select t.settle();
select t.sync('bala', 'bala_2', 'bala_1');
select t.sync('chitra', 'chitra_2', 'chitra_1');
select t.is(t.names(t.kept('bala_2'), 'visits') || '/' || t.names(t.kept('chitra_2'), 'visits') || t.names(t.kept('chitra_2'), 'tombstones'), 'v_close/', 'bala hears of it, chitra of nothing');
select t.is(t.kept('chitra_2') -> 'next_cursor', t.kept('chitra_1') -> 'next_cursor', 'not even by a cursor that moved');

-- From friends to close friends.
select t.is(t.err('chitra', $$insert into public.reactions (visit_id, user_id, kind) values (t.id('v_turn'), t.id('chitra'), 'want')$$), null, 'chitra wants to go to another one');
select t.is(t.err('chitra', $$select public.send_reply(t.id('r3'), t.id('v_turn'), t.id('chitra'), 'Looks good')$$), null, 'and says so');
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_turn'), t.id('bala'))$$), null, 'bala leaves a paw on it');
select t.is(t.save('ana', 'v_turn', 'p_open', 'close'), null, 'ana keeps that visit for close friends from now on');
select t.is(t.sees('bala', 'v_turn') || '/' || t.sees('chitra', 'v_turn') || '/' || t.files('chitra', 'v_turn'), '1/0/0', 'which bala still reads, at once, and chitra doesn''t');
select t.is(
  (select string_agg(i.name, ',') from public.reactions r join t.ids i on i.id = r.user_id where r.visit_id = t.id('v_turn')) || '/' || (select count(*) from public.replies where visit_id = t.id('v_turn')),
  'bala/0', 'chitra''s want and her line are gone, as with a delete');
select t.is(jsonb_array_length(t.value('chitra', 'select public.together()')::jsonb -> 'replies'), 0, 'she is sent no line about it');
select t.settle();
select t.sync('bala', 'bala_3', 'bala_2');
select t.sync('chitra', 'chitra_3', 'chitra_2');
select t.is(t.names(t.kept('bala_3'), 'visits') || '/' || t.names(t.kept('bala_3'), 'tombstones'), 'v_turn/', 'bala''s phone keeps it');
select t.is(t.names(t.kept('chitra_3'), 'visits') || '/' || t.names(t.kept('chitra_3'), 'tombstones'), '/v_turn', 'chitra''s drops it');
select t.is(
  (select string_agg(distinct k, ',') from jsonb_array_elements(t.kept('chitra_3') -> 'tombstones') e, jsonb_object_keys(e) k), 'id',
  'by a tombstone like any other');

-- Off the list, and on it.
select t.is(t.err('ana', $$select public.set_close_friend(t.id('bala'), false)$$), null, 'ana takes bala off her list');
select t.is(t.sees('bala', 'v_close') || '/' || t.files('bala', 'v_close') || '/' || t.sees('bala', 'v_open') || '/' || t.rows('bala', $$select 1 from public.places where id = t.id('p_secret')$$), '0/0/1/0', 'at once he reads only what is for friends');
select t.is((select count(*) from public.reactions where user_id = t.id('bala')) + (select count(*) from public.replies where guest_id = t.id('bala')), 0::bigint, 'his paws there and what they wrote are gone');
select t.is(t.changed('bala', $$delete from public.reactions where visit_id = t.id('v_close')$$), 0::bigint, 'so taking a paw back finds nothing, as on a deleted visit');
select t.settle();
select t.sync('bala', 'bala_4', 'bala_3');
select t.is(t.names(t.kept('bala_4'), 'visits') || '/' || t.names(t.kept('bala_4'), 'tombstones'), '/v_close,v_turn', 'his phone drops those visits, and never hears of the one he hadn''t seen');
select t.is(t.kept('bala_4') -> 'friendships' -> 0 ->> 'status', 'accepted', 'they are friends as before');

select t.is(t.err('ana', $$select public.set_close_friend(t.id('bala'), true)$$), null, 'and back on it');
select t.is(t.err('ana', $$select public.set_close_friend(t.id('chitra'), true)$$), null, 'and chitra too');
select t.settle();
select t.sync('bala', 'bala_5', 'bala_4');
select t.sync('chitra', 'chitra_5', 'chitra_3');
select t.sync('chitra', 'chitra_first');
select t.is(t.names(t.kept('bala_5'), 'visits') || '/' || t.names(t.kept('bala_5'), 'tombstones'), 'v_close,v_turn/', 'which brings them again');
select t.is(t.names(t.kept('chitra_5'), 'visits') || '/' || t.names(t.kept('chitra_5'), 'tombstones'), 'v_close,v_turn/', 'chitra gets the older ones as well');
select t.is(t.names(t.kept('chitra_first'), 'visits') || '/' || t.names(t.kept('chitra_first'), 'tombstones'), 'v_close,v_open,v_turn/', 'a new phone of hers gets each once');
select t.sync('chitra', 'chitra_again', 'chitra_5');
select t.is(t.names(t.kept('chitra_again'), 'visits'), '', 'and asking again brings nothing');

-- Deleted, while chitra is off the list again and had been told.
select t.is(t.err('ana', $$select public.set_close_friend(t.id('chitra'), false)$$), null, 'chitra is taken off');
select t.settle();
select t.sync('chitra', 'chitra_6', 'chitra_5');
select t.is(t.names(t.kept('chitra_6'), 'tombstones'), 'v_close,v_turn', 'and told once');
select t.is(t.changed('ana', $$update public.visits set deleted_at = now() where id = t.id('v_close')$$), 1::bigint, 'ana deletes the visit');
select t.is((select audience from public.visits where id = t.id('v_close')), 'close', 'which still knows who it was for');
select t.is(t.save('ana', 'v_turn', 'p_open', 'friends', again => true), null, 'and gives the other back to all friends');
select t.settle();
select t.sync('bala', 'bala_7', 'bala_5');
select t.sync('chitra', 'chitra_7', 'chitra_6');
select t.is(t.names(t.kept('bala_7'), 'visits') || '/' || t.names(t.kept('bala_7'), 'tombstones'), 'v_turn/v_close', 'bala hears of both');
select t.is(t.names(t.kept('chitra_7'), 'visits') || '/' || t.names(t.kept('chitra_7'), 'tombstones'), 'v_turn/', 'chitra only gets the one that is back');

-- ---------------------------------------------------------------------------
-- What ends with a friendship
-- ---------------------------------------------------------------------------
select t.is(t.value('bala', $$select public.remove_friend(t.id('ana'))$$), 'true', 'bala ends the friendship');
select t.is((select count(*) from public.close_friends) + (select count(*) from private.taken_back where viewer_id = t.id('bala')), 0::bigint, 'and is on no list any more');
insert into public.friendships (user_a, user_b, requested_by, status) values (least(t.id('ana'), t.id('bala')), greatest(t.id('ana'), t.id('bala')), t.id('ana'), 'accepted');
select t.turn_visible('v_wait');
select t.is(t.sees('bala', 'v_wait') || '/' || t.sees('bala', 'v_open'), '0/1', 'friends again, he is a friend like any other');
select t.is(t.err('chitra', $$select public.set_close_friend(t.id('ana'), true)$$), null, 'chitra has a list of her own');
select t.is(t.sees('chitra', 'v_wait'), 0::bigint, 'which opens nothing of ana''s');
select private.suspend(t.id('ana'), 'Made up');
select t.is((t.value('ana', 'select public.changes_since()')::jsonb ->> 'suspended') || '/' || (t.value('chitra', 'select public.changes_since()')::jsonb ->> 'suspended'), 'true/false', 'a suspended person''s own phone is told so, and nobody else''s');
select t.is(t.err('ana', $$select public.set_close_friend(t.id('chitra'), true)$$), 'P0002', 'someone suspended changes no list');
delete from auth.users where id = t.id('ana');
select t.is((select count(*) from public.close_friends) + (select count(*) from private.taken_back), 0::bigint, 'and a deleted account leaves nothing on one');

select t.finish();
rollback;
