-- What the review of safety asked for: nobody learns where somebody is now,
-- nobody escapes a report, and what an account leaves behind is a handle.
--
-- Plain SQL that prints TAP, as rules_test.sql. Everything is rolled back.

\set ON_ERROR_STOP 1
begin;

\ir kit.psql

insert into t.ids (name, id) values
  ('ana',    '11111111-1111-4111-8111-1111111111f1'), ('bala', '22222222-2222-4222-8222-2222222222f2'),
  ('chitra', '33333333-3333-4333-8333-3333333333f3'), ('dev',  '44444444-4444-4444-8444-4444444444f4'),
  ('esha',   '55555555-5555-4555-8555-5555555555f5'), ('nobody', '66666666-6666-4666-8666-6666666666f6'),
  ('v_ana',  'aaaaaaaa-0000-4000-8000-0000000000f1'), ('v_close', 'aaaaaaaa-0000-4000-8000-0000000000f2'),
  ('v_ahead','aaaaaaaa-0000-4000-8000-0000000000f3'), ('v_bala', 'aaaaaaaa-0000-4000-8000-0000000000f4'),
  ('plan',   'cccccccc-0000-4000-8000-0000000000f1'), ('opt',   'cccccccc-0000-4000-8000-0000000000f2'),
  ('n1',     'dddddddd-0000-4000-8000-0000000000f1'), ('n2',    'dddddddd-0000-4000-8000-0000000000f2'),
  ('n3',     'dddddddd-0000-4000-8000-0000000000f3'),
  ('r1',     'eeeeeeee-0000-4000-8000-0000000000f1'), ('r2',    'eeeeeeee-0000-4000-8000-0000000000f2');
insert into auth.users (id) select id from t.ids where name in ('ana', 'bala', 'chitra', 'dev', 'esha', 'nobody');
insert into public.profiles (id, handle, display_name, about, adult_confirmed_at, consent_at)
select id, name || '_care', initcap(name), 'Likes tea', now(), now() from t.ids where name in ('ana', 'bala', 'chitra', 'dev', 'esha');
create function t.befriend(a text, b text) returns void language sql as $$
  insert into public.friendships (user_a, user_b, requested_by, status)
  values (least(t.id(a), t.id(b)), greatest(t.id(a), t.id(b)), t.id(a), 'accepted') on conflict do nothing;
  -- Long ago.
  alter table public.friendships disable trigger friendships_before_write;
  update public.friendships set accepted_at = now() - interval '9 days' where user_a = least(t.id(a), t.id(b)) and user_b = greatest(t.id(a), t.id(b));
  alter table public.friendships enable trigger friendships_before_write;
$$;
select t.befriend('ana', x) from unnest(array['bala', 'chitra', 'dev']) x;
insert into t.ids select 'p', t.value('ana', $$select public.upsert_place('manual', null, 'Paati''s Mess', 12.95, 77.61, 'bengaluru', 'cafe')$$)::uuid;
insert into public.push_tokens (user_id, device_id, apns_token, environment)
select id, 'PHONE-' || upper(name), repeat(left(md5(name), 2), 32), 'production' from t.ids where name in ('ana', 'bala');
insert into public.notice_choices (user_id, quiet_from, quiet_to) select id, 0, 0 from t.ids where name in ('ana', 'bala');

create function t.save(who text, visit text, photo text, at timestamptz default now() - interval '1 day', audience text default 'friends', again boolean default false) returns text language sql as $$
  select t.err(who, format('select public.save_visit(%L::jsonb, %L, null, %L)', jsonb_build_object(
    'id', t.id(visit), 'place_id', t.id('p'), 'visited_at', at, 'note', 'Bun butter jam', 'photo_path', t.path(who, visit, photo || '.jpg')), audience, again));
$$;
create function t.note(note text, words text, reader text default 'bala') returns text language sql as $$
  select t.err('ana', format('select public.leave_note(%L, %L, %L, %L)', t.id(note), t.id(reader), t.id('p'), words));
