-- What the outbox holds, when it is told, and to whom.
--
-- Plain SQL that prints TAP, as rules_test.sql. Everything is rolled back.

\set ON_ERROR_STOP 1
begin;

\ir kit.psql

insert into t.ids (name, id) values
  ('ana',   '11111111-1111-4111-8111-1111111111e1'), ('bala', '22222222-2222-4222-8222-2222222222e2'),
  ('chitra','33333333-3333-4333-8333-3333333333e3'), ('dev',  '44444444-4444-4444-8444-4444444444e4'),
  ('esha',  '55555555-5555-4555-8555-5555555555e5'),
  ('v_ana', 'aaaaaaaa-0000-4000-8000-0000000000e1'), ('v_close', 'aaaaaaaa-0000-4000-8000-0000000000e2'),
  ('v_past', 'aaaaaaaa-0000-4000-8000-0000000000e3'), ('v_gone', 'aaaaaaaa-0000-4000-8000-0000000000e4'),
  ('plan',  'cccccccc-0000-4000-8000-0000000000e1'), ('opt',  'cccccccc-0000-4000-8000-0000000000e2'),
  ('note',  'dddddddd-0000-4000-8000-0000000000e1'), ('note2', 'dddddddd-0000-4000-8000-0000000000e2'),
  ('r1',    'eeeeeeee-0000-4000-8000-0000000000e1'), ('r2',   'eeeeeeee-0000-4000-8000-0000000000e2');
insert into auth.users (id) select id from t.ids where name in ('ana', 'bala', 'chitra', 'dev', 'esha');
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
select id, name || '_push', initcap(name) || ' K', now(), now() from t.ids where name in ('ana', 'bala', 'chitra', 'dev', 'esha');
insert into t.ids select 'p_push', t.value('ana', $$select public.upsert_place('manual', null, 'Loud Kitchen', 12.95, 77.61)$$)::uuid;

create function t.phone(who text, token text) returns text language sql as $$
  select t.err(who, format($q$insert into public.push_tokens (user_id, device_id, apns_token, environment) values (auth.uid(), 'PHONE-%1$s', repeat('%2$s', 32), 'production')
    on conflict (user_id, device_id) do update set apns_token = excluded.apns_token$q$, upper(who), token));
$$;
-- Ten minutes go by for everything that waits.
create function t.later() returns text language sql as $$
  update private.push_outbox set due_at = due_at - interval '11 minutes', claimed_at = claimed_at - interval '11 minutes' where sent_at is null;
  select '# later';
$$;
-- And two hours for notes and thanks.
create function t.notes_later() returns text language sql as $$
  update public.left_notes set created_at = created_at - interval '2 hours', thanked_at = thanked_at - interval '2 hours';
  update private.push_outbox set due_at = due_at - interval '2 hours' where sent_at is null and kind in ('note', 'note_thanked');
  select '# two hours for notes';
$$;
create function t.claim() returns text language sql as $$ select t.keep('claim', t.value('service', 'select public.claim_pushes()')); $$;
-- "kind:names:people:count to PHONE" for all that was claimed.
create function t.told() returns text language sql stable as $$
  select coalesce(string_agg(
    (e ->> 'kind') || ':' || (select string_agg(x, '+') from jsonb_array_elements_text(e -> 'names') x) || ':' || (e ->> 'people') || ':' || (e ->> 'count')
      || '>' || (select string_agg(left(x ->> 'token', 2), '+') from jsonb_array_elements(e -> 'tokens') x), ' ' order by e ->> 'kind', e -> 'tokens' -> 0 ->> 'token'), '')
  from jsonb_array_elements(t.kept('claim')) e;
$$;
create function t.about() returns text language sql stable as $$ select t.kept('claim') -> 0 ->> 'about'; $$;
create function t.sent() returns text language plpgsql as $$
begin
  perform t.err('service', format('select public.finish_pushes(%L::bigint[], null)',
    (select array_agg(i::text::bigint) from jsonb_array_elements(t.kept('claim')) e, jsonb_array_elements(e -> 'ids') i)));
  return '# sent';
