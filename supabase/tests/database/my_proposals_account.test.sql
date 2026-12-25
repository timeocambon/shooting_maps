-- « Mes propositions » du compte (migration 20261225100000_propositions_du_compte.sql).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(7);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a1000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'Rider-A@Example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a1000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rider-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a1000003-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'non-confirme@example.com', '', null, '{}'::jsonb, '{}'::jsonb, now(), now());

-- Depuis 20261225150000 : rattachement par owner_user_id uniquement.
select set_config('spotride.proposal_owner_claim', 'on', true);
insert into public.proposals (id, tracking_id, payload, contributor_email, state, email_verified_at, submitted_at, owner_user_id)
values
  ('e1000001-0000-4000-8000-000000000001', 'SPT-COMPTE0001', '{"name":"Belvédère"}'::jsonb, 'rider-a@example.com', 'submitted', now(), now() - interval '2 hours', 'a1000001-0000-4000-8000-000000000001'),
  ('e1000002-0000-4000-8000-000000000002', 'SPT-COMPTE0002', '{"name":"Quai"}'::jsonb, 'RIDER-A@example.com ', 'changes_requested', now(), now() - interval '1 hour', 'a1000001-0000-4000-8000-000000000001'),
  ('e1000003-0000-4000-8000-000000000003', 'SPT-COMPTE0003', '{"name":"Même adresse, sans compte"}'::jsonb, 'rider-a@example.com', 'submitted', now(), now(), null),
  ('e1000004-0000-4000-8000-000000000004', 'SPT-COMPTE0004', '{"name":"Autre"}'::jsonb, 'rider-b@example.com', 'submitted', now(), now(), 'a1000002-0000-4000-8000-000000000002'),
  ('e1000005-0000-4000-8000-000000000005', 'SPT-COMPTE0005', '{"name":"Non confirmé"}'::jsonb, 'non-confirme@example.com', 'submitted', now(), now(), null);
select set_config('spotride.proposal_owner_claim', 'off', true);

select set_config('request.jwt.claims', '{"sub":"a1000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals(20)), 2, 'Compte A : ses deux propositions rattachées');
select is((select tracking_id from public.list_my_proposals(20) limit 1), 'SPT-COMPTE0002', 'Plus récente d''abord');
select is((select count(*)::int from public.list_my_proposals(20) where tracking_id = 'SPT-COMPTE0003'), 0, 'Même adresse sans rattachement durable : non listée');
select is((select count(*)::int from public.list_my_proposals(20) where tracking_id = 'SPT-COMPTE0004'), 0, 'Proposition d''un autre compte : jamais listée');
reset role;

select set_config('request.jwt.claims', '{"sub":"a1000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals(20)), 0, 'Proposition sans propriétaire : aucun rattachement par adresse');
reset role;

select set_config('request.jwt.claims', '{"sub":"a1000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"recovery","timestamp":1}]}', true);
set local role authenticated;
select throws_ok($$ select * from public.list_my_proposals(20) $$, 'P0001', 'not_authenticated', 'Session de récupération refusée');
reset role;

select ok(
  not has_function_privilege('anon', 'public.list_my_proposals(integer)', 'execute'),
  'Jamais accessible sans compte'
);

select * from finish();
rollback;