$$;
create function t.together(who text, part text) returns jsonb language sql as $$ select t.value(who, 'select public.together()')::jsonb -> part; $$;
create function t.notes(who text) returns text language sql as $$
  select coalesce(string_agg(i.name || case when n ->> 'thanked_at' is null then '' else '+' end, ',' order by i.name), '')
  from jsonb_array_elements(t.together(who, 'notes')) n join t.ids i on i.id = (n ->> 'id')::uuid;
$$;
create function t.told() returns text language sql as $$
  select coalesce(string_agg((e ->> 'kind') || ':' || (e ->> 'count'), ' ' order by e ->> 'kind'), '') from jsonb_array_elements(t.value('service', 'select public.claim_pushes()')::jsonb) e;
$$;
-- One note's two hours, or its thanks' two hours, are over.
create function t.note_age(note text, how_long interval) returns void language sql as $$
  update public.left_notes set created_at = now() - how_long where id = t.id(note);
  update private.push_outbox set due_at = clock_timestamp() + interval '2 hours' - how_long where subject = t.id(note) and kind = 'note';
$$;
create function t.used(who text, what text) returns integer language sql as $$
  select coalesce((select c.n from private.daily_counts c where c.user_id = t.id(who) and c.what = used.what), 0);
$$;
create function t.gone(who text, visit text) returns text language sql as $$
  select t.value(who, format('select count(*) from private.friend_tombstones(''-infinity'') f where f.id = %L', t.id(visit)));
$$;
create function t.clean() returns text language sql as $$ select '# cleaned ' || t.value('service', 'select public.purge_expired()'); $$;
grant execute on all functions in schema t to public;

-- ---------------------------------------------------------------------------
-- A. Notes and thanks wait two hours
-- ---------------------------------------------------------------------------
select t.is(concat_ws('/', t.note('n1', 'Try the podi'), t.note('n2', 'And the bun')), '', 'ana leaves two notes');
select t.is(t.notes('ana') || '|' || t.notes('bala'), 'n1,n2|', 'she sees them at once, and bala nothing');
select t.is(t.told(), '', 'nor does his phone');
select t.note_age('n1', interval '119 minutes');
select t.is(t.notes('bala') || t.told(), '', 'a minute before the two hours there is still nothing');
select t.note_age('n1', interval '2 hours');
select t.is(t.notes('bala') || '|' || t.told(), 'n1|note:1', 'then one is there, and it doesn''t take the newer one along, not in the count either');
select t.is(t.value('bala', $$select public.open_note(t.id('n1'))$$) || coalesce(t.err('bala', $$select public.thank_note(t.id('n1'))$$), ''), 'Try the podi', 'bala opens it there and says thanks');
select t.is(t.notes('ana') || '|' || t.notes('bala') || '|' || t.told(), 'n1,n2|n1+|', 'he sees that he did, and ana neither sees nor hears it');
update public.left_notes set thanked_at = now() - interval '2 hours' where id = t.id('n1');
update private.push_outbox set due_at = clock_timestamp() where kind = 'note_thanked';
select t.is(t.notes('ana') || '|' || t.told(), 'n1+,n2|note_thanked:1', 'until two hours later');
select t.is(
  (select string_agg(k, ',' order by k) from jsonb_object_keys(t.value('ana', 'select public.together()')::jsonb) k),
  'favourites,notes,plans,plans_with_blocked,replies,server_time', 'an older phone finds every list it knows');

-- Two who blocked each other, in the plan of a third.
insert into public.plans (id, owner_id, starts_at) values (t.id('plan'), t.id('ana'), now() + interval '1 day');
insert into public.plan_options (id, plan_id, position, place_id) values (t.id('opt'), t.id('plan'), 0, t.id('p'));
insert into public.plan_people (plan_id, user_id, answer) select t.id('plan'), t.id(x), 'in' from unnest(array['ana', 'chitra', 'dev']) x;
select t.is(t.err('chitra', $$select public.block_user(t.id('dev'))$$), null, 'chitra blocks dev, who is in the same plan of ana''s');
select t.is(concat_ws(' ', t.together('chitra', 'plans_with_blocked'), t.together('dev', 'plans_with_blocked'), t.together('ana', 'plans_with_blocked')),
  jsonb_build_array(t.id('plan'))::text || ' [] []', 'she is told, and neither he nor ana');
