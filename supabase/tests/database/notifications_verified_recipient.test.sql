-- Anciennes notifications de propositions (20261225160000) : seules les
-- notifications dont le destinataire est le propriétaire durable sont
-- lisibles, comptées, ouvrables, marquables et envoyées en push.
-- Deux comptes, dont B qui récupère l'ancienne adresse de A.
-- Transaction annulée ; données de test uniquement.

begin;

select plan(30);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a7000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'notif-a@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a7000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'notif-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a7000003-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'notif-admin@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a7000003-0000-4000-8000-000000000003', 'administrator', 'Audit notifications');

-- Propositions : une ancienne (sans propriétaire, adresse de A), une de A.
insert into public.proposals (id, tracking_id, payload, contributor_email, state, email_verified_at, submitted_at)
values ('e7000001-0000-4000-8000-000000000001', 'SPT-LEGACY0001', '{"name":"Ancienne de A"}'::jsonb, 'notif-a@example.com', 'submitted', now(), now() - interval '40 days');
select set_config('spotride.proposal_owner_claim', 'on', true);
insert into public.proposals (id, tracking_id, payload, contributor_email, state, email_verified_at, submitted_at, owner_user_id)
values ('e7000002-0000-4000-8000-000000000002', 'SPT-OWNED00001', '{"name":"Rattachée à A"}'::jsonb, 'notif-a@example.com', 'submitted', now(), now(), 'a7000001-0000-4000-8000-000000000001');
select set_config('spotride.proposal_owner_claim', 'off', true);

-- Anciennes notifications (règle par adresse, avant la correction) : A en
-- a reçu une, B une autre sur la même proposition (adresse reprise).
insert into public.user_notifications (id, user_id, kind, proposal_id, title, body, event_key, created_at)
values
  ('c7000001-0000-4000-8000-000000000001', 'a7000001-0000-4000-8000-000000000001', 'proposal_changes_requested', 'e7000001-0000-4000-8000-000000000001', 'Ancienne A', 'Ancienne notification de A.', 'legacy:a', now() - interval '10 minutes'),
  ('c7000002-0000-4000-8000-000000000002', 'a7000002-0000-4000-8000-000000000002', 'proposal_rejected', 'e7000001-0000-4000-8000-000000000001', 'Ancienne B', 'Ancienne notification de B.', 'legacy:b', now() - interval '5 minutes');

-- Nouvelle notification : décision sur la proposition de A (déclencheur).
update public.proposals set state = 'approved' where id = 'e7000002-0000-4000-8000-000000000002';
select ok(
  (select recipient_verified_at is not null from public.user_notifications where proposal_id = 'e7000002-0000-4000-8000-000000000002'),
  'Nouvelle notification : destinataire vérifié'
);
select is((select count(*)::int from public.user_notifications where recipient_verified_at is null), 2, 'Anciennes lignes conservées en base, non vérifiées');

-- Compte A ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a7000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_notifications(null, null, 50)), 1, 'A : seule sa notification vérifiée est listée');
select is((select tracking_id from public.list_my_notifications(null, null, 50)), 'SPT-OWNED00001', 'A : numéro de sa proposition');
select is((select public.count_my_unread_notifications()), 1, 'A : compteur = 1');
select is(
  (select public.count_my_unread_notifications()),
  (select count(*)::int from public.list_my_notifications(null, null, 50) where read_at is null),
  'A : compteur = notifications lisibles non lues'
);
select is((select count(*)::int from public.get_my_notification('c7000001-0000-4000-8000-000000000001')), 0, 'A : ancienne notification non ouvrable par identifiant');
select is((select public.mark_my_notification_read('c7000001-0000-4000-8000-000000000001')), false, 'A : ancienne notification non marquable');
select is((select count(*)::int from public.user_notifications), 1, 'A : lecture directe limitée aux notifications vérifiées');
select is((select count(*)::int from public.user_notifications where id = 'c7000001-0000-4000-8000-000000000001'), 0, 'A : ancienne ligne invisible en lecture directe');
select is((select public.mark_all_my_notifications_read()), 1, 'A : « tout marquer » ne touche que la notification lisible');
select is((select public.count_my_unread_notifications()), 0, 'A : compteur à zéro');
select is((select count(*)::int from public.list_my_notifications(null, null, 50) where read_at is null), 0, 'A : compteur à zéro = aucune notification lisible non lue');
reset role;
select ok((select read_at is null from public.user_notifications where id = 'c7000001-0000-4000-8000-000000000001'), 'Ancienne ligne intacte (audit)');

