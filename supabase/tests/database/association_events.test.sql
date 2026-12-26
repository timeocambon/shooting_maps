-- Événements des associations (20261226100000) : demande d'accès, décision
-- de l'équipe, isolement entre associations, cycle de vie d'un événement
-- (brouillon, validation, publication, modification remise en validation,
-- annulation, retrait, expiration) et lecture publique limitée.
-- Comptes : A (association 1), B (association 2), C (compte ordinaire),
-- équipe en AAL2. Transaction annulée ; données de test uniquement.

begin;

select plan(68);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a8000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'asso-a@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a8000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'asso-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a8000003-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'visiteur-c@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a8000004-0000-4000-8000-000000000004', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'equipe@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a8000005-0000-4000-8000-000000000005', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'non-confirme@example.com', '', null, '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a8000004-0000-4000-8000-000000000004', 'moderator', 'Équipe événements');

create temporary table ids (key text primary key, value uuid, version int) on commit drop;
grant all on ids to authenticated, anon;

-- Accès direct aux tables refusé ---------------------------------------------------
set local role anon;
select throws_ok('select * from public.association_events', '42501', null, 'anon : table des événements illisible');
select is((select count(*)::int from public.list_public_events()), 0, 'anon : liste publique vide au départ');
reset role;

-- Demandes d'accès ---------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000005-0000-4000-8000-000000000005","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select throws_ok($$select * from public.request_association_access('Moto club', 'Muret', null, null)$$, 'P0001', 'email_not_confirmed', 'Adresse non confirmée : demande refusée');
reset role;

select set_config('request.jwt.claims', '{"sub":"a8000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select throws_ok('select * from public.association_access_requests', '42501', null, 'A : table des demandes illisible directement');
select throws_ok($$select * from public.request_association_access('Moto club', 'Muret', '31395', 'http://exemple.fr')$$, 'P0001', 'invalid_url', 'Lien non HTTPS refusé');
insert into ids (key, value) select 'req_a', id from public.request_association_access('Moto Club du Volvestre', 'Muret', '31395', 'https://motoclub.example.fr');
select ok((select value from ids where key = 'req_a') is not null, 'A : demande créée');
select throws_ok($$select * from public.request_association_access('Autre', 'Muret', null, null)$$, 'P0001', 'request_pending', 'A : une seule demande en attente');
select is((select state from public.list_my_association_requests() limit 1), 'pending', 'A : demande en attente visible');
select is((select count(*)::int from public.list_my_associations()), 0, 'A : aucune association avant décision');
select is((select count(*)::int from public.list_my_events()), 0, 'A : aucun événement avant décision');
reset role;

select set_config('request.jwt.claims', '{"sub":"a8000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
insert into ids (key, value) select 'req_b', id from public.request_association_access('Balades Moto Gers', 'Auch', null, null);
reset role;

-- Contrôle d'accès de l'équipe -------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select throws_ok($$select * from public.admin_list_association_requests('pending')$$, 'P0001', 'forbidden', 'Équipe en AAL1 : file refusée (MFA)');
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select throws_ok($$select * from public.admin_list_association_requests('pending')$$, 'P0001', 'forbidden', 'Compte ordinaire : file refusée');
reset role;

select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select count(*)::int from public.admin_list_association_requests('pending')), 2, 'Équipe : deux demandes en attente');
select is((select pending_requests from public.admin_count_association_queues()), 2, 'Équipe : compteur des demandes');
select is((select requester_email from public.admin_get_association_request((select value from ids where key = 'req_a'))), 'asso-a@example.com', 'Équipe : demandeur identifiable');
select throws_ok($$select * from public.admin_decide_association_request((select value from ids where key = 'req_b'), 'rejected', null)$$, 'P0001', 'invalid_reason', 'Refus sans motif impossible');
select is((select outcome from public.admin_decide_association_request((select value from ids where key = 'req_a'), 'approved', null)), 'decided', 'Équipe : demande A approuvée');
select is((select outcome from public.admin_decide_association_request((select value from ids where key = 'req_a'), 'approved', null)), 'already_applied', 'Même décision rejouée : sans effet');
select is((select outcome from public.admin_decide_association_request((select value from ids where key = 'req_a'), 'rejected', 'Changement d’avis')), 'already_decided', 'Décision contraire refusée');
select is((select outcome from public.admin_decide_association_request((select value from ids where key = 'req_b'), 'approved', null)), 'decided', 'Équipe : demande B approuvée');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_type = 'association_request'), 2, 'Journal : une trace par décision');
select is((select count(*)::int from public.associations), 2, 'Deux associations créées');
insert into ids (key, value) select 'asso_a', association_id from public.association_access_requests where id = (select value from ids where key = 'req_a');
insert into ids (key, value) select 'asso_b', association_id from public.association_access_requests where id = (select value from ids where key = 'req_b');