end $$;
create function t.round() returns text language plpgsql as $$ begin perform t.claim(); perform t.sent(); return t.told(); end $$;
create function t.round_about() returns text language plpgsql as $$ begin perform t.round(); return t.told() || ' ' || t.about(); end $$;
grant execute on all functions in schema t to public;

select t.is(concat_ws('/', t.phone('ana', 'a1'), t.phone('bala', 'b1'), t.phone('chitra', 'c1')), '', 'three of them have a phone that listens');

-- ---------------------------------------------------------------------------
-- Choices and quiet hours
-- ---------------------------------------------------------------------------
select t.is(private.is_quiet(t.id('ana'), '2026-12-27 23:00+05:30') || '/' || private.is_quiet(t.id('ana'), '2026-12-28 07:59+05:30') || '/' || private.is_quiet(t.id('ana'), '2026-12-28 08:00+05:30'),
  'true/true/false', 'nobody is woken between ten and eight, unless they say otherwise');
select t.is(t.err('ana', $$insert into public.notice_choices (user_id, quiet_from, quiet_to, time_zone) values (auth.uid(), 780, 840, 'Europe/London')$$), null, 'ana has quiet hours of her own, in London');
select t.is(private.is_quiet(t.id('ana'), '2026-12-27 13:30+00') || '/' || private.is_quiet(t.id('ana'), '2026-12-27 14:00+00') || '/' || private.is_quiet(t.id('ana'), '2026-12-27 23:00+00'),
  'true/false/false', 'which hold by the clock there');
select t.is(
  concat_ws('/', t.err('ana', $$update public.notice_choices set time_zone = 'Mars/Base' where user_id = auth.uid()$$), t.err('ana', $$update public.notice_choices set off = '{everything}' where user_id = auth.uid()$$),
    t.err('ana', $$update public.notice_choices set quiet_from = 1440 where user_id = auth.uid()$$), t.changed('bala', $$update public.notice_choices set off = '{paws}' where user_id = t.id('ana')$$),
    t.rows('bala', 'select 1 from public.notice_choices')),
  '22023/23514/23514/0/0', 'no zone, kind or minute that isn''t one, and nobody else''s');
insert into public.notice_choices (user_id, quiet_from, quiet_to) select id, 0, 0 from t.ids where name in ('ana', 'bala', 'chitra')
on conflict (user_id) do update set quiet_from = 0, quiet_to = 0;
select t.is(private.is_quiet(t.id('ana'), now()), false, 'from and to the same is no quiet at all');

select t.is(
  concat_ws('/', t.err('ana', 'select public.claim_pushes()'), t.err('anon', 'select public.claim_pushes()'), t.err('ana', $$select public.finish_pushes(null, array[repeat('b1', 32)])$$), t.rows('ana', 'select 1 from private.push_outbox')),
  '42501/42501/42501/-1', 'the outbox is for the server alone');

-- ---------------------------------------------------------------------------
-- Friends
-- ---------------------------------------------------------------------------
select t.is(t.value('ana', $$select public.request_friend(t.id('bala'))$$), 'pending', 'ana asks bala');
select t.is(t.round(), 'request:Ana K:1:1>b1', 'he hears of it');
select t.is(t.about(), 'ask.' || t.id('ana'), 'with what his phone knows it by');
select t.is(t.round(), '', 'once');
select t.is(t.err('bala', $$select public.accept_friend(t.id('ana'))$$), null, 'he says yes');
select t.is(t.round(), 'friend:Bala K:1:1>a1', 'and only she hears of that');
select t.is(t.value('ana', $$select public.request_friend(t.id('chitra'))$$), 'pending', 'she asks chitra');
select t.is(t.value('ana', $$select public.remove_friend(t.id('chitra'))$$), 'true', 'and takes it back');
select t.is(t.round(), '', 'which nobody is told');
insert into public.friendships (user_a, user_b, requested_by, status)
select least(t.id('ana'), t.id(w)), greatest(t.id('ana'), t.id(w)), t.id('ana'), 'accepted' from unnest(array['chitra', 'dev']) w;

-- ---------------------------------------------------------------------------
-- A new visit
-- ---------------------------------------------------------------------------
select t.is(t.err('ana', $$select public.set_close_friend(t.id('bala'), true)$$), null, 'bala is a close friend');
create function t.save(visit text, audience text, days integer default 0) returns text language sql as $$
  select t.err('ana', format('select public.save_visit(%L::jsonb, %L)', jsonb_build_object('id', t.id(visit), 'place_id', t.id('p_push'), 'visited_at', now() - make_interval(days => days), 'note', 'Secret dosa'), audience));
