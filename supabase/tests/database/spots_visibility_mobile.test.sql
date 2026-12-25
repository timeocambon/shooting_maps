-- Visibilité des spots depuis l'application (migration 20261225120000_visibilite_spots_mobile.sql).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(8);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a3000001-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modo-spots@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a3000002-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'rider-spots@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a3000001-0000-4000-8000-000000000001', 'moderator', 'Modo spots');

-- Spots de démonstration du seed : un publié, utilisé ici.
select set_config('test.spot', (select id::text from public.spots where publication_state = 'published' order by slug limit 1), true);
-- Version antérieure à la transaction (le déclencheur réécrit updated_at).
alter table public.spots disable trigger spots_set_updated_at;
update public.spots set updated_at = now() - interval '1 hour' where id = current_setting('test.spot')::uuid;
alter table public.spots enable trigger spots_set_updated_at;

select set_config('request.jwt.claims', '{"sub":"a3000002-0000-4000-8000-000000000002","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select throws_ok(format($$ select * from public.admin_set_spot_visibility(%L, 'hidden', 'Contrôle', now()) $$, current_setting('test.spot')), 'P0001', 'forbidden', 'Compte hors équipe : refusé');
reset role;

select set_config('request.jwt.claims', '{"sub":"a3000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select throws_ok(format($$ select * from public.admin_set_spot_visibility(%L, 'hidden', 'x', now()) $$, current_setting('test.spot')), 'P0001', 'note_required', 'Note obligatoire, comme sur le site');
select is((select outcome from public.admin_set_spot_visibility(current_setting('test.spot')::uuid, 'hidden', 'Accès fermé par la mairie', now() - interval '1 hour')), 'changed', 'Spot masqué');
select is((select outcome from public.admin_set_spot_visibility(current_setting('test.spot')::uuid, 'hidden', 'Accès fermé par la mairie', now() - interval '1 hour')), 'already_applied', 'Masquage rejoué : sans effet');
select is((select outcome from public.admin_set_spot_visibility(current_setting('test.spot')::uuid, 'published', 'Accès rouvert', now() - interval '1 hour')), 'conflict', 'Écran périmé : republication refusée');
select is((select outcome from public.admin_set_spot_visibility(current_setting('test.spot')::uuid, 'published', 'Accès rouvert', now())), 'changed', 'Version à jour : republié');
reset role;
select is((select count(*)::int from public.moderation_actions where entity_id = current_setting('test.spot') and action = 'publication_state_decision'), 2, 'Deux changements, deux décisions tracées');

update public.spots set publication_state = 'sensitive' where id = current_setting('test.spot')::uuid;
select set_config('request.jwt.claims', '{"sub":"a3000001-0000-4000-8000-000000000001","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select is((select outcome from public.admin_set_spot_visibility(current_setting('test.spot')::uuid, 'published', 'Republier', now())), 'invalid_transition', 'Spot sensible : jamais republié en position exacte depuis l''application');
reset role;

select * from finish();
rollback;