select t.is(
  (select string_agg(x -> 'profile' ->> 'handle', ',' order by x -> 'profile' ->> 'handle') from jsonb_array_elements(t.together('dev', 'plans') -> 0 -> 'people') x),
  'ana_care,dev_care', 'he only doesn''t see her, as before');
select private.suspend(t.id('chitra'), 'Made up');
select t.is(t.together('chitra', 'plans_with_blocked')::text || '/' || jsonb_array_length(t.together('chitra', 'plans')), '[]/0', 'someone suspended is told of no plan at all');
select private.unsuspend(t.id('chitra'));
select t.is(t.err('chitra', $$select public.leave_plan(t.id('plan'))$$), null, 'chitra leaves');
select t.is(t.together('chitra', 'plans_with_blocked'), '[]'::jsonb, 'and that is that');

-- ---------------------------------------------------------------------------
-- C. Reports
-- ---------------------------------------------------------------------------
select t.is(t.save('ana', 'v_ana', 'First001'), null, 'ana shares a visit');
select t.age('v_ana', interval '3 hours');
select t.is(concat_ws('/', t.err('bala', $$select public.send_reply(t.id('r1'), t.id('v_ana'), t.id('bala'), 'Nice')$$),
  t.err('ana', $$select public.send_reply(t.id('r2'), t.id('v_ana'), t.id('bala'), 'A nasty line')$$)), '', 'bala writes to her, and she writes something nasty back');
select t.is(t.err('ana', $$select public.remove_reply(t.id('r2'))$$), null, 'which she takes back');
select t.is(t.err('bala', $$select public.report('reply', t.id('r2'), 'She wrote this')$$), null, 'bala can report it all the same');
select t.is((select evidence || '/' || (target_user = t.id('ana')) from public.reports where target_id = t.id('r2')), 'A nasty line/true', 'with what it said and who wrote it');
select t.is(concat_ws('/', t.err('chitra', $$select public.report('reply', t.id('r2'), 'x')$$), t.err('ana', $$select public.report('reply', t.id('r2'), 'x')$$), t.err('bala', $$select public.report('note', t.id('r2'), 'x')$$)),
  'P0002/P0002/P0002', 'nobody else can, and not as something it isn''t');

select t.is(t.err('ana', $$select public.block_user(t.id('bala'))$$), null, 'ana blocks bala before he can report the note');
select t.is((select string_agg(i.name, ',' order by i.name) from private.removed_lines l join t.ids i on i.id = l.line_id), 'n1,r1,r2', 'what either could read is kept, and not the note that was still sealed');
select t.is(t.err('bala', $$select public.report('note', t.id('n1'), 'And this')$$), null, 'he reports the note');
select t.is(t.err('bala', $$select public.report('profile', t.id('ana'), 'Her, too')$$), null, 'and her');
select t.is((select evidence from public.reports where target_type = 'profile' and target_id = t.id('ana')),
  E'ana_care\nAna\nLikes tea\n\nWritten to whoever reports:\nA nasty line\nTry the podi', 'with what she wrote to him, and nothing he wrote or never read');
select t.is(t.err('bala', $$select public.report('visit', t.id('v_ana'), 'x')$$), 'P0002', 'a visit he can''t read any more is not there');
select t.is(
  coalesce(t.err('bala', $$select public.report('profile', gen_random_uuid(), 'x')$$), 'taken') || '/' || (select count(*) from public.reports where reason = 'x') || '/' || t.used('bala', 'reports'),
  'taken/0/4', 'somebody who isn''t there is answered like somebody who blocked him, counted, and not written down');