$$;
select t.is(concat_ws('/', t.save('v_ana', 'friends'), t.save('v_close', 'close'), t.save('v_past', 'friends', 9), t.save('v_gone', 'friends')), '', 'ana shares four visits');
select t.is(t.round(), '', 'nobody is told while they wait');
select t.is(t.err('ana', $$update public.visits set deleted_at = now() where id = t.id('v_gone')$$), null, 'one is deleted meanwhile');
select t.turn_visible('v_close');
select t.is(t.round(), 'visit:Ana K:1:1>b1', 'when the one for close friends is there, only bala is told');
select t.turn_visible('v_ana');
select t.age('v_past', interval '3 hours');
select t.claim();
select t.is(t.told(), 'visit:Ana K:1:1>b1 visit:Ana K:1:1>c1', 'the other goes to both, and one from nine days ago to nobody');
select t.is(t.kept('claim')::text ~* '(dosa|kitchen|photo|lat|12\.9)', false, 'with no word of it and no place');
select t.is(
  (select string_agg(distinct k, ',' order by k) from jsonb_array_elements(t.kept('claim')) e, jsonb_object_keys(e) k), 'about,count,ids,kind,names,people,tokens', 'nothing but who, what kind and where to send it');
select t.sent();
select t.is(t.round(), '', 'and never again');
select t.is(t.err('ana', $$select public.set_close_friend(t.id('chitra'), true)$$), null, 'chitra becomes a close friend');
select t.is(t.round(), '', 'which tells her nothing, though an older visit has come');

-- ---------------------------------------------------------------------------
-- Paws and wants wait for each other
-- ---------------------------------------------------------------------------
select t.is(t.err(w, $$insert into public.reactions (visit_id, user_id) values (t.id('v_ana'), auth.uid())$$), null, w || ' leaves a paw') from unnest(array['bala', 'chitra', 'dev']) w;
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id, kind) values (t.id('v_ana'), auth.uid(), 'want')$$), null, 'and bala wants to go');
select t.is(t.err('dev', $$delete from public.reactions where visit_id = t.id('v_ana')$$), null, 'dev takes his back');
select t.is(t.round(), '', 'nothing is told for ten minutes');
select t.later();
select t.is(t.err('chitra', $$insert into public.reactions (visit_id, user_id) values (t.id('v_close'), auth.uid())$$), null, 'chitra leaves another one just now');
select t.is(t.round(), 'paw:Bala K+Chitra K:2:3>a1 want:Bala K:1:1>a1', 'then all paws are one notice, the newest among them, and without the one taken back');
select t.is(t.err('bala', $$delete from public.reactions where visit_id = t.id('v_ana') and kind = 'paw'$$), null, 'bala takes his back');
select t.is(t.err('bala', $$insert into public.reactions (visit_id, user_id) values (t.id('v_ana'), auth.uid())$$), null, 'and gives it again');
select t.later();
select t.is(t.round(), '', 'that is not told twice');

-- ---------------------------------------------------------------------------
-- Plans, notes and replies
-- ---------------------------------------------------------------------------
create function t.plan(days integer) returns text language sql as $$
  select t.err('ana', format('select public.save_plan(t.id(''plan''), now() + interval ''%s days'', %L, array[t.id(''bala''), t.id(''chitra'')])', days, jsonb_build_array(jsonb_build_object('id', t.id('opt'), 'place_id', t.id('p_push')))));
