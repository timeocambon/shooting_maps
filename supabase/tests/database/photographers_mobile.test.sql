-- Annuaire mobile (20261214100000_annuaire_photographes_mobile.sql).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(10);

insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values ('f1111111-1111-4111-8111-111111111111', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'owner-annuaire@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now());

insert into public.photographers (id, slug, name, tagline, bio, location_label, socials, contact_email, publication_state, internal_note, owner_user_id)
values
  ('d1000000-0000-4000-8000-000000000001', 'alice-annuaire', 'Alice Annuaire', 'Portraits moto au coucher du soleil', 'Biographie publique suffisamment longue.', 'Toulouse', '[{"platform":"instagram","value":"alice"}]', 'alice-privee@example.com', 'published', 'note interne', 'f1111111-1111-4111-8111-111111111111'),
  ('d1000000-0000-4000-8000-000000000002', 'bruno-annuaire', 'Bruno Annuaire', 'Roulage et circuit, photos dynamiques', 'Biographie publique suffisamment longue.', 'Albi', '[]', 'bruno@example.com', 'published', null, null),
  ('d1000000-0000-4000-8000-000000000003', 'chloe-masquee', 'Chloé Masquée', 'Profil masqué par la modération', 'Biographie publique suffisamment longue.', 'Toulouse', '[]', 'chloe@example.com', 'hidden', null, null),
  ('d1000000-0000-4000-8000-000000000004', 'denis-attente', 'Denis Attente', 'Profil en attente de validation', 'Biographie publique suffisamment longue.', 'Toulouse', '[]', 'denis@example.com', 'pending', null, null);

set local role anon;
select is(
  (select count(*)::int from public.list_public_photographers_page(null, null, null, null, 20)),
  2,
  'Anonyme : seuls les profils publiés'
);
select is(
  (select count(*)::int from public.list_public_photographers_page(null, null, null, null, 1)),
  1,
  'Pagination : taille de page respectée'
);
select is(
  (select slug from public.list_public_photographers_page(null, null, 'Alice Annuaire', 'd1000000-0000-4000-8000-000000000001', 20)),
  'bruno-annuaire',
  'Curseur : page suivante sans doublon'
);
select is(
  (select slug from public.list_public_photographers_page('coucher', null, null, null, 20)),
  'alice-annuaire',
  'Recherche sur l’accroche publique'
);
select is(
  (select count(*)::int from public.list_public_photographers_page('alice-privee', null, null, null, 20)),
  0,
  'Aucune recherche sur l’e-mail privé'
);
select is(
  (select slug from public.list_public_photographers_page(null, 'albi', null, null, 20)),
  'bruno-annuaire',
  'Filtre par zone publique'
);
select is(
  (select count(*)::int from public.list_public_photographer_locations()),
  2,
  'Zones des seuls profils publiés'
);
select is(
  (select count(*)::int from public.get_public_photographer('chloe-masquee')),
  0,
  'Profil masqué introuvable'
);
select is(
  (select is_mine from public.get_public_photographer('alice-annuaire')),
  false,
  'Anonyme : jamais « Ton profil »'
);
reset role;

select set_config('request.jwt.claims', '{"sub":"f1111111-1111-4111-8111-111111111111","role":"authenticated"}', true);
set local role authenticated;
select is(
  (select is_mine from public.get_public_photographer('alice-annuaire')),
  true,
  'Propriétaire connecté : « Ton profil »'
);
reset role;

select * from finish();
rollback;
