-- Avis publiés : masquage réversible (migration 20261225110000_avis_publies_mobile.sql).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(9);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a2000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modo-avis@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a2000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rider-avis@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a2000001-0000-4000-8000-000000000001', 'moderator', 'Modo avis');
insert into public.photographers (id, slug, name, tagline, bio, contact_email, publication_state)
values ('b2000001-0000-4000-8000-000000000001', 'recette-avis', 'Recette Avis',
  'Accroche de recette pour les avis', 'Biographie de recette suffisamment longue.', 'avis@example.com', 'published');
insert into public.photographer_reviews (id, photographer_id, rating, comment, moderation_state)
values ('e2000001-0000-4000-8000-000000000001', 'b2000001-0000-4000-8000-000000000001', 4, 'Avis publié de recette.', 'approved'),
       ('e2000002-0000-4000-8000-000000000002', 'b2000001-0000-4000-8000-000000000001', 2, 'Avis en attente de recette.', 'pending');

select set_config('request.jwt.claims', '{"sub":"a2000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select throws_ok($$ select * from public.admin_set_photographer_review_visibility('e2000001-0000-4000-8000-000000000001', 'hidden', 0) $$, 'P0001', 'forbidden', 'Compte hors équipe : refusé');
reset role;

select set_config('request.jwt.claims', '{"sub":"a2000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome || ':' || current_version from public.admin_set_photographer_review_visibility('e2000001-0000-4000-8000-000000000001', 'hidden', 0)), 'changed:1', 'Avis publié masqué');
select is((select outcome from public.admin_set_photographer_review_visibility('e2000001-0000-4000-8000-000000000001', 'hidden', 0)), 'already_applied', 'Masquage rejoué : sans effet');
select is((select outcome from public.admin_set_photographer_review_visibility('e2000001-0000-4000-8000-000000000001', 'approved', 0)), 'conflict', 'Écran périmé : réaffichage refusé');
select is((select outcome || ':' || current_version from public.admin_set_photographer_review_visibility('e2000001-0000-4000-8000-000000000001', 'approved', 1)), 'changed:2', 'Version à jour : réaffiché');
select is((select outcome from public.admin_set_photographer_review_visibility('e2000001-0000-4000-8000-000000000001', 'hidden', 0)), 'conflict', 'Retour à l''état d''origine : l''ancienne version reste refusée');
select is((select outcome from public.admin_set_photographer_review_visibility('e2000002-0000-4000-8000-000000000002', 'hidden', 0)), 'invalid_transition', 'Avis en attente : passe par la décision initiale');
select is((select review_count from public.get_public_photographer_review_summary('recette-avis')), 1, 'Avis réaffiché compté dans la fiche publique');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_id = 'e2000001-0000-4000-8000-000000000001' and action = 'review_visibility'), 2, 'Deux changements, deux traces');

select * from finish();
rollback;