select private.suspend(t.id('ana'), 'Made up');
select t.is(coalesce(t.err('chitra', $$select public.report('profile', t.id('ana'), 'Me too')$$), 'taken') || '/' || t.err('ana', $$select public.report('profile', t.id('bala'), 'No, him')$$),
  'taken/42501', 'someone suspended can be reported, and reports nobody');
select private.unsuspend(t.id('ana'));
select t.is(concat_ws('/', t.rows('ana', 'select 1 from private.removed_lines'), t.rows('ana', 'select 1 from public.reports'), t.err('ana', $$select private.report_evidence('note', t.id('n1'), t.id('bala'))$$)),
  '-1/-1/42501', 'none of it can be read from the app');

-- The same identifier with other words can't replace what is kept.
select t.is(t.err('ana', $$select public.unblock_user(t.id('bala'))$$), null, 'ana lifts the block');
select t.befriend('ana', 'bala');
delete from public.reports where target_type = 'note';
select t.is(t.note('n1', 'Something harmless'), null, 'and leaves a note under the old identifier');
select t.is(t.value('bala', $$select public.open_note(t.id('n1'))$$) || coalesce(t.err('ana', $$select public.remove_note(t.id('n1'))$$), ''), 'Something harmless', 'he reads it, she takes it back');
select t.is((select count(*) from private.removed_lines where line_id = t.id('n1')), 2::bigint, 'both are kept');

-- How long.
update private.removed_lines set removed_at = now() - interval '29 days';
select t.clean();
select t.is((select count(*) from private.removed_lines), 4::bigint, 'after 29 days the lines are there');
update private.removed_lines set removed_at = now() - interval '31 days';
select t.clean();
select t.is((select count(*) from private.removed_lines) || '/' || (select count(*) from public.reports where target_type = 'reply' and evidence = 'A nasty line'), '0/1', 'after 31 they are gone, and an open report keeps its copy');
update public.reports set status = 'reviewed' where target_type = 'reply';
select t.clean();
select t.is((select count(*) from public.reports where target_type = 'reply'), 0::bigint, 'until it is closed');

-- ---------------------------------------------------------------------------
-- D. Searching
-- ---------------------------------------------------------------------------
select t.is(concat_ws('/', t.rows('esha', $$select 1 from public.find_profiles('ba')$$), t.rows('esha', $$select 1 from public.find_profiles('bal')$$)), '0/1', 'three letters find somebody, two don''t');
select t.is(concat_ws('/',
    '[' || t.value('esha', $$select about from public.find_profiles('bala')$$) || ']', t.value('esha', $$select about from public.find_profiles('bala_care')$$), t.value('ana', $$select about from public.find_profiles('bala')$$)),
  '[]/Likes tea/Likes tea', 'the line about somebody is for who knows the whole handle or them');
select t.is(t.err('nobody', $$select * from public.find_profiles('bala')$$), '42501', 'nobody searches without a profile');
select t.is((select value from private.limits where name = 'profile_searches_per_day'), 100, 'a hundred times a day');

-- ---------------------------------------------------------------------------
-- E. Limits
-- ---------------------------------------------------------------------------
insert into t.ids select 'p_esha', t.value('esha', $$select public.upsert_place('manual', null, 'Mine', 12.9, 77.6)$$)::uuid;
select t.is(concat_ws('/', t.err('esha', $$insert into public.saved_places (user_id, place_id) values (auth.uid(), t.id('p_esha'))$$),
  t.used('esha', 'saves'), t.used('ana', 'visits'), t.used('ana', 'blocks')), '1/1/1', 'a place saved, a visit and a block each count');
