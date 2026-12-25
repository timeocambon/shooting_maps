-- Rattachement durable des propositions au compte (20261225150000) :
-- parcours avec deux comptes, changement d'adresse, reprise de l'ancienne
-- adresse par un autre compte, anciennes propositions et envois sans compte.
-- Transaction annulée ; données de test uniquement.

begin;

select plan(43);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a6000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'proprio-a@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a6000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'autre-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a6000003-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modo-owner@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a6000004-0000-4000-8000-000000000004', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ancien-c@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a6000003-0000-4000-8000-000000000003', 'administrator', 'Modération propriétaire');

create temp table t (k text primary key, v text) on commit drop;
grant all on t to authenticated, anon, service_role;

-- 1. A crée une proposition depuis l'application, connecté -------------------------
select set_config('request.jwt.claims', '{"sub":"a6000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
insert into t
select 'a', tracking_id from public.create_my_proposal(
  '{"name":"Belvédère de A","municipality":"Toulouse","postalCode":"31000","shortDescription":"Un belvédère de test pour le compte A.","accessWithoutTrespass":true,"categories":["panorama"],"bestTimes":["sunset"],"latitude":43.6,"longitude":1.44}'::jsonb,
  'proprio-a@example.com', 'A', encode(extensions.digest('jeton-confirmation-a-0123456789-0123456789-abcdef', 'sha256'), 'hex'),
  encode(extensions.digest('secret-a', 'sha256'), 'hex'), true, true, true, true, true);
reset role;
select is((select owner_user_id::text from public.proposals where tracking_id = (select v from t where k = 'a')), 'a6000001-0000-4000-8000-000000000001', 'Propriétaire = compte de la session vérifiée');
select is((select state::text from public.proposals where tracking_id = (select v from t where k = 'a')), 'email_pending', 'Parcours de confirmation inchangé : en attente');

-- Une adresse saisie ne détermine jamais le propriétaire : B saisit l'adresse de A.
select set_config('request.jwt.claims', '{"sub":"a6000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
insert into t
select 'b_typed', tracking_id from public.create_my_proposal(
  '{"name":"Saisie par B","municipality":"Toulouse","postalCode":"31000","shortDescription":"Proposition de B avec l adresse de A.","accessWithoutTrespass":true,"categories":["urban"],"bestTimes":["night"],"latitude":43.6,"longitude":1.44}'::jsonb,
  'proprio-a@example.com', null, encode(extensions.digest('jeton-b', 'sha256'), 'hex'),
  encode(extensions.digest('secret-b', 'sha256'), 'hex'), true, true, true, true, true);
reset role;
select is((select owner_user_id::text from public.proposals where tracking_id = (select v from t where k = 'b_typed')), 'a6000002-0000-4000-8000-000000000002', 'Adresse saisie par B : propriétaire B, pas A');

-- Confirmation par le lien (2 photos minimum), comme aujourd'hui.
insert into public.proposal_photos (proposal_id, original_object_path, display_order)
select p.id, 'proposals/' || p.id || '/x/original-' || n, n
from public.proposals p, generate_series(0, 1) n
where p.tracking_id = (select v from t where k = 'a');
select is((select count(*)::int from public.confirm_proposal_email('jeton-confirmation-a-0123456789-0123456789-abcdef')), 1, 'Lien de confirmation accepté');

-- 2. Second appareil de A (aucun reçu local) ---------------------------------------
select set_config('request.jwt.claims', '{"sub":"a6000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals_page(20, null, null)), 1, 'Second appareil : A retrouve sa proposition');
select is((select status from public.get_my_proposal_statuses(array[(select v from t where k = 'a')])), 'in_review', 'Statut lu par le compte');
select is((select status from public.get_my_proposal_statuses(array[(select v from t where k = 'b_typed')])), 'unknown', 'Proposition de B : inconnue pour A, même avec son adresse');
reset role;

-- 3. Demande de précisions : notification au propriétaire ---------------------------
select set_config('request.jwt.claims', '{"sub":"a6000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select lives_ok(
  format($$ select public.admin_request_proposal_changes((select id from public.proposals where tracking_id = %L), 'Peux-tu préciser l''accès ?', '') $$, (select v from t where k = 'a')),
  'Demande de précisions'
);
select is((select email from public.admin_get_proposal_contact((select id from public.proposals where tracking_id = (select v from t where k = 'a')))), 'proprio-a@example.com', 'E-mail de modération : adresse actuelle du propriétaire');
reset role;
select is((select count(*)::int from public.user_notifications where user_id = 'a6000001-0000-4000-8000-000000000001'), 1, 'Notification au compte A');
select is((select count(*)::int from public.user_notifications where user_id = 'a6000002-0000-4000-8000-000000000002'), 0, 'Rien pour B');

-- 4. A change d'adresse ; B récupère l'ancienne adresse de A ------------------------
update auth.users set email = 'proprio-a-nouvelle@example.com' where id = 'a6000001-0000-4000-8000-000000000001';
update auth.users set email = 'proprio-a@example.com' where id = 'a6000002-0000-4000-8000-000000000002';

select set_config('request.jwt.claims', '{"sub":"a6000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals_page(20, null, null) where tracking_id = (select v from t where k = 'a')), 0, 'B (ancienne adresse de A) : liste sans le dossier de A');
select is((select count(*)::int from public.list_my_proposals(20) where tracking_id = (select v from t where k = 'a')), 0, 'Ancienne RPC : idem');
select is((select status from public.get_my_proposal_statuses(array[(select v from t where k = 'a')])), 'unknown', 'B : statut refusé');
select is((select public.reply_to_my_proposal_request((select v from t where k = 'a'), 'Réponse de B', 'cle-reponse-b-000000001')), 'not_found', 'B : réponse refusée par le compte');
select is((select count(*)::int from public.list_my_notifications(null, null, 50)), 0, 'B : aucune notification');
reset role;

set local role service_role;
select is(
  (select status from public.lookup_proposal_statuses(jsonb_build_array(jsonb_build_object('trackingId', (select v from t where k = 'a'), 'email', 'proprio-a@example.com')), repeat('b', 64))),
  'unknown',
  'Suivi par numéro + ancienne adresse : refusé (adresse plus celle du propriétaire)'
);
select is(
  (select public.reply_to_proposal_request((select v from t where k = 'a'), 'proprio-a@example.com', 'Réponse via l''ancienne adresse', 'cle-reponse-b-000000002', repeat('b', 64))),
  'not_found',
  'Réponse par numéro + ancienne adresse : refusée'
);
reset role;
select is((select state::text from public.proposals where tracking_id = (select v from t where k = 'a')), 'changes_requested', 'Dossier de A intact');

-- 5. A retrouve sa proposition et y répond depuis son compte -------------------------
select set_config('request.jwt.claims', '{"sub":"a6000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals_page(20, null, null)), 1, 'A après changement d''adresse : retrouve sa proposition');
select is((select request_message from public.get_my_proposal_statuses(array[(select v from t where k = 'a')])), 'Peux-tu préciser l''accès ?', 'A lit la demande publique');
select is((select count(*)::int from public.list_my_notifications(null, null, 50) where tracking_id = (select v from t where k = 'a')), 1, 'A : notification avec son numéro');
select is((select public.reply_to_my_proposal_request((select v from t where k = 'a'), 'Accès par le chemin nord.', 'cle-reponse-a-000000001')), 'received', 'A répond depuis son compte');
select is((select public.reply_to_my_proposal_request((select v from t where k = 'a'), 'Accès par le chemin nord.', 'cle-reponse-a-000000001')), 'already_received', 'Double envoi : même résultat, pas de seconde réponse');
reset role;
select is((select state::text from public.proposals where tracking_id = (select v from t where k = 'a')), 'submitted', 'Proposition revenue en vérification');

-- 6. Décision : notification au bon compte, e-mail à la nouvelle adresse -------------
update public.proposals set state = 'approved' where tracking_id = (select v from t where k = 'a');
select is((select count(*)::int from public.user_notifications where user_id = 'a6000001-0000-4000-8000-000000000001'), 2, 'Publication : notification à A');
select is((select count(*)::int from public.user_notifications where user_id = 'a6000002-0000-4000-8000-000000000002'), 0, 'Toujours rien pour B');
select set_config('request.jwt.claims', '{"sub":"a6000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select email from public.admin_get_proposal_contact((select id from public.proposals where tracking_id = (select v from t where k = 'a')))), 'proprio-a-nouvelle@example.com', 'E-mail : nouvelle adresse de A, jamais B');
-- Le propriétaire ne peut pas être réattribué, même par l'équipe.
select throws_ok(
  format($$ update public.proposals set owner_user_id = 'a6000002-0000-4000-8000-000000000002' where tracking_id = %L $$, (select v from t where k = 'a')),
  'P0001', 'owner_immutable', 'Propriétaire non modifiable'
);
select throws_ok(
  $$ insert into public.proposals (payload, contributor_email, state, owner_user_id) values ('{}'::jsonb, 'x@example.com', 'email_pending', 'a6000002-0000-4000-8000-000000000002') $$,
  'P0001', 'owner_immutable', 'Aucun propriétaire fourni à l''insertion'
);
reset role;

-- 7. Ancienne proposition (avant la correction) et envoi sans compte ------------------
insert into public.proposals (id, tracking_id, payload, contributor_email, state, email_verified_at, submitted_at)
values ('e6000001-0000-4000-8000-000000000001', 'SPT-ANCIEN0001', '{"name":"Ancienne"}'::jsonb, 'ancien-c@example.com', 'submitted', now(), now() - interval '30 days');
set local role anon;
insert into t
select 'anon', tracking_id from public.create_public_proposal(
  '{"name":"Hors connexion","municipality":"Toulouse","postalCode":"31000","shortDescription":"Proposition envoyée sans être connecté.","accessWithoutTrespass":true,"categories":["nature"],"bestTimes":["morning"],"latitude":43.6,"longitude":1.44}'::jsonb,
  'hors-connexion@example.com', null, encode(extensions.digest('jeton-anon', 'sha256'), 'hex'),
  encode(extensions.digest('secret-anon', 'sha256'), 'hex'), true, true, true, true, true);
reset role;
select ok((select owner_user_id is null from public.proposals where tracking_id = (select v from t where k = 'anon')), 'Envoi hors connexion : aucun propriétaire');
set local role service_role;
select is(
  (select status from public.lookup_proposal_statuses(jsonb_build_array(jsonb_build_object('trackingId', 'SPT-ANCIEN0001', 'email', 'ancien-c@example.com')), repeat('c', 64))),
  'in_review', 'Ancienne proposition : suivi par reçu conservé'
);
select is(
  (select status from public.lookup_proposal_statuses(jsonb_build_array(jsonb_build_object('trackingId', (select v from t where k = 'anon'), 'email', 'hors-connexion@example.com')), repeat('c', 64))),
  'email_pending', 'Envoi hors connexion : suivi par reçu'
);
reset role;
select set_config('request.jwt.claims', '{"sub":"a6000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_proposals_page(20, null, null)), 0, 'Ancienne proposition : jamais rattachée par la seule adresse');
reset role;
update public.proposals set state = 'rejected' where id = 'e6000001-0000-4000-8000-000000000001';
select is((select count(*)::int from public.user_notifications where proposal_id = 'e6000001-0000-4000-8000-000000000001'), 0, 'Ancienne proposition : plus de notification par adresse');

-- 8. Notifications enregistrées avec l'ancienne règle --------------------------------
-- Notification reçue par C quand le rapprochement se faisait par adresse
-- (20261225160000) : jamais lisible, même si l'adresse est encore la sienne.
insert into public.user_notifications (user_id, kind, proposal_id, title, body, event_key)
values ('a6000004-0000-4000-8000-000000000004', 'proposal_rejected', 'e6000001-0000-4000-8000-000000000001', 'Ancienne', 'Ancienne notification.', 'legacy:1');
select set_config('request.jwt.claims', '{"sub":"a6000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_notifications(null, null, 50)), 0, 'Ancienne notification : absente même avec la même adresse');
reset role;
update auth.users set email = 'ancien-c-autre@example.com' where id = 'a6000004-0000-4000-8000-000000000004';
set local role authenticated;
select is((select public.count_my_unread_notifications()), 0, 'Après changement d''adresse : toujours rien');
reset role;
select set_config('request.jwt.claims', '{"sub":"a6000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select ok((select hidden_unverified >= 1 from public.admin_audit_legacy_notifications()), 'Audit : cas impossibles à attribuer comptés');
reset role;

-- 9. Sessions de récupération refusées, accès anonyme impossible ----------------------
select set_config('request.jwt.claims', '{"sub":"a6000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"recovery","timestamp":1}]}', true);
set local role authenticated;
select throws_ok($$ select * from public.get_my_proposal_statuses(array['SPT-ANCIEN0001']) $$, 'P0001', 'not_authenticated', 'Récupération : statuts refusés');
select throws_ok($$ select public.reply_to_my_proposal_request('SPT-ANCIEN0001', 'x', 'cle-recuperation-0000001') $$, 'P0001', 'not_authenticated', 'Récupération : réponse refusée');
reset role;
select ok(
  not has_function_privilege('anon', 'public.create_my_proposal(jsonb, text, text, text, text, boolean, boolean, boolean, boolean, boolean)', 'execute')
  and not has_function_privilege('anon', 'public.get_my_proposal_statuses(text[])', 'execute'),
  'Fonctions du compte fermées sans session'
);

-- 10. Suppression du compte de A : l'adresse n'ouvre plus le dossier ------------------
delete from auth.users where id = 'a6000001-0000-4000-8000-000000000001';
select ok((select owner_released_at is not null and owner_user_id is null from public.proposals where tracking_id = (select v from t where k = 'a')), 'Compte supprimé : propriétaire libéré, daté');
set local role service_role;
select is(
  (select status from public.lookup_proposal_statuses(jsonb_build_array(jsonb_build_object('trackingId', (select v from t where k = 'a'), 'email', 'proprio-a-nouvelle@example.com')), repeat('d', 64))),
  'unknown', 'Après suppression : plus d''accès par adresse'
);
reset role;

select * from finish();
rollback;
