-- Avis, « Mes avis », visibilité, modération photo, suppressions et reprise
-- du nettoyage (migrations 20261216120000 à 20261217150000).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(42);

-- Données -------------------------------------------------------------------------
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a0000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'auteur-a@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a0000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'auteur-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a0000003-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'proprio@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a0000004-0000-4000-8000-000000000004', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modo@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a0000004-0000-4000-8000-000000000004', 'moderator', 'Modo recette');

insert into public.photographers (id, slug, name, tagline, bio, contact_email, publication_state, owner_user_id, created_at, updated_at)
values ('b0000001-0000-4000-8000-000000000001', 'recette-photographe', 'Recette Photo',
  'Accroche de recette pour les tests', 'Biographie de recette suffisamment longue.',
  'proprio@example.com', 'published', 'a0000003-0000-4000-8000-000000000003',
  now() - interval '2 hours', now() - interval '1 hour');
insert into public.photographer_photos (id, photographer_id, object_path, public_url, display_order, moderation_state)
values
  ('c0000001-0000-4000-8000-000000000001', 'b0000001-0000-4000-8000-000000000001',
   'photographers/b0000001-0000-4000-8000-000000000001/un.jpg', 'https://example.com/un.jpg', 0, 'approved'),
  ('c0000002-0000-4000-8000-000000000002', 'b0000001-0000-4000-8000-000000000001',
   'photographers/b0000001-0000-4000-8000-000000000001/deux.jpg', 'https://example.com/deux.jpg', 1, 'pending');

-- Avis : envoi par deux comptes ------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a0000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is(
  (select outcome from public.create_my_photographer_review('b0000001-0000-4000-8000-000000000001', 5, 'Très belle séance au bord du canal.', 'Alex', 'd0000001-0000-4000-8000-000000000001')),
  'created', 'Avis du compte A créé');
select is(
  (select outcome from public.create_my_photographer_review('b0000001-0000-4000-8000-000000000001', 5, 'Très belle séance au bord du canal.', 'Alex', 'd0000001-0000-4000-8000-000000000001')),
  'existing', 'Même clé de soumission : pas de doublon');
reset role;

select set_config('request.jwt.claims', '{"sub":"a0000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is(
  (select outcome from public.create_my_photographer_review('b0000001-0000-4000-8000-000000000001', 3, 'Séance correcte, un peu courte.', null, 'd0000002-0000-4000-8000-000000000002')),
  'created', 'Avis du compte B créé');
reset role;

-- « Mes avis » : isolation par compte ---------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a0000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.list_my_photographer_reviews(null, null, 20)), 1, 'Compte A : un seul avis listé');
select is((select comment from public.list_my_photographer_reviews(null, null, 20)), 'Très belle séance au bord du canal.', 'Compte A : son propre avis');
select is((select moderation_state from public.list_my_photographer_reviews(null, null, 20)), 'pending', 'Statut réel : en attente');
select is(
  (select count(*)::int from public.get_my_photographer_review(
    (select r.id from public.photographer_reviews r limit 1))),
  0, 'Lecture directe de la table impossible pour un compte (RLS) — aucune fuite');
reset role;

-- Retrait d'un avis d'un autre compte : réponse neutre ----------------------------------
select set_config('test.a_review', (select id::text from public.photographer_reviews where author_user_id = 'a0000001-0000-4000-8000-000000000001'), true);
select set_config('test.b_review', (select id::text from public.photographer_reviews where author_user_id = 'a0000002-0000-4000-8000-000000000002'), true);
select set_config('request.jwt.claims', '{"sub":"a0000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is(
  (select outcome from public.delete_my_photographer_review(current_setting('test.b_review')::uuid)),
  'unavailable', 'Avis d''un autre compte : réponse neutre');
select is(
  (select count(*)::int from public.get_my_photographer_review(current_setting('test.b_review')::uuid)),
  0, 'Avis d''un autre compte : jamais relu');
select is(
  (select outcome from public.delete_my_photographer_review('ffffffff-ffff-4fff-8fff-ffffffffffff')),
  'unavailable', 'Avis introuvable : même réponse neutre');
reset role;
select is((select count(*)::int from public.photographer_reviews where id = current_setting('test.b_review')::uuid), 1, 'L''avis de B est intact');

-- Session de récupération : refusée ----------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a0000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"recovery","timestamp":1}]}', true);
set local role authenticated;
select throws_ok($$ select * from public.list_my_photographer_reviews(null, null, 20) $$, 'P0001', 'not_authenticated', 'Mes avis : session de récupération refusée');
select throws_ok($$ select * from public.delete_my_photographer_review(current_setting('test.a_review')::uuid) $$, 'P0001', 'not_authenticated', 'Retrait : session de récupération refusée');
reset role;

-- Modération d'un avis en attente : idempotence et non-écrasement --------------------------
select set_config('request.jwt.claims', '{"sub":"a0000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_decide_pending_photographer_review(current_setting('test.a_review')::uuid, 'approved')), 'decided', 'Avis publié par la modération');
select is((select outcome from public.admin_decide_pending_photographer_review(current_setting('test.a_review')::uuid, 'approved')), 'already_applied', 'Même décision rejouée : déjà appliquée');
select is((select outcome || ':' || moderation_state from public.admin_decide_pending_photographer_review(current_setting('test.a_review')::uuid, 'rejected')), 'already_reviewed:approved', 'Décision contraire : la première est conservée');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_type = 'photographer_review' and entity_id = current_setting('test.a_review') and action = 'review_decision'), 1, 'Une seule trace de décision');