select t.is(t.save('ana', 'v_ana', 'First001'), null, 'the same visit sent again');
select t.is(t.used('ana', 'visits'), 1, 'doesn''t');
update private.limits set value = 1 where name in ('visits_per_day', 'blocks_per_day');
select t.is(concat_ws('/', t.save('ana', 'v_close', 'Close001'), t.err('ana', $$select public.block_user(t.id('esha'))$$)), '54000/54000', 'past the limit a new one is refused');
select t.is(concat_ws('/', t.err('ana', $$select public.block_user(t.id('bala'))$$)), '54000', 'whoever it is');
select t.is(t.err('ana', $$update public.visits set deleted_at = now() where id = t.id('v_ana')$$), null, 'but a visit can always be taken back');
update private.limits set value = 3000 where name = 'visits_per_day';
update private.limits set value = 200 where name = 'blocks_per_day';
select t.is(t.save('ana', 'v_ana', 'First002', again => true), null, 'and shared again');
select t.age('v_ana', interval '3 hours');
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_ana'), auth.uid())$$) is null and t.used('bala', 'reactions') = 1, true, 'a paw counts');
update private.limits set value = 1 where name = 'reactions_per_day';
select t.is(concat_ws('/', coalesce(t.err('bala', $$delete from public.reactions where visit_id = t.id('v_ana')$$), 'back'), t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_ana'), auth.uid())$$)),
  'back/54000', 'taken back it can''t be given for ever');

-- A plan moved, answered and asked for again and again.
delete from public.plans;
create function t.plan(days integer, variadic people text[]) returns text language sql as $$
  select t.err('ana', format('select public.save_plan(%L, now() + interval ''%s days'', %L, array(select t.id(x) from unnest(%L::text[]) x))',
    t.id('plan'), days, jsonb_build_array(jsonb_build_object('id', t.id('opt'), 'place_id', t.id('p'))), people));
$$;
grant execute on all functions in schema t to public;
select t.is(concat_ws('/', t.plan(2, 'bala', 'dev'), t.used('ana', 'plan_notices')), '1', 'asking friends counts once, however many');
select t.is(concat_ws('/', t.plan(2, 'bala', 'dev'), t.used('ana', 'plan_notices')), '1', 'the same plan again doesn''t');
select t.is(concat_ws('/', t.plan(3, 'bala', 'dev'), t.used('ana', 'plan_notices')), '2', 'another time does');
select t.is(concat_ws('/', t.plan(3, 'dev'), t.plan(3, 'bala', 'dev'), t.used('ana', 'plan_notices')), '3', 'and so does taking somebody out and asking them again');
select t.is(concat_ws('/', t.err('bala', $$select public.answer_plan(t.id('plan'), 'in', '{}')$$), t.err('bala', $$select public.answer_plan(t.id('plan'), 'in', array[t.id('opt')])$$), t.err('bala', $$select public.answer_plan(t.id('plan'), 'out', '{}')$$), t.used('bala', 'plan_notices')),
  '2', 'in and out count, a vote doesn''t');
update private.limits set value = 3 where name = 'plan_notices_per_day';
select t.is(concat_ws('/', t.plan(4, 'bala', 'dev'), coalesce(t.err('bala', $$select public.answer_plan(t.id('plan'), 'in', '{}')$$), 'said'), t.err('bala', $$select public.answer_plan(t.id('plan'), 'out', '{}')$$)), '54000/said/54000', 'and there is an end to it');
select t.is(t.err('ana', $$select public.cancel_plan(t.id('plan'))$$), null, 'but a plan can be called off');
update private.limits set value = 60 where name = 'plan_notices_per_day';

-- ---------------------------------------------------------------------------
-- F. Sync
-- ---------------------------------------------------------------------------
-- Another picture. dev has read the first; esha becomes a friend afterwards.
select t.is(t.rows('dev', $$select 1 from public.visits where id = t.id('v_ana')$$) || t.gone('dev', 'v_ana'), '10', 'dev reads the visit');
select t.is(t.save('ana', 'v_ana', 'Retake01'), null, 'ana takes the picture again');
select t.is(t.rows('dev', $$select 1 from public.visits where id = t.id('v_ana')$$) || t.gone('dev', 'v_ana'), '01', 'his phone is told to drop the old one, and gets no new one');
insert into public.friendships (user_a, user_b, requested_by, status) values (least(t.id('ana'), t.id('esha')), greatest(t.id('ana'), t.id('esha')), t.id('ana'), 'accepted');
select t.is(t.gone('esha', 'v_ana') || t.gone('chitra', 'v_ana') || t.gone('ana', 'v_ana'), '010', 'who came later never hears that there was one');
select t.settle();
select t.keep('waiting', t.value('dev', 'select public.changes_since()'));
select t.is(t.names(t.kept('waiting'), 'visits') || '|' || t.names(t.kept('waiting'), 'tombstones'), '|v_ana', 'that is what his phone reads');
select t.turn_visible('v_ana');
select t.settle();
select t.keep('later', t.value('dev', format('select public.changes_since(%L)', t.kept('waiting') -> 'next_cursor')));
select t.is(t.names(t.kept('later'), 'visits') || '|' || t.names(t.kept('later'), 'tombstones') || '|' || (t.kept('later') -> 'visits' -> 0 ->> 'photo_path' like '%Retake01.jpg'), 'v_ana||true', 'two hours later the visit is back by itself, with the new one');
-- For close friends: who isn't on the list hears nothing.
select t.is(concat_ws('/', t.err('ana', $$select public.set_close_friend(t.id('dev'), true)$$), t.save('ana', 'v_close', 'Close001', audience => 'close')), '', 'a visit for close friends');
update public.close_friends set added_at = now() - interval '5 days';
select t.age('v_close', interval '3 hours');
select t.is(t.save('ana', 'v_close', 'Close002', audience => 'close'), null, 'its picture is taken again too');
select t.is(t.gone('dev', 'v_close') || t.gone('bala', 'v_close'), '10', 'dev is told, and bala isn''t told that it exists');

-- A clock that runs ahead.
select t.is(t.save('ana', 'v_ahead', 'Ahead001', now() + interval '10 minutes'), null, 'a phone ten minutes ahead is believed that it was now');
select t.is((select visited_at <= now() and visible_at >= now() + interval '2 hours' from public.visits where id = t.id('v_ahead')), true, 'by the server''s clock, and the two hours are whole');
select t.is(t.save('ana', 'v_ahead', 'Ahead001', now() + interval '2 days'), '23514', 'two days ahead is no visit');

-- An own place that is of another kind, and a little further on.
select t.keep('before', t.value('dev', 'select public.changes_since()'));
select t.is(t.value('ana', $$select public.upsert_place('manual', null, 'paati''s mess', 12.9503, 77.61, null, 'restaurant')$$)::uuid, t.id('p'), 'the same place');
select t.is((select concat_ws('|', name, lat, lng, city, category) from public.places where id = t.id('p')), 'Paati''s Mess|12.9503|77.61|bengaluru|restaurant', 'is a restaurant now, thirty metres on, and still in its city');
select t.settle();
select t.keep('after', t.value('dev', format('select public.changes_since(%L)', t.kept('before') -> 'next_cursor')));
select t.is((select string_agg(p ->> 'category', ',') from jsonb_array_elements(t.kept('after') -> 'places') p) || '|' || t.names(t.kept('after'), 'visits'), 'restaurant|v_ana', 'which reaches a friend');
create temporary table touched as select updated_at from public.visits where id = t.id('v_ana');
select t.is(t.value('ana', $$select public.upsert_place('manual', null, 'Paati''s Mess', 12.9503, 77.61, 'bengaluru', 'restaurant')$$)::uuid, t.id('p'), 'sent again as it is');
select t.is((select v.updated_at = x.updated_at from public.visits v, touched x where v.id = t.id('v_ana')), true, 'nothing moves');

-- ---------------------------------------------------------------------------
-- G. A friend removed by mistake
-- ---------------------------------------------------------------------------
insert into private.friend_asks (requester, asked) values (t.id('ana'), t.id('dev')), (t.id('dev'), t.id('ana'));
select t.is(t.value('ana', $$select public.remove_friend(t.id('dev'))$$), 'true', 'ana removes dev');
select t.is(t.err('dev', $$select public.request_friend(t.id('ana'))$$), '54000', 'he can''t simply ask her again');
select t.is(t.value('ana', $$select public.request_friend(t.id('dev'))$$), 'pending', 'and she can, at once');

-- ---------------------------------------------------------------------------
-- B. What a deleted account leaves
-- ---------------------------------------------------------------------------
select t.is(t.err('bala', $$update public.profiles set handle = 'bala_now' where id = auth.uid()$$), null, 'bala changes his handle');
select t.is(t.err('bala', $$select public.report('profile', t.id('chitra'), 'His words')$$), null, 'and reports somebody');
update public.reports set evidence = 'Written to bala' where reporter = t.id('bala');
insert into private.removed_lines (line_id, kind, author_id, reader_id, text, written_at) values
  (gen_random_uuid(), 'note', t.id('bala'), t.id('ana'), 'x', now()), (gen_random_uuid(), 'note', t.id('ana'), t.id('bala'), 'y', now());
insert into public.left_notes (id, author_id, reader_id, place_id, text, opened_at) values (t.id('n3'), t.id('ana'), t.id('bala'), t.id('p'), 'z', now());
select private.suspend(t.id('bala'), 'Made up');
delete from public.profiles where id = t.id('bala');
delete from auth.users where id = t.id('bala');
select t.is((select string_agg(handle, ',' order by handle) from private.retired_handles), 'bala_care,bala_now', 'a suspended person who deletes the account leaves the handles');
select t.is(
  (select string_agg(a.attname, ',' order by a.attnum) from pg_attribute a where a.attrelid = 'private.retired_handles'::regclass and a.attnum > 0 and not a.attisdropped),
  'handle,released_at', 'with a date and nothing that says whose they were');
select t.is((select count(*) from private.removed_lines) + (select count(*) from private.suspended) + (select count(*) from private.old_handles) + (select count(*) from public.reports where evidence like '%bala%' or reporter = t.id('bala')),
  0::bigint, 'no line, no suspension, and no words in a report they made');
select t.is(concat_ws('/', t.value('esha', $$select public.handle_status('bala_now')$$), t.value('esha', $$select public.handle_status('Bala_Care')$$),
  t.err('nobody', $$insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at) values (auth.uid(), 'bala_now', 'N', now(), now())$$),
  t.err('esha', $$update public.profiles set handle = 'bala_care' where id = auth.uid()$$)),
  'taken/taken/23505/23505', 'nobody can step into either');
