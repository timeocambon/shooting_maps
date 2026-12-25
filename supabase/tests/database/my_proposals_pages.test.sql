-- Pagination de « Mes propositions » et changement d'adresse
-- (migrations 20261225140000 puis 20261225150000). Transaction annulée.

begin;

select plan(8);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a5000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'pages-a@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a5000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'pages-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());

-- 25 propositions rattachées à A, dont deux à la même date ; une pour B.
select set_config('spotride.proposal_owner_claim', 'on', true);
insert into public.proposals (tracking_id, payload, contributor_email, state, email_verified_at, submitted_at, owner_user_id)
select format('SPT-PAGE%s', lpad(i::text, 4, '0')), jsonb_build_object('name', format('Spot %s', i)),
  'pages-a@example.com', 'submitted', now(),
  case when i in (10, 11) then timestamptz '2026-12-01 12:00+00' else timestamptz '2026-12-01 12:00+00' + i * interval '1 hour' end,
  'a5000001-0000-4000-8000-000000000001'
from generate_series(1, 25) i;
insert into public.proposals (tracking_id, payload, contributor_email, state, email_verified_at, submitted_at, owner_user_id)
values ('SPT-PAGEB001', '{"name":"B"}'::jsonb, 'pages-b@example.com', 'submitted', now(), now(), 'a5000002-0000-4000-8000-000000000002');
select set_config('spotride.proposal_owner_claim', 'off', true);

select set_config('request.jwt.claims', '{"sub":"a5000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
create temp table page1 on commit drop as select * from public.list_my_proposals_page(20, null, null);
select is((select count(*)::int from page1), 20, 'Première page : 20');
create temp table page2 on commit drop as
  select * from public.list_my_proposals_page(20,
    (select submitted_at from page1 order by submitted_at asc, tracking_id asc limit 1),
    (select tracking_id from page1 order by submitted_at asc, tracking_id asc limit 1));
select is((select count(*)::int from page2), 5, 'Seconde page : les 5 restantes');
select is((select count(*)::int from (select tracking_id from page1 union select tracking_id from page2) t), 25, 'Aucun doublon ni oubli, même à date égale');
select is((select count(*)::int from page2 where tracking_id = 'SPT-PAGEB001'), 0, 'Jamais la proposition d''un autre compte');
select throws_ok($$ select * from public.list_my_proposals_page(20, now(), null) $$, 'P0001', 'invalid_cursor', 'Curseur incomplet refusé');
reset role;

-- Changement d'adresse en attente : rien ne change.
update auth.users set email_change = 'pages-nouvelle@example.com' where id = 'a5000001-0000-4000-8000-000000000001';
select set_config('request.jwt.claims', '{"sub":"a5000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals_page(20, null, null)), 20, 'Changement non confirmé : propositions toujours rattachées');
reset role;

-- Changement confirmé : le propriétaire garde ses propositions (rattachement durable).
update auth.users set email = 'pages-nouvelle@example.com', email_change = '' where id = 'a5000001-0000-4000-8000-000000000001';
select set_config('request.jwt.claims', '{"sub":"a5000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals_page(20, null, null)), 20, 'Nouvelle adresse : propositions toujours rattachées');
select is((select count(*)::int from public.list_my_proposals(20)), 20, 'Idem pour la première page historique');
reset role;

select * from finish();
rollback;
