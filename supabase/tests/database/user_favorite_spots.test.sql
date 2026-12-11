-- Favoris synchronisés (migration 20261211100000_favoris_synchronises.sql).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(25);

-- Structure et droits ---------------------------------------------------------------
select ok(
  (select relrowsecurity from pg_catalog.pg_class where oid = 'public.user_favorite_spots'::regclass),
  'RLS active'
);
select ok(
  not has_table_privilege('anon', 'public.user_favorite_spots', 'select')
  and not has_table_privilege('anon', 'public.user_favorite_spots', 'insert')
  and not has_table_privilege('anon', 'public.user_favorite_spots', 'delete'),
  'Anonyme : aucun droit'
);
select ok(
  has_table_privilege('authenticated', 'public.user_favorite_spots', 'select')
  and has_table_privilege('authenticated', 'public.user_favorite_spots', 'insert')
  and has_table_privilege('authenticated', 'public.user_favorite_spots', 'delete')
  and not has_table_privilege('authenticated', 'public.user_favorite_spots', 'update'),
  'Connecté : lecture, ajout, suppression ; aucun UPDATE'
);
select ok(
  (select p.prosecdef and p.proconfig = array['search_path=""']
   from pg_catalog.pg_proc p where p.oid = 'private.enforce_favorite_limit()'::regprocedure),
  'Limite : security definer, search_path vide'
);