$$;
select t.is(t.plan(2), null, 'ana makes a plan');
select t.is(t.round(), 'plan_asked:Ana K:1:1>b1 plan_asked:Ana K:1:1>c1', 'both are asked');
select t.is(t.about(), 'plan.asked.' || t.id('plan'), 'by a name the phone knows');
select t.is(t.err('bala', $$select public.answer_plan(t.id('plan'), 'in', '{}')$$), null, 'bala is in');
select t.is(t.round_about(), 'plan_in:Bala K:1:1>a1 plan.answer.' || t.id('plan') || '.' || t.id('bala') || '.in', 'ana hears it');
-- The clock stands still in here, and a plan asked again is known by its time.
update public.plan_people set asked_at = asked_at - interval '1 hour' where plan_id = t.id('plan');
select t.is(t.plan(3), null, 'she moves it a day');
select t.is(t.round(), 'plan_asked:Ana K:1:1>b1 plan_asked:Ana K:1:1>c1', 'which asks both again');
select t.is(t.err('ana', $$select public.settle_plan(t.id('plan'), t.id('opt'))$$), null, 'she settles it');
select t.is(t.round(), 'plan_settled:Ana K:1:1>b1 plan_settled:Ana K:1:1>c1', 'and they hear that');
select t.is(t.err('ana', $$select public.cancel_plan(t.id('plan'))$$), null, 'she calls it off');
select t.is(t.round(), 'plan_cancelled:Ana K:1:1>b1 plan_cancelled:Ana K:1:1>c1', 'and that');

select t.is(t.err('ana', $$select public.leave_note(t.id('note'), t.id('bala'), t.id('p_push'), 'Try the podi')$$), null, 'ana leaves a note');
select t.is(t.round(), '', 'bala hears nothing of it for two hours');
select t.notes_later();
select t.claim();
select t.is(t.told() || (t.kept('claim')::text ~* 'podi')::text, 'note:Ana K:1:1>b1false', 'bala hears that there is one, and no word of it');
select t.sent();
select t.is(t.value('bala', $$select public.open_note(t.id('note'))$$) || coalesce(t.err('bala', $$select public.thank_note(t.id('note'))$$), ''), 'Try the podi', 'he opens it and says thanks');
select t.is(t.round(), '', 'which would say where he is now, so it waits as long');
select t.notes_later();
select t.is(t.round_about(), 'note_thanked:Bala K:1:1>a1 note.thanks.' || t.id('note'), 'which she hears');

select t.is(t.err('bala', $$select public.send_reply(t.id('r1'), t.id('v_ana'), t.id('bala'), 'Without me?')$$), null, 'bala writes about a visit');
select t.is(t.round_about(), 'reply:Bala K:1:1>a1 reply.' || t.id('r1'), 'she hears that he did');
select t.is(t.err('ana', $$select public.send_reply(t.id('r2'), t.id('v_ana'), t.id('bala'), 'Saturday')$$), null, 'and writes back');
select t.is(t.round(), 'reply:Ana K:1:1>b1', 'so does he');

-- ---------------------------------------------------------------------------
-- What someone doesn't want to hear
-- ---------------------------------------------------------------------------
create function t.again() returns void language sql as $$
  delete from private.push_outbox;
  select private.tell(t.id('ana'), t.id('bala'), 'paw', t.id('v_ana'));
  select private.tell(t.id('ana'), t.id('chitra'), 'paw', t.id('v_close'));
  select private.tell(t.id('ana'), t.id('bala'), 'want', t.id('v_ana'));
$$;
select t.again();
select t.is(t.err('ana', $$update public.notice_choices set off = '{paws}' where user_id = auth.uid()$$), null, 'ana switches paws off');
select t.is(t.round(), 'want:Bala K:1:1>a1', 'and hears of the rest');
select t.is((select count(*) from private.push_outbox where sent_at is null), 0::bigint, 'nothing is kept for later');
update public.notice_choices set off = '{}', silent = array[t.id('bala')] where user_id = t.id('ana');
select t.again();
select t.is(t.round(), 'paw:Chitra K:1:1>a1', 'of someone she muted she hears nothing');
update public.notice_choices set off = '{paws,visits}', silent = '{}', bells = array[t.id('bala')] where user_id = t.id('ana');
select t.is(concat_ws('/', private.is_wanted(t.id('ana'), 'visit', t.id('bala')), private.is_wanted(t.id('ana'), 'visit', t.id('chitra')), private.is_wanted(t.id('ana'), 'paw', t.id('bala'))),
  't/f/f', 'a bell rings for that friend''s visits alone');