-- Retrait d'un avis publié par son auteur ----------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a0000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select outcome || ':' || was_public::text from public.delete_my_photographer_review(current_setting('test.a_review')::uuid)), 'deleted:true', 'Avis public retiré par son auteur');
select is((select outcome from public.delete_my_photographer_review(current_setting('test.a_review')::uuid)), 'unavailable', 'Second retrait : plus disponible');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_id = current_setting('test.a_review') and action = 'author_deleted'), 1, 'Retrait tracé une seule fois');

-- Visibilité de la fiche : version comparée ---------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a0000004-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_set_photographer_visibility('b0000001-0000-4000-8000-000000000001', 'hidden', now() - interval '1 hour')), 'changed', 'Fiche masquée');
select is((select outcome from public.admin_set_photographer_visibility('b0000001-0000-4000-8000-000000000001', 'hidden', now() - interval '1 hour')), 'already_applied', 'Masquage rejoué : sans effet');
select is((select outcome from public.admin_set_photographer_visibility('b0000001-0000-4000-8000-000000000001', 'published', now() - interval '1 hour')), 'conflict', 'Écran périmé : remise en ligne refusée');
select is((select outcome from public.admin_set_photographer_visibility('b0000001-0000-4000-8000-000000000001', 'published', now())), 'changed', 'Version à jour : remise en ligne');

-- Modération photo par photo ---------------------------------------------------------------------
select is((select outcome || ':' || current_version from public.admin_moderate_photographer_photo('b0000001-0000-4000-8000-000000000001', 'c0000002-0000-4000-8000-000000000002', 'approved', 0)), 'changed:1', 'Photo approuvée, version 1');
select is((select outcome from public.admin_moderate_photographer_photo('b0000001-0000-4000-8000-000000000001', 'c0000002-0000-4000-8000-000000000002', 'approved', 0)), 'already_applied', 'Même décision rejouée');
select is((select outcome from public.admin_moderate_photographer_photo('b0000001-0000-4000-8000-000000000001', 'c0000002-0000-4000-8000-000000000002', 'hidden', 0)), 'conflict', 'Version périmée : rien n''est écrit');
select throws_ok($$ select * from public.admin_moderate_photographer_photo('b0000009-0000-4000-8000-000000000009', 'c0000002-0000-4000-8000-000000000002', 'hidden', 1) $$, 'P0001', 'photo_not_found', 'Photo d''une autre fiche : introuvable');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_type = 'photo' and entity_id = 'c0000002-0000-4000-8000-000000000002'), 1, 'Une seule trace de décision photo');

-- Suppression de sa fiche par le propriétaire ----------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a0000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select count(*)::int from public.get_my_photographer_deletion_target()), 1, 'Cible de suppression du propriétaire');
select set_config('test.version', (select deletion_version from public.get_my_photographer_deletion_target()), true);
reset role;

select set_config('request.jwt.claims', '{"sub":"a0000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select outcome from public.delete_my_photographer_profile_checked('b0000001-0000-4000-8000-000000000001', current_setting('test.version'), 'f0000001-0000-4000-8000-000000000001')), 'not_owner', 'Un autre compte ne peut pas supprimer la fiche');
reset role;

select set_config('request.jwt.claims', '{"sub":"a0000003-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select outcome from public.delete_my_photographer_profile_checked('b0000001-0000-4000-8000-000000000001', 'version-perimee', 'f0000002-0000-4000-8000-000000000002')), 'modified', 'Version périmée : rien n''est supprimé');
select is((select outcome || ':' || replayed::text from public.delete_my_photographer_profile_checked('b0000001-0000-4000-8000-000000000001', current_setting('test.version'), 'f0000003-0000-4000-8000-000000000003')), 'deleted:false', 'Fiche supprimée par son propriétaire');
select is((select outcome || ':' || replayed::text from public.delete_my_photographer_profile_checked('b0000001-0000-4000-8000-000000000001', current_setting('test.version'), 'f0000003-0000-4000-8000-000000000003')), 'deleted:true', 'Rejeu : même résultat');
select is((select result from public.my_photographer_deletion_status('b0000001-0000-4000-8000-000000000001', current_setting('test.version'), 'f0000003-0000-4000-8000-000000000003')), 'deleted', 'Vérification après coupure : supprimée');
reset role;
select is((select count(*)::int from public.photographers where id = 'b0000001-0000-4000-8000-000000000001'), 0, 'Fiche absente');
select is((select count(*)::int from auth.users where id = 'a0000003-0000-4000-8000-000000000003'), 1, 'Compte du propriétaire conservé');
select is((select count(*)::int from public.moderation_actions where entity_id = 'b0000001-0000-4000-8000-000000000001' and action = 'owner_deleted'), 1, 'Suppression tracée une seule fois');

-- Reprise du nettoyage : bail -------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
set local role service_role;
select set_config('test.token', (select lease_token::text from public.service_claim_photographer_cleanups(10, 300) limit 1), true);
select ok(current_setting('test.token') <> '', 'Demande prise par la tâche planifiée');
select is((select count(*)::int from public.service_claim_photographer_cleanups(10, 300)), 0, 'Bail en cours : jamais reprise en double');
select is(public.complete_photographer_cleanup('f0000003-0000-4000-8000-000000000003', 'ffffffff-ffff-4fff-8fff-ffffffffffff', true, '{}'), 'stale', 'Jeton périmé : résultat refusé');
select is(public.complete_photographer_cleanup('f0000003-0000-4000-8000-000000000003', current_setting('test.token')::uuid, true, '{}'), 'done', 'Dossier vide confirmé : terminé');
reset role;

select * from finish();
rollback;
