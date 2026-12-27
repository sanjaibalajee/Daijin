-- Not being found by search, and the words that hurt, by trying things as each
-- person. Above all: whoever switched the search off is found by nobody new,
-- and still opens for those they gave their code to.
--
-- Plain SQL that prints TAP, as rules_test.sql. Everything is rolled back.

\set ON_ERROR_STOP 1
begin;

\ir kit.psql

insert into t.ids (name, id) values
  ('ana',    '11111111-1111-4111-8111-1111111111d1'),  -- not to be found
  ('bala',   '22222222-2222-4222-8222-2222222222d2'),  -- her friend
  ('chitra', '33333333-3333-4333-8333-3333333333d3'),  -- asked her
  ('esha',   '55555555-5555-4555-8555-5555555555d5'),  -- stranger
  ('v_ana',  'aaaaaaaa-0000-4000-8000-0000000000d1');
insert into auth.users (id) select id from t.ids where name in ('ana', 'bala', 'chitra', 'esha');
insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at)
select id, name || '_safe', initcap(name), now(), now() from t.ids where name in ('ana', 'bala', 'chitra', 'esha');
insert into public.friendships (user_a, user_b, requested_by, status)
select least(t.id('ana'), t.id(w)), greatest(t.id('ana'), t.id(w)), t.id(w), s
from (values ('bala', 'accepted'), ('chitra', 'pending')) x (w, s);

create function t.found(who text) returns bigint language sql as $$
  select t.rows(who, $q$select id from public.find_profiles('ana_s')$q$);
$$;
create function t.opened(who text, handle text default 'ana_safe') returns bigint language sql as $$
  select t.rows(who, format('select id from public.invited_profile(%L)', handle));
$$;
grant execute on all functions in schema t to public;

-- ---------------------------------------------------------------------------
-- Found by search
-- ---------------------------------------------------------------------------
select t.is(t.value('ana', 'select findable from public.profiles where id = auth.uid()'), 'true', 'everyone is found by search to begin with');
select t.is(t.found('esha'), 1::bigint, 'a stranger finds ana');
select t.is(t.changed('ana', 'update public.profiles set findable = false where id = auth.uid()'), 1::bigint, 'ana switches it off');
select t.is(concat_ws('/', t.found('esha'), t.found('bala'), t.found('chitra')), '0/1/1', 'a stranger no longer finds her; a friend and whoever asked her do');
select t.is(
  concat_ws('/', t.opened('esha'), t.opened('esha', ' ANA_Safe '), t.opened('bala')), '1/1/1', 'her code opens her card for anyone');
select t.is(
  concat_ws('/', t.opened('esha', 'ana_saf'), t.opened('esha', 'ana%'), t.opened('esha', ''), t.opened('ana')), '0/0/0/0',
  'only the whole handle does, and not one''s own');
select t.is(
  t.value('esha', $$select string_agg(k, ',' order by k) from public.invited_profile('ana_safe') p, jsonb_object_keys(to_jsonb(p)) k$$),
  'about,avatar_path,display_name,handle,id', 'and it says no more than a search, not even that the search is off');
select t.is(t.err('esha', $$select public.request_friend(t.id('ana'))$$), null, 'whoever opened it can ask her');
select t.is(t.found('esha'), 1::bigint, 'and finds her from then on');
select t.is(
  concat_ws('/', t.changed('bala', $$update public.profiles set findable = true where id = t.id('ana')$$),
    t.err('ana', $$update public.profiles set findable = null where id = auth.uid()$$)),
  '0/23502', 'nobody else can switch it, and it is on or off');
select t.is(
  concat_ws('/', t.err('anon', $$select * from public.invited_profile('ana_safe')$$), t.err('anon', $$select * from public.find_profiles('ana')$$)),
  '42501/42501', 'nothing is looked up without a session');

select t.is(t.err('ana', $$select public.block_user(t.id('esha'))$$), null, 'ana blocks esha');
select t.is(concat_ws('/', t.found('esha'), t.opened('esha')), '0/0', 'and is there for her in no way');

update private.limits set value = 0 where name = 'profile_searches_per_day';
select t.is(t.err('chitra', $$select * from public.invited_profile('ana_safe')$$), '54000', 'trying handles one by one runs into the day''s searches');
update private.limits set value = 100 where name = 'profile_searches_per_day';