select t.is(t.rows('esha', $$select 1 from public.invited_profile('bala_now')$$), 0::bigint, 'and an old invitation opens nobody');
update private.retired_handles set released_at = now() - interval '91 days';
select t.is(t.value('esha', $$select public.handle_status('bala_now')$$), 'free', 'after ninety days they are free');
select t.clean();
select t.is((select count(*) from private.retired_handles), 0::bigint, 'and forgotten');
-- Deleted in one step, as from the dashboard.
delete from auth.users where id = t.id('dev');
select t.is((select string_agg(handle, ',') from private.retired_handles), 'dev_care', 'the same when the account goes in one step');

-- ---------------------------------------------------------------------------
-- Every function that acts with the owner's rights
-- ---------------------------------------------------------------------------
select t.is(
  (select string_agg(p.oid::regprocedure::text, ', ') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosecdef and not coalesce(p.proconfig, '{}') @> array['search_path=""']),
  null, 'has an empty search_path');
select t.is(
  (select string_agg(p.proname, ', ' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'private' and has_function_privilege('authenticated', p.oid, 'execute')),
  'blocked_between, can_read_object, can_see, cap, cards_for, feed_page, forget_ask, friend_tombstones, hold_own_visit, is_evidence, is_suspended, my_close_friends, my_friends, my_visit_states, '
    || 'place_has_readable_visit, place_usable, stored_objects, valid_moment_path, visit_readable', 'and of the inner ones a phone reaches only these');

select t.finish();
rollback;
