-- A block and a suspension outlive a deleted account (migration
-- 20261229100000_stay_blocked.sql). Without that migration there is nothing to test.
--
-- Plain SQL that prints TAP, as rules_test.sql. Everything is rolled back.

\set ON_ERROR_STOP 1
select to_regclass('private.kept_blocks') is not null as is_built \gset
\if :is_built
\else
  \echo '1..0 # SKIP stay_blocked is left out'
  \quit
\endif
begin;

\ir kit.psql

insert into t.ids (name, id) values
  ('ana',   '11111111-1111-4111-8111-1111111111b7'), ('bala',   '22222222-2222-4222-8222-2222222222b7'),
  ('chitra','33333333-3333-4333-8333-3333333333b7'), ('dev',    '44444444-4444-4444-8444-4444444444b7'),
  ('bala2', '22222222-2222-4222-8222-2222222222b8'), ('bala3',  '22222222-2222-4222-8222-2222222222b9'),
  ('chitra2','33333333-3333-4333-8333-3333333333b8'), ('plain', '55555555-5555-4555-8555-5555555555b7');

-- Signs in with an Apple Account and makes a profile.
create function t.join(who text, apple text, provider text default 'apple') returns text language plpgsql as $$
begin
  insert into auth.users (id) values (t.id(who));
  insert into auth.identities (user_id, provider, provider_id) values (t.id(who), provider, apple);
  return t.err(who, format('insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at) values (auth.uid(), %L, %L, now(), now())', who || '_stay', initcap(left(who, 5))));
end $$;
-- As the function delete-account does it, or in one step as the dashboard does.
create function t.leave(who text, in_one_step boolean default false) returns text language plpgsql as $$
begin
  if not in_one_step then delete from public.profiles where id = t.id(who); end if;
  delete from auth.users where id = t.id(who);
  return '# ' || who || ' deletes the account';
end $$;
create function t.kept_marks() returns text language sql as $$ select (select count(*) from private.kept_suspensions) || '/' || (select count(*) from private.kept_blocks); $$;
create function t.clean() returns text language sql as $$ select '# cleaned ' || t.value('service', 'select public.purge_expired()'); $$;
grant execute on all functions in schema t to public;

select t.is(concat_ws('/', t.join('ana', 'A.ana'), t.join('bala', 'A.bala'), t.join('chitra', 'A.chitra'), t.join('dev', 'A.dev')), '', 'four people join');
select t.is(concat_ws('/', t.err('ana', $$select public.block_user(t.id('bala'))$$), t.err('dev', $$select public.block_user(t.id('bala'))$$)), '', 'two of them block bala');
select private.suspend(t.id('chitra'), 'Made up');
select t.is(t.kept_marks(), '0/0', 'nothing is kept of anybody who is there');

select t.leave('bala');
select t.leave('chitra', true);
select t.is(t.kept_marks(), '1/2', 'when they go the suspension and the blocks stay, whichever way they went');
select t.is((select string_agg(distinct mark, ',') from private.kept_blocks), encode(sha256('A.bala'::bytea), 'hex'), 'as the SHA-256 of what Apple calls them');
select t.is(
  (select string_agg(c.relname || '.' || a.attname, ',' order by c.relname, a.attnum) from pg_attribute a join pg_class c on c.oid = a.attrelid
   where c.oid in ('private.kept_suspensions'::regclass, 'private.kept_blocks'::regclass) and a.attnum > 0 and not a.attisdropped),
  'kept_blocks.mark,kept_blocks.blocker,kept_blocks.kept_at,kept_suspensions.mark,kept_suspensions.reason,kept_suspensions.kept_at', 'with no name, handle, picture or words');
select t.is(concat_ws('/', t.rows('ana', 'select 1 from private.kept_blocks'), t.rows('ana', 'select 1 from private.kept_suspensions'), t.err('ana', $$select private.apple_mark(t.id('dev'))$$)), '-1/-1/42501', 'which no phone can read');
select t.is(jsonb_array_length(t.value('ana', 'select public.export_me()')::jsonb -> 'blocks_kept_after_the_account_went'), 1, 'ana''s copy of her data says that hers is kept');

-- Back with a new account.
update private.limits set value = 1 where name = 'blocks_per_day';
select t.is(t.join('bala2', 'A.bala'), null, 'bala comes back as somebody new, also when more people blocked him than one may block in a day');
select t.is(t.kept_marks() || (select count(*) from public.blocks where blocked = t.id('bala2')), '1/02', 'both blocks are there again, and nothing is kept beside them');
select t.is(concat_ws('/', t.rows('bala2', $$select 1 from public.find_profiles('ana_stay')$$), t.rows('ana', $$select 1 from public.find_profiles('bala2')$$), t.err('bala2', $$select public.request_friend(t.id('ana'))$$)), '0/0/P0002', 'he and ana don''t find each other');
select t.is(t.value('ana', 'select handle from public.blocked_profiles()'), 'bala2_stay', 'she sees him among the blocked');
select t.is(t.err('ana', $$select public.unblock_user(t.id('bala2'))$$), null, 'and lets him go');
select t.leave('bala2');
select t.is(t.kept_marks(), '1/1', 'after which only dev''s block is kept');

select t.is(t.join('chitra2', 'A.chitra'), null, 'chitra comes back');
select t.is((select reason from private.suspended where user_id = t.id('chitra2')) || '/' || (t.value('chitra2', 'select public.changes_since()')::jsonb ->> 'suspended') || '/' || t.err('chitra2', $$select public.block_user(t.id('ana'))$$), 'Made up/true/42501', 'and is suspended as before');
select private.unsuspend(t.id('chitra2'));
select t.leave('chitra2');
select t.is(t.kept_marks(), '0/1', 'once that is lifted nothing of it is kept');

-- How long.
update private.kept_blocks set kept_at = now() - interval '364 days';
select t.clean();
select t.is(t.kept_marks(), '0/1', 'a block is kept for a year');
update private.kept_blocks set kept_at = now() - interval '1 year';
select t.is(coalesce(t.join('bala3', 'A.bala'), '') || (select count(*) from public.blocks where blocked = t.id('bala3')), '0', 'then it doesn''t come back');
select t.leave('bala3');
insert into private.kept_blocks (mark, blocker, kept_at) values (repeat('a', 64), t.id('dev'), now() - interval '1 year');
select t.clean();
select t.is(t.kept_marks(), '0/0', 'and the clean-up forgets it');
insert into private.kept_blocks (mark, blocker) values (repeat('a', 64), t.id('dev'));
select t.leave('dev');
select t.is(t.kept_marks(), '0/0', 'it goes with the account of whoever blocked');

-- Nobody else leaves anything.
select t.is(t.err('ana', 'select 1') is null and t.join('plain', 'someone@example.test', 'email') is null, true, 'somebody who didn''t come through Apple');
update private.limits set value = 200 where name = 'blocks_per_day';
select t.is(t.err('ana', $$select public.block_user(t.id('plain'))$$), null, 'is blocked');
select t.leave('plain');
select t.leave('ana', true);
select t.is(t.kept_marks(), '0/0', 'and has no mark, nor has anybody who was never blocked');

select t.finish();
rollback;