-- A crée un événement ----------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select name from public.list_my_associations()), 'Moto Club du Volvestre', 'A : espace « Mes événements » ouvert');
select throws_ok(
  $$select * from public.save_my_event(null, (select value from ids where key = 'asso_b'), null, gen_random_uuid(), 'Balade d’hiver', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '2 days 4 hours', 'Auch', '32000', null, 'Parking', 43.6, 0.58, null, false)$$,
  'P0001', 'forbidden', 'A : création pour l’association B refusée');
select throws_ok(
  $$select * from public.save_my_event(null, (select value from ids where key = 'asso_a'), null, gen_random_uuid(), 'Balade d’hiver', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '1 day', 'Muret', '31600', null, 'Parking', 43.46, 1.32, null, false)$$,
  'P0001', 'end_before_start', 'Fin avant le début refusée');
select throws_ok(
  $$select * from public.save_my_event(null, (select value from ids where key = 'asso_a'), null, gen_random_uuid(), 'Balade d’hiver', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '2 days', 'Muret', '31600', null, 'Parking', 43.46, 1.32, null, false)$$,
  'P0001', 'end_before_start', 'Fin égale au début refusée');
select throws_ok(
  $$select * from public.save_my_event(null, (select value from ids where key = 'asso_a'), null, gen_random_uuid(), 'Balade', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '2 days 4 hours', 'Muret', null, null, null, 43.46, 1.32, 'ftp://x.fr', false)$$,
  'P0001', 'invalid_url', 'Lien d’inscription non HTTPS refusé');
insert into ids (key, value) values ('key_1', gen_random_uuid());
insert into ids (key, value, version)
  select 'ev_a', event_id, version from public.save_my_event(null, (select value from ids where key = 'asso_a'), null, (select value from ids where key = 'key_1'), 'Balade des crêtes', 'Sortie photo moto au départ du lac, retour en fin d’après-midi.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', '31600', '31395', 'Parking du lac', 43.46, 1.32, 'https://motoclub.example.fr/inscription', false);
select is((select state from public.get_my_event((select value from ids where key = 'ev_a'))), 'draft', 'A : brouillon enregistré');
select is(
  (select outcome from public.save_my_event(null, (select value from ids where key = 'asso_a'), null, (select value from ids where key = 'key_1'), 'Balade des crêtes', 'Sortie photo moto au départ du lac, retour en fin d’après-midi.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', '31600', '31395', 'Parking du lac', 43.46, 1.32, null, false)),
  'existing', 'Envoi rejoué (même clé) : pas de doublon');
select is((select count(*)::int from public.list_my_events()), 1, 'A : un seul événement');
select is(
  (select outcome from public.save_my_event((select value from ids where key = 'ev_a'), null, (select version from ids where key = 'ev_a'), null, 'Balade des crêtes', 'Sortie photo moto au départ du lac, retour en fin d’après-midi.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', '31600', '31395', 'Parking du lac', 43.46, 1.32, 'https://motoclub.example.fr/inscription', true)),
  'submitted', 'A : envoyé en validation');
update ids set version = (select version from public.get_my_event((select value from ids where key = 'ev_a'))) where key = 'ev_a';
reset role;

