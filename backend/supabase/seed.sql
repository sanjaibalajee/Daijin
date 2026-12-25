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

insert into public.places (id, provider, provider_place_id, name, lat, lng, city, category, created_by) values
  ('b0000000-0000-4000-8000-000000000001', 'seed', 'demo-chennai-001',
   'Filter Kaapi Corner', 13.0500, 80.2500, 'chennai', 'cafe', null),
  ('b0000000-0000-4000-8000-000000000002', 'seed', 'demo-bengaluru-001',
   'Dosa Junction', 12.9700, 77.6000, 'bengaluru', 'restaurant', null),
  ('b0000000-0000-4000-8000-000000000003', 'manual', null,
   'Terrace Table', 13.0600, 80.2400, 'chennai', null, 'a0000000-0000-4000-8000-000000000001')
on conflict (id) do nothing;

-- One visit friends can already see, one still inside its two hours, one at a
-- manual place.
insert into public.visits (id, user_id, place_id, visited_at, note) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
   'b0000000-0000-4000-8000-000000000001', now() - interval '1 day', 'Filter coffee and a bun'),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000001',
   'b0000000-0000-4000-8000-000000000003', now() - interval '20 minutes', 'Lemon tea'),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000002',
   'b0000000-0000-4000-8000-000000000002', now() - interval '3 days', 'Ghee roast')
on conflict (id) do nothing;

insert into public.reactions (visit_id, user_id) values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002')
on conflict (visit_id, user_id) do nothing;

insert into public.saved_places (user_id, place_id, note) values
  ('a0000000-0000-4000-8000-000000000004', 'b0000000-0000-4000-8000-000000000002', 'Try the podi dosa')
on conflict (user_id, place_id) do nothing;