-- B récupère l'ancienne adresse de A --------------------------------------------------
update auth.users set email = 'notif-a-nouvelle@example.com' where id = 'a7000001-0000-4000-8000-000000000001';
update auth.users set email = 'notif-a@example.com' where id = 'a7000002-0000-4000-8000-000000000002';
select set_config('request.jwt.claims', '{"sub":"a7000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_notifications(null, null, 50)), 0, 'B : aucune notification listée');
select is((select public.count_my_unread_notifications()), 0, 'B : compteur à zéro');
select is((select count(*)::int from public.get_my_notification('c7000002-0000-4000-8000-000000000002')), 0, 'B : sa ligne ancienne non ouvrable');
select is((select count(*)::int from public.get_my_notification('c7000001-0000-4000-8000-000000000001')), 0, 'B : notification de A non ouvrable');
select is((select count(*)::int from public.user_notifications), 0, 'B : lecture directe vide');
select is((select public.mark_all_my_notifications_read()), 0, 'B : rien à marquer');
select is((select count(*)::int from public.list_my_proposals_page(20, null, null)), 0, 'B : aucune proposition rattachée');
reset role;

-- A après changement d'adresse : sa notification reste lisible.
select set_config('request.jwt.claims', '{"sub":"a7000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_notifications(null, null, 50)), 1, 'A (nouvelle adresse) : sa notification reste lisible');
reset role;

-- Push ---------------------------------------------------------------------------------
insert into private.push_installations (user_id, installation_id, expo_push_token, platform)
values
  ('a7000001-0000-4000-8000-000000000001', 'b7000001-0000-4000-8000-000000000001', 'ExponentPushToken[testA12345678]', 'android'),
  ('a7000002-0000-4000-8000-000000000002', 'b7000002-0000-4000-8000-000000000002', 'ExponentPushToken[testB12345678]', 'android');
set local role service_role;
select is((select count(*)::int from public.claim_push_deliveries('c7000002-0000-4000-8000-000000000002')), 0, 'Push : ancienne notification jamais envoyée (B)');
select is((select count(*)::int from public.claim_push_deliveries('c7000001-0000-4000-8000-000000000001')), 0, 'Push : ancienne notification jamais envoyée (A)');
select is(
  (select count(*)::int from public.claim_push_deliveries((select id from public.user_notifications where proposal_id = 'e7000002-0000-4000-8000-000000000002'))),
  1, 'Push : notification vérifiée envoyée au seul appareil de A'
);
reset role;
select is((select count(*)::int from private.push_deliveries d join public.user_notifications n on n.id = d.notification_id where n.recipient_verified_at is null), 0, 'Aucune livraison créée pour une ancienne notification');

-- Suivi historique par reçu de l'ancienne proposition : inchangé.
set local role service_role;
select is(
  (select status from public.lookup_proposal_statuses(jsonb_build_array(jsonb_build_object('trackingId', 'SPT-LEGACY0001', 'email', 'notif-a@example.com')), repeat('e', 64))),
  'in_review', 'Ancienne proposition : suivi par reçu conservé'
);
reset role;

-- Audit (administrateur) ------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a7000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select hidden_unverified from public.admin_audit_legacy_notifications()), 2::bigint, 'Audit : 2 anciennes notifications masquées');
select is((select visible_verified from public.admin_audit_legacy_notifications()), 1::bigint, 'Audit : 1 notification vérifiée');
reset role;
select set_config('request.jwt.claims', '{"sub":"a7000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select throws_ok($$ select * from public.admin_audit_legacy_notifications() $$, 'P0001', 'forbidden', 'Audit réservé aux administrateurs');
reset role;

select * from finish();
rollback;