-- B ne peut ni lire ni modifier l'événement de A --------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select count(*)::int from public.get_my_event((select value from ids where key = 'ev_a'))), 0, 'B : événement de A invisible');
select is((select count(*)::int from public.list_my_events()), 0, 'B : liste sans l’événement de A');
select throws_ok(
  $$select * from public.save_my_event((select value from ids where key = 'ev_a'), null, (select version from ids where key = 'ev_a'), null, 'Piraté', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', null, null, null, 43.46, 1.32, null, true)$$,
  'P0001', 'event_not_found', 'B : modification de l’événement de A refusée');
select throws_ok(
  $$select * from public.save_my_event((select value from ids where key = 'ev_a'), (select value from ids where key = 'asso_b'), (select version from ids where key = 'ev_a'), null, 'Piraté', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', null, null, null, 43.46, 1.32, null, true)$$,
  'P0001', 'event_not_found', 'B : modification via sa propre association refusée');
select throws_ok($$select * from public.cancel_my_event((select value from ids where key = 'ev_a'), (select version from ids where key = 'ev_a'))$$, 'P0001', 'event_not_found', 'B : annulation de l’événement de A refusée');
reset role;
select is((select title from public.association_events where id = (select value from ids where key = 'ev_a')), 'Balade des crêtes', 'Événement de A intact');

-- En attente : invisible du public -------------------------------------------------------
set local role anon;
select is((select count(*)::int from public.list_public_events()), 0, 'Événement en attente : absent de la liste publique');
select is((select count(*)::int from public.get_public_event((select value from ids where key = 'ev_a'))), 0, 'Événement en attente : fiche publique introuvable');
reset role;

-- Publication -------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select count(*)::int from public.admin_list_events('pending')), 1, 'Équipe : un événement à valider');
select is((select outcome from public.admin_decide_event((select value from ids where key = 'ev_a'), 'publish', 1, null)), 'conflict', 'Version périmée : rien n’est publié');
select is((select outcome from public.admin_decide_event((select value from ids where key = 'ev_a'), 'publish', (select version from ids where key = 'ev_a'), null)), 'decided', 'Équipe : événement publié');
reset role;
update ids set version = (select version from public.association_events where id = (select value from ids where key = 'ev_a')) where key = 'ev_a';

set local role anon;
select is((select title from public.list_public_events()), 'Balade des crêtes', 'Publié : visible sur la carte et dans la liste');
select is((select association_name from public.list_public_events()), 'Moto Club du Volvestre', 'Publié : nom de l’association');
select is((select info_url from public.get_public_event((select value from ids where key = 'ev_a'))), 'https://motoclub.example.fr/inscription', 'Fiche publique : lien d’inscription');
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select count(*)::int from public.list_public_events()), 1, 'Compte ordinaire : événement public consultable');
select is((select count(*)::int from public.list_my_events()), 0, 'Compte ordinaire : aucun événement géré');
reset role;

-- Modification d'un événement publié : remis en validation --------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is(
  (select outcome from public.save_my_event((select value from ids where key = 'ev_a'), null, (select version from ids where key = 'ev_a'), null, 'Balade des crêtes', 'Sortie photo moto au départ du lac, retour en fin d’après-midi.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', '31600', '31395', 'Parking du lac', 43.46, 1.32, 'https://motoclub.example.fr/inscription', false)),
  'unchanged', 'Publié sans changement : reste publié');
select is(
  (select outcome from public.save_my_event((select value from ids where key = 'ev_a'), null, (select version from ids where key = 'ev_a'), null, 'Balade des crêtes', 'Sortie photo moto au départ du lac, retour en fin d’après-midi.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', '31600', '31395', 'Parking de la mairie', 43.47, 1.33, 'https://motoclub.example.fr/inscription', false)),
  'resubmitted', 'Lieu modifié : remis en validation');
reset role;
set local role anon;
select is((select count(*)::int from public.list_public_events()), 0, 'Modifié : retiré de l’affichage public');
reset role;

select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_decide_event((select value from ids where key = 'ev_a'), 'publish', (select version from public.admin_get_event((select value from ids where key = 'ev_a'))), null)), 'decided', 'Équipe : nouvelle version publiée');
reset role;
set local role anon;
select is((select meeting_point from public.get_public_event((select value from ids where key = 'ev_a'))), 'Parking de la mairie', 'Nouvelle version visible');
reset role;