-- Données ---------------------------------------------------------------------------
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('f0a11111-1111-4111-8111-111111111111', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'favoris-a@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('f0b22222-2222-4222-8222-222222222222', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'favoris-b@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('f0c33333-3333-4333-8333-333333333333', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'favoris-modo@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('f0c33333-3333-4333-8333-333333333333', 'moderator', 'Modération favoris');

-- 501 spots de test (la limite est de 500 favoris par compte).
insert into public.spots (
  id, slug, name, location, municipality, postal_code, short_description,
  access_level, parking, walking_approach, surface_type, attendance, location_status,
  publication_state, last_verified_at
)
select
  ('5f000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid,
  'favori-test-' || n,
  'Spot favori ' || n,
  extensions.st_setsrid(extensions.st_makepoint(1.44, 43.6), 4326)::extensions.geography,
  'Toulouse',
  '31000',
  'Spot de test pour les favoris synchronisés.',
  'easy', 'Parking libre', 'Aucune marche', 'asphalt', 'quiet', 'public',
  'published', current_date
from generate_series(1, 501) as n;

-- Accès anonyme refusé -------------------------------------------------------------
set local role anon;
select throws_ok(
  $$ select count(*) from public.user_favorite_spots $$,
  '42501', null,
  'Anonyme : lecture refusée'
);
select throws_ok(
  $$ insert into public.user_favorite_spots (user_id, spot_id) values ('f0a11111-1111-4111-8111-111111111111', '5f000000-0000-4000-8000-000000000001') $$,
  '42501', null,
  'Anonyme : ajout refusé'
);
reset role;

-- Utilisateur A : ajout, lecture, doublon --------------------------------------------
select set_config('request.jwt.claims', '{"sub":"f0a11111-1111-4111-8111-111111111111","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select lives_ok(
  $$ insert into public.user_favorite_spots (spot_id) values ('5f000000-0000-4000-8000-000000000001'), ('5f000000-0000-4000-8000-000000000002') $$,
  'A : ajout de ses favoris (user_id par défaut = auth.uid())'
);
select is((select count(*)::int from public.user_favorite_spots), 2, 'A : lit ses deux favoris');
select throws_ok(
  $$ insert into public.user_favorite_spots (spot_id) values ('5f000000-0000-4000-8000-000000000001') $$,
  '23505', null,
  'Doublon impossible (clé primaire)'
);
select lives_ok(
  $$ insert into public.user_favorite_spots (spot_id) values ('5f000000-0000-4000-8000-000000000001') on conflict do nothing $$,
  'Doublon ignoré sans erreur (upsert de l’application)'
);
select throws_ok(
  $$ insert into public.user_favorite_spots (user_id, spot_id) values ('f0b22222-2222-4222-8222-222222222222', '5f000000-0000-4000-8000-000000000003') $$,
  '42501', null,
  'A ne peut pas écrire dans les favoris de B'
);
select throws_ok(
  $$ insert into public.user_favorite_spots (spot_id) values ('demo-belvedere'::uuid) $$,
  '22P02', null,
  'Identifiant demo-* impossible (UUID)'
);
select throws_ok(
  $$ update public.user_favorite_spots set created_at = now() $$,
  '42501', null,
  'Aucune modification (UPDATE refusé)'
);
reset role;

-- Utilisateur B : isolé de A ----------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"f0b22222-2222-4222-8222-222222222222","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select count(*)::int from public.user_favorite_spots), 0, 'B ne voit aucun favori de A');
delete from public.user_favorite_spots where spot_id = '5f000000-0000-4000-8000-000000000001';
insert into public.user_favorite_spots (spot_id) values ('5f000000-0000-4000-8000-000000000001');
select is((select count(*)::int from public.user_favorite_spots), 1, 'B a son propre favori, sur le même spot');
reset role;
select is(
  (select count(*)::int from public.user_favorite_spots where user_id = 'f0a11111-1111-4111-8111-111111111111'),
  2,
  'La suppression tentée par B n’a pas touché les favoris de A'
);

-- Équipe de modération : aucun accès élargi ----------------------------------------
select set_config('request.jwt.claims', '{"sub":"f0c33333-3333-4333-8333-333333333333","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select count(*)::int from public.user_favorite_spots), 0, 'Modérateur AAL2 : ne voit aucun favori des autres');
delete from public.user_favorite_spots;
reset role;
select is((select count(*)::int from public.user_favorite_spots), 3, 'Modérateur : aucune suppression chez les autres');

-- A supprime un favori -------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"f0a11111-1111-4111-8111-111111111111","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
delete from public.user_favorite_spots where spot_id = '5f000000-0000-4000-8000-000000000002';
select is((select count(*)::int from public.user_favorite_spots), 1, 'A : suppression de son favori');
reset role;

-- Limite de 500 ---------------------------------------------------------------------
insert into public.user_favorite_spots (user_id, spot_id)
select 'f0b22222-2222-4222-8222-222222222222', ('5f000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
from generate_series(2, 500) as n;
select is(
  (select count(*)::int from public.user_favorite_spots where user_id = 'f0b22222-2222-4222-8222-222222222222'),
  500,
  'B atteint 500 favoris'
);
select set_config('request.jwt.claims', '{"sub":"f0b22222-2222-4222-8222-222222222222","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select throws_ok(
  $$ insert into public.user_favorite_spots (spot_id) values ('5f000000-0000-4000-8000-000000000501') $$,
  'P0001', 'favorites_limit',
  '501e favori refusé'
);
select lives_ok(
  $$ insert into public.user_favorite_spots (spot_id) values ('5f000000-0000-4000-8000-000000000001') on conflict do nothing $$,
  'À 500 : renvoyer un favori existant reste sans erreur'
);
reset role;

-- Suppression définitive d'un spot puis du compte ----------------------------------
delete from public.spots where id = '5f000000-0000-4000-8000-000000000001';
select is(
  (select count(*)::int from public.user_favorite_spots where spot_id = '5f000000-0000-4000-8000-000000000001'),
  0,
  'Spot supprimé définitivement : relations supprimées'
);
delete from auth.users where id = 'f0b22222-2222-4222-8222-222222222222';
select is(
  (select count(*)::int from public.user_favorite_spots where user_id = 'f0b22222-2222-4222-8222-222222222222'),
  0,
  'Compte supprimé : favoris distants supprimés'
);
select is(
  (select count(*)::int from public.spots where id = '5f000000-0000-4000-8000-000000000002'),
  1,
  'Compte supprimé : les spots restent'
);

select * from finish();
rollback;
