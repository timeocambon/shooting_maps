-- Modification, création et suppression de spots depuis l'application
-- (migration 20261225130000_spots_admin_mobile.sql). Transaction annulée.

begin;

select plan(21);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a4000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'admin-spots@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a4000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modo-spots2@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a4000001-0000-4000-8000-000000000001', 'administrator', 'Admin recette'),
       ('a4000002-0000-4000-8000-000000000002', 'moderator', 'Modo recette');

-- Création sans doublon ------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a4000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_create_spot_once('f4000001-0000-4000-8000-000000000001', 'Recette Belvédère', 'recette-belvedere', '12 rue de la Recette', 43.6, 1.44, 'Toulouse', '31000', 'Un belvédère de recette pour les tests mobiles.', 'panorama', 'sunset', 'easy', 'Parking public', 'Deux minutes à pied', 'asphalt', 'quiet', 'public', 'exact', '{}')), 'created', 'Spot créé');
select is((select outcome from public.admin_create_spot_once('f4000001-0000-4000-8000-000000000001', 'Recette Belvédère', 'recette-belvedere', '12 rue de la Recette', 43.6, 1.44, 'Toulouse', '31000', 'Un belvédère de recette pour les tests mobiles.', 'panorama', 'sunset', 'easy', 'Parking public', 'Deux minutes à pied', 'asphalt', 'quiet', 'public', 'exact', '{}')), 'existing', 'Renvoi après coupure : pas de doublon');
select is((select count(*)::int from public.spots where slug = 'recette-belvedere'), 1, 'Un seul spot créé');
select is((select publication_state::text from public.spots where slug = 'recette-belvedere'), 'published', 'État initial du site : publié');
select is((select address from public.spots where slug = 'recette-belvedere'), '12 rue de la Recette', 'Adresse enregistrée');
select throws_ok($$ select * from public.admin_create_spot_once('f4000002-0000-4000-8000-000000000002', 'Recette Sensible', 'recette-sensible', '', 43.6, 1.44, 'Toulouse', '31000', 'Un spot sensible de recette pour les tests.', 'urban', 'night', 'easy', 'Parking', 'Approche', 'asphalt', 'quiet', 'sensitive', 'exact', '{}') $$, 'P0001', 'sensitive_precision', 'Spot sensible créé en position exacte : refusé');
reset role;

select set_config('test.spot', (select id::text from public.spots where slug = 'recette-belvedere'), true);
alter table public.spots disable trigger spots_set_updated_at;
update public.spots set updated_at = now() - interval '1 hour' where id = current_setting('test.spot')::uuid;
alter table public.spots enable trigger spots_set_updated_at;

-- Modification avec version ------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a4000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_update_spot_checked(current_setting('test.spot')::uuid, now() - interval '1 hour', 'Recette Belvédère modifié', '12 rue de la Recette', 43.6, 1.44, 'Toulouse', '31000', 'Description modifiée du belvédère de recette.', array['panorama'], array['sunset'], '', 'easy', 'Parking public', 'Deux minutes à pied', 'asphalt', 'quiet', 'public', 'exact', '{}', false)), 'saved', 'Modification enregistrée');
select is((select outcome from public.admin_update_spot_checked(current_setting('test.spot')::uuid, now() - interval '1 hour', 'Écran périmé', '', 43.6, 1.44, 'Toulouse', '31000', 'Description venant d''un écran périmé ici.', array['panorama'], array['sunset'], '', 'easy', 'Parking public', 'Deux minutes à pied', 'asphalt', 'quiet', 'public', 'exact', '{}', false)), 'conflict', 'Écran périmé : rien n''est écrasé');
select is((select name from public.spots where id = current_setting('test.spot')::uuid), 'Recette Belvédère modifié', 'La première modification est conservée');
select throws_ok(format($$ select * from public.admin_update_spot_checked(%L, now(), 'Nom', '', 43.6, 1.44, 'Toulouse', '31000', 'Description assez longue pour passer.', array['panorama'], array['sunset'], '', 'easy', 'Parking public', 'Deux minutes', 'asphalt', 'quiet', 'sensitive', 'exact', '{}', false) $$, current_setting('test.spot')), 'P0001', 'sensitive_precision', 'Emplacement sensible en position exacte : refusé');
reset role;