update public.notice_choices set silent = array[t.id('bala')] where user_id = t.id('ana');
select t.is(private.is_wanted(t.id('ana'), 'visit', t.id('bala')), false, 'and not while they are muted');
update public.notice_choices c set off = '{}', bells = '{}', silent = '{}',
  quiet_from = (extract(hour from now() at time zone 'Asia/Kolkata')::integer * 60 + extract(minute from now() at time zone 'Asia/Kolkata')::integer + 1430) % 1440,
  quiet_to = (extract(hour from now() at time zone 'Asia/Kolkata')::integer * 60 + extract(minute from now() at time zone 'Asia/Kolkata')::integer + 10) % 1440,
  time_zone = 'Asia/Kolkata'
where user_id = t.id('ana');
select t.again();
select t.is(t.round(), '', 'in her quiet hours nothing comes');
update public.notice_choices set quiet_from = 0, quiet_to = 0 where user_id = t.id('ana');
select t.is(t.round(), 'paw:Bala K+Chitra K:2:2>a1 want:Bala K:1:1>a1', 'and after them all of it, as one of each kind');

-- ---------------------------------------------------------------------------
-- What changed while it waited
-- ---------------------------------------------------------------------------
delete from private.push_outbox;
select private.tell(t.id('chitra'), t.id('ana'), 'visit', t.id('v_close'));
select t.is(t.err('ana', $$select public.set_close_friend(t.id('chitra'), false)$$), null, 'chitra is taken off the list before she was told of a visit');
select t.is(t.round(), '', 'so she isn''t');
select private.tell(t.id('ana'), t.id('bala'), 'paw', t.id('v_ana'));
select t.is(t.err('ana', $$select public.block_user(t.id('bala'))$$), null, 'ana blocks bala');
select t.is(t.round(), '', 'and hears nothing of him');
select private.tell(t.id('chitra'), t.id('ana'), 'visit', t.id('v_ana'));
select private.suspend(t.id('ana'), 'Made up');
select t.is(t.round(), '', 'nobody hears of someone suspended');
select private.unsuspend(t.id('ana'));

-- ---------------------------------------------------------------------------
-- How it went
-- ---------------------------------------------------------------------------
delete from private.push_outbox;
select private.tell(t.id('chitra'), t.id('ana'), 'visit', t.id('v_ana'));
select t.claim();
select t.is(t.told(), 'visit:Ana K:1:1>c1', 'one is handed over');
select t.claim();
select t.is(t.told(), '', 'and not twice while it is being sent');
select t.later();
select t.claim();
select t.is(t.told(), 'visit:Ana K:1:1>c1', 'it is tried again when nothing was heard');
update private.push_outbox set tries = 5;
select t.later();
select t.claim();
select t.is(t.told() || (select count(*) from private.push_outbox), '0', 'but not for ever');

select t.is(t.err('service', $$select public.finish_pushes(null, array[repeat('c1', 32)])$$), null, 'apple says a token is dead');
select t.is((select count(*) from public.push_tokens where user_id = t.id('chitra')), 1::bigint, 'one registered a moment ago stays');
alter table public.push_tokens disable trigger push_tokens_touch;
update public.push_tokens set updated_at = now() - interval '1 hour';
alter table public.push_tokens enable trigger push_tokens_touch;
select t.is(t.err('service', $$select public.finish_pushes(null, array[repeat('c1', 32)])$$), null, 'an older one');
select t.is((select count(*) from public.push_tokens where user_id = t.id('chitra')), 0::bigint, 'goes');
select private.tell(t.id('chitra'), t.id('ana'), 'visit', t.id('v_ana'));
select t.is(t.round(), '', 'and without a phone there is nobody to tell');
select t.is((select count(*) from private.push_outbox where reader_id = t.id('chitra')), 0::bigint, 'so nothing is kept');

select t.is(t.phone('esha', 'a1'), null, 'esha signs in on ana''s old phone');
select t.is((select string_agg(i.name, ',') from public.push_tokens p join t.ids i on i.id = p.user_id where p.apns_token = repeat('a1', 32)), 'esha', 'which from then on is hers alone');

delete from auth.users where id = t.id('ana');
select t.is((select count(*) from private.push_outbox) + (select count(*) from private.unannounced) + (select count(*) from public.notice_choices where user_id = t.id('ana')), 0::bigint, 'a deleted account leaves nothing to tell');

select t.finish();
rollback;
