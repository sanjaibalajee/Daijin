-- Made-up people and visits for local trials (`supabase db reset`, or
-- tests/local/run.sh). Never real names, places or photos. Nothing here is a
-- sign-in: these rows exist so the SQL editor has something to look at.
--
-- Runs as the database owner, so the row rules do not apply; the triggers do
-- (visible_at, updated_at, the word list).

insert into auth.users (id, email) values
  ('a0000000-0000-4000-8000-000000000001', 'meenal@example.test'),
  ('a0000000-0000-4000-8000-000000000002', 'tarun@example.test'),
  ('a0000000-0000-4000-8000-000000000003', 'ishita@example.test'),
  ('a0000000-0000-4000-8000-000000000004', 'kabir@example.test')
on conflict (id) do nothing;

insert into public.profiles (id, handle, display_name, adult_confirmed_at, consent_at) values
  ('a0000000-0000-4000-8000-000000000001', 'meenal', 'Meenal', now(), now()),
  ('a0000000-0000-4000-8000-000000000002', 'tarun_r', 'Tarun', now(), now()),
  ('a0000000-0000-4000-8000-000000000003', 'ishita', 'Ishita', now(), now()),
  ('a0000000-0000-4000-8000-000000000004', 'kabir', 'Kabir', now(), now())
on conflict (id) do nothing;

-- Meenal and Tarun are friends. Ishita has asked Meenal. Kabir knows nobody.
insert into public.friendships (user_a, user_b, requested_by, status) values
  ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002',
   'a0000000-0000-4000-8000-000000000002', 'accepted'),
  ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000003',
   'a0000000-0000-4000-8000-000000000003', 'pending')
on conflict (user_a, user_b) do nothing;

-- The two starter places, the way the real catalogue is loaded (see
-- load_seed_places.sh), and one place of Meenal's own.
select public.load_seed_places('{"city":"chennai","places":[
  {"id":"demo-chennai-001","name":"Filter Kaapi Corner","category":"cafe","lat":13.0500,"lon":80.2500}]}'::jsonb);
select public.load_seed_places('{"city":"bengaluru","places":[
  {"id":"demo-bengaluru-001","name":"Dosa Junction","category":"restaurant","lat":12.9700,"lon":77.6000}]}'::jsonb);

insert into public.places (id, provider, provider_place_id, name, lat, lng, city, category, created_by) values
  ('b0000000-0000-4000-8000-000000000003', 'manual', null,
   'Terrace Table', 13.0600, 80.2400, 'chennai', null, 'a0000000-0000-4000-8000-000000000001')
on conflict (id) do nothing;

-- One visit friends can already see, one still inside its two hours, one at a
-- manual place. The two hours count from when the server first had a visit, so
-- the old ones are written as if they had arrived when they happened.
insert into public.visits (id, user_id, place_id, visited_at, note, created_at, photo_changed_at)
select v.id, v.user_id, p.id, now() - v.ago, v.note, now() - v.ago, now() - v.ago
from (values
  ('c0000000-0000-4000-8000-000000000001'::uuid, 'a0000000-0000-4000-8000-000000000001'::uuid,
   'seed', 'demo-chennai-001', interval '1 day', 'Filter coffee and a bun'),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001',
   'manual', null, interval '20 minutes', 'Lemon tea'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000002',
   'seed', 'demo-bengaluru-001', interval '3 days', 'Ghee roast')
) v (id, user_id, provider, provider_place_id, ago, note)
join public.places p
  on p.provider = v.provider
 and p.provider_place_id is not distinct from v.provider_place_id
 and (v.provider <> 'manual' or p.id = 'b0000000-0000-4000-8000-000000000003')
on conflict (id) do nothing;

insert into public.reactions (visit_id, user_id) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002')
on conflict (visit_id, user_id, kind) do nothing;

insert into public.saved_places (user_id, place_id, note)
select 'a0000000-0000-4000-8000-000000000004', p.id, 'Try the podi dosa'
from public.places p
where p.provider = 'seed' and p.provider_place_id = 'demo-bengaluru-001'
on conflict (user_id, place_id) do nothing;