-- Suppression définitive ------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a4000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select throws_ok(format($$ select * from public.admin_delete_spot_checked(%L, now(), 'f4000009-0000-4000-8000-000000000009') $$, current_setting('test.spot')), 'P0001', 'forbidden', 'Modérateur : suppression réservée aux administrateurs');
reset role;
select set_config('request.jwt.claims', '{"sub":"a4000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_delete_spot_checked(current_setting('test.spot')::uuid, now() - interval '1 day', 'f4000003-0000-4000-8000-000000000003')), 'modified', 'Version périmée : rien n''est supprimé');
select is((select outcome || ':' || replayed::text from public.admin_delete_spot_checked(current_setting('test.spot')::uuid, now(), 'f4000004-0000-4000-8000-000000000004')), 'deleted:false', 'Spot supprimé');
select is((select outcome || ':' || replayed::text from public.admin_delete_spot_checked(current_setting('test.spot')::uuid, now(), 'f4000004-0000-4000-8000-000000000004')), 'deleted:true', 'Rejeu : même résultat');
select is((select outcome from public.admin_delete_spot_checked(current_setting('test.spot')::uuid, now(), 'f4000005-0000-4000-8000-000000000005')), 'deleted_by_other', 'Autre demande : déjà supprimé, reconnu par le journal');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_id = current_setting('test.spot') and action = 'permanently_deleted'), 1, 'Suppression tracée une seule fois');

-- Suppression d'un spot avec photo : chemins relevés, nettoyage enregistré.
select set_config('request.jwt.claims', '{"sub":"a4000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_create_spot_once('f4000006-0000-4000-8000-000000000006', 'Recette Photo', 'recette-photo', '', 43.61, 1.45, 'Toulouse', '31000', 'Un spot de recette avec une photo à effacer.', 'urban', 'day', 'easy', 'Parking', 'Approche', 'asphalt', 'quiet', 'public', 'approximate', '{}')), 'created', 'Second spot créé');
reset role;
select set_config('test.spot2', (select id::text from public.spots where slug = 'recette-photo'), true);
insert into public.spot_photos (spot_id, original_object_path, published_object_path, display_order, moderation_state)
values (current_setting('test.spot2')::uuid, 'spots/recette/original.jpg', 'spots/recette/publie.webp', 0, 'approved');
select set_config('request.jwt.claims', '{"sub":"a4000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is(
  (select original_paths[1] || '|' || published_paths[1] from public.admin_delete_spot_checked(current_setting('test.spot2')::uuid, (select updated_at from public.spots where id = current_setting('test.spot2')::uuid), 'f4000007-0000-4000-8000-000000000007')),
  'spots/recette/original.jpg|spots/recette/publie.webp',
  'Chemins des fichiers relevés en base avant suppression'
);
select is((select count(*)::int from public.spot_photos where spot_id = current_setting('test.spot2')::uuid), 0, 'Photos supprimées avec le spot');
select is(public.admin_record_spot_deletion_cleanup('f4000007-0000-4000-8000-000000000007', array['spots/recette/original.jpg', 'autre/chemin.jpg'], '{}'), 'incomplete', 'Nettoyage incomplet enregistré (chemins étrangers ignorés)');
select is((select cleanup_state || ':' || array_length(original_paths, 1)::text from public.admin_delete_spot_checked(current_setting('test.spot2')::uuid, now(), 'f4000007-0000-4000-8000-000000000007')), 'incomplete:1', 'Rejeu : seuls les fichiers restants sont renvoyés');
reset role;

select * from finish();
rollback;