select private.suspend(t.id('ana'), 'Made up');
select t.is(
  concat_ws('/', coalesce(t.err('ana', 'update public.profiles set findable = true where id = auth.uid()'), 'done'), t.opened('bala')),
  '42501/0', 'someone suspended changes nothing, and no code opens them');

-- ---------------------------------------------------------------------------
-- Words
-- ---------------------------------------------------------------------------
select t.is(
  (select string_agg(w || ' as ' || u, ', ') from unnest(array[
      'what the fuck', 'FUCK!', 'fuuuuck', U&'f\200Bu\00ADck', 'fück', U&'fu\0441k', U&'F\03C5CK', U&'\FF46\FF55\FF43\FF4B', '5lut', 'b1tch', 'a$$hole',
      'chutiya', 'CHUTIYAAA', 'chut1y4', 'bh3nch0d', 'madarch0d!!', 'thevdiya', 'sulemaga', 'lanja', 'thayoli', 'niggger', 'fuck_you', 'gandu99'
    ]) w, unnest(array['handle', 'name', 'text']) u
   where not private.has_banned_word(w, u)),
  null, 'abuse is found as a word of its own, however it is dressed up');
select t.is(
  (select string_agg(w || ' as ' || u, ', ') from unnest(array[
      'Assam', 'Dikshit', 'cockles', 'Pho Phuc', 'Chutney', 'Shital', 'Scunthorpe', 'Niger', 'Chutia', 'Poori masala', 'Table 455', 'Kutti story',
      'Lauda', 'Sunni', 'Maine Coon', 'Gandhi Nagar', 'Basundi', 'Pundit', 'Mudda phulka', 'Therapist', 'Kaffir lime', 'Wankhede', 'Mirchi 100!',
      U&'\041C\0430\043C\0430', ''
    ]) w, unnest(array['name', 'text']) u
   where private.has_banned_word(w, u)),
  null, 'names, towns and dishes that hold such a word, or nearly are one, go through');
select t.is(
  (select string_agg(w.word, ', ') from private.banned_words w where w.kind = 'whole' and not private.has_banned_word('so ' || w.word || ', really', 'text')),
  null, 'every word of the list is found');
select t.is(
  (select string_agg(p.name, ', ') from public.places p where p.provider = 'seed' and private.has_banned_word(p.name, 'text')),
  null, 'no starter place is refused');
select t.is(private.has_banned_word(U&'D\0430ijin team', 'name'), true, 'nor does a letter of another alphabet let somebody pass for Daijin');

-- Everywhere a person writes.
select t.is(
  concat_ws('/',
    t.err('bala', $$update public.profiles set display_name = 'Chutiya' where id = auth.uid()$$),
    t.err('bala', $$update public.profiles set handle = 'gandu_22' where id = auth.uid()$$),
    t.err('bala', $$update public.profiles set about = 'b1tch' where id = auth.uid()$$),
    t.err('bala', $$select public.upsert_place('manual', null, 'Fuck Cafe', 12.95, 77.61)$$)),
  '23514/23514/23514/23514', 'in a name, a handle, a line about oneself and the name of a place');
insert into t.ids select 'p_bala', t.value('bala', $$select public.upsert_place('manual', null, 'Shital Snacks, Assam', 12.95, 77.61)$$)::uuid;
create function t.note(words text) returns text language sql as $$
  select t.err('bala', format('select public.save_visit(%L::jsonb, ''friends'')', jsonb_build_object(
    'id', t.id('v_ana'), 'place_id', t.id('p_bala'), 'visited_at', now() - interval '3 days', 'note', words,
    'photo_path', t.path('bala', 'v_ana', 'Photo001.jpg'), 'thumb_path', t.path('bala', 'v_ana', 'Photo001-t.jpg')
  )));
$$;
select t.is(concat_ws('/', t.note('lanja'), coalesce(t.note('Cockles and chutney'), 'done')), '23514/done', 'and in a note, where a dish is a dish');

-- ---------------------------------------------------------------------------
-- Nobody gets at the list or the functions behind it
-- ---------------------------------------------------------------------------
select t.is(
  concat_ws('/', t.rows('bala', 'select 1 from private.banned_words'), t.err('bala', $$select private.plain_text('a')$$),
    t.err('bala', $$select private.has_whole_word('a')$$), t.err('bala', $$select private.squeeze('a')$$)),
  '-1/42501/42501/42501', 'the words and how they are looked for stay on the server');

select t.finish();
rollback;