-- Retrait par l'équipe ------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select throws_ok($$select * from public.admin_decide_event((select value from ids where key = 'ev_a'), 'withdraw', 99, '')$$, 'P0001', 'invalid_reason', 'Retrait sans motif impossible');
select is((select outcome from public.admin_decide_event((select value from ids where key = 'ev_a'), 'withdraw', (select version from public.admin_get_event((select value from ids where key = 'ev_a'))), 'Lieu non autorisé ce jour-là.')), 'decided', 'Équipe : événement retiré');
reset role;
set local role anon;
select is((select count(*)::int from public.list_public_events()), 0, 'Retiré : disparu de la carte');
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select moderation_reason from public.get_my_event((select value from ids where key = 'ev_a'))), 'Lieu non autorisé ce jour-là.', 'A : motif du retrait visible');
select throws_ok(
  $$select * from public.save_my_event((select value from ids where key = 'ev_a'), null, (select version from public.get_my_event((select value from ids where key = 'ev_a'))), null, 'Balade', 'Une description suffisamment longue pour passer.', now() + interval '2 days', now() + interval '2 days 5 hours', 'Muret', null, null, null, 43.46, 1.32, null, true)$$,
  'P0001', 'not_editable', 'Événement retiré : non modifiable');

-- Annulation d'un événement publié -------------------------------------------------------
insert into ids (key, value, version)
  select 'ev_c', event_id, version from public.save_my_event(null, (select value from ids where key = 'asso_a'), null, gen_random_uuid(), 'Rassemblement du dimanche', 'Rendez-vous des motards pour une séance photo au coucher du soleil.', now() + interval '3 days', now() + interval '3 days 3 hours', 'Muret', null, null, null, 43.46, 1.32, null, true);
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_decide_event((select value from ids where key = 'ev_c'), 'publish', (select version from ids where key = 'ev_c'), null)), 'decided', 'Deuxième événement publié');
reset role;
set local role anon;
select is((select count(*)::int from public.list_public_events()), 1, 'Deuxième événement visible');
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select outcome from public.cancel_my_event((select value from ids where key = 'ev_c'), (select version from public.get_my_event((select value from ids where key = 'ev_c'))))), 'cancelled', 'A : événement publié annulé');
reset role;
set local role anon;
select is((select count(*)::int from public.list_public_events()), 0, 'Annulé : retiré immédiatement');
reset role;

-- Expiration à l'heure de fin (sans tâche planifiée) ---------------------------------------
select set_config('request.jwt.claims', '{"sub":"a8000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
insert into ids (key, value, version)
  select 'ev_b', event_id, version from public.save_my_event(null, (select value from ids where key = 'asso_b'), null, gen_random_uuid(), 'Sortie en cours', 'Balade photo déjà commencée, pour vérifier l’expiration.', now() - interval '1 hour', now() + interval '1 hour', 'Auch', '32000', null, 'Place de la Libération', 43.65, 0.59, null, true);
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_decide_event((select value from ids where key = 'ev_b'), 'publish', (select version from ids where key = 'ev_b'), null)), 'decided', 'Événement en cours publié');
reset role;
set local role anon;
select ok((select starts_at <= server_now and ends_at > server_now from public.list_public_events()), 'Événement en cours : listé (début passé, fin à venir)');
reset role;
-- L'heure de fin passe (simulée en déplaçant les horaires).
update public.association_events
  set starts_at = now() - interval '3 hours', ends_at = now() - interval '1 second'
  where id = (select value from ids where key = 'ev_b');
set local role anon;
select is((select count(*)::int from public.list_public_events()), 0, 'Fin passée : disparu de la liste publique');
select is((select count(*)::int from public.get_public_event((select value from ids where key = 'ev_b'))), 0, 'Fin passée : fiche publique introuvable');
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select display_state from public.list_my_events() where id = (select value from ids where key = 'ev_b')), 'ended', 'Organisateur : ancien événement retrouvé, statut « terminé »');
reset role;
select set_config('request.jwt.claims', '{"sub":"a8000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select count(*)::int from public.admin_list_events('archive')), 3, 'Équipe : archive (retiré, annulé, terminé)');
reset role;

select is((select count(*)::int from public.moderation_actions where entity_type = 'association_event'), 5, 'Journal : une trace par décision sur un événement');

select * from finish();
rollback;
