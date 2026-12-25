-- Notifications des contributeurs (20261211120000_notifications_utilisateur.sql).
-- À lancer avec Supabase CLI (`npx supabase test db`) ; transaction annulée.

begin;

select plan(26);

-- Structure et droits ---------------------------------------------------------------
select ok(
  (select relrowsecurity from pg_catalog.pg_class where oid = 'public.user_notifications'::regclass),
  'RLS active'
);
select ok(
  not has_table_privilege('anon', 'public.user_notifications', 'select')
  and not has_table_privilege('authenticated', 'public.user_notifications', 'insert')
  and not has_table_privilege('authenticated', 'public.user_notifications', 'update')
  and not has_table_privilege('authenticated', 'public.user_notifications', 'delete'),
  'Aucune écriture directe ; aucun accès anonyme'
);
select ok(
  not has_function_privilege('anon', 'public.list_my_notifications(timestamptz, uuid, integer)', 'execute')
  and has_function_privilege('authenticated', 'public.count_my_unread_notifications()', 'execute'),
  'RPC réservées aux comptes connectés'
);
select ok(
  (select bool_and(p.prosecdef and p.proconfig = array['search_path=""'])
   from pg_catalog.pg_proc p
   where p.oid in (
     'private.notify_proposal_state_change()'::regprocedure,
     'public.list_my_notifications(timestamptz, uuid, integer)'::regprocedure,
     'public.mark_my_notification_read(uuid)'::regprocedure,
     'public.mark_all_my_notifications_read()'::regprocedure
   )),
  'Fonctions security definer, search_path vide'
);

-- Données ---------------------------------------------------------------------------
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a1111111-1111-4111-8111-111111111111', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'rider-notif@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a2222222-2222-4222-8222-222222222222', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'other-notif@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a3333333-3333-4333-8333-333333333333', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'staff-notif@example.com', '', now(), '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('a4444444-4444-4444-8444-444444444444', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'unconfirmed-notif@example.com', '', null, '{}'::jsonb, '{}'::jsonb, now(), now());
insert into public.admin_users (user_id, role, display_name)
values ('a3333333-3333-4333-8333-333333333333', 'moderator', 'Modération notifications');

-- Propriétaire durable (20261225150000) : les propositions du compte
-- portent owner_user_id ; e4 n'a pas de propriétaire (aucun rattachement).
select set_config('spotride.proposal_owner_claim', 'on', true);
insert into public.proposals (id, tracking_id, payload, contributor_email, state, email_verified_at, submitted_at, owner_user_id)
values
  ('e1111111-1111-4111-8111-111111111111', 'SPT-NOTIF00001', '{"name":"Belvédère"}'::jsonb, 'Rider-Notif@Example.com', 'submitted', now(), now(), 'a1111111-1111-4111-8111-111111111111'),
  ('e2222222-2222-4222-8222-222222222222', 'SPT-NOTIF00002', '{"name":"Quai"}'::jsonb, 'rider-notif@example.com', 'submitted', now(), now(), 'a1111111-1111-4111-8111-111111111111'),
  ('e3333333-3333-4333-8333-333333333333', 'SPT-NOTIF00003', '{"name":"Pont"}'::jsonb, 'rider-notif@example.com', 'submitted', now(), now(), 'a1111111-1111-4111-8111-111111111111'),
  ('e4444444-4444-4444-8444-444444444444', 'SPT-NOTIF00004', '{"name":"Usine"}'::jsonb, 'unconfirmed-notif@example.com', 'submitted', now(), now(), null),
  ('e5555555-5555-4555-8555-555555555555', 'SPT-NOTIF00005', '{"name":"Ancien"}'::jsonb, 'rider-notif@example.com', 'rejected', now(), now(), 'a1111111-1111-4111-8111-111111111111');
select set_config('spotride.proposal_owner_claim', 'off', true);

select is((select count(*)::int from public.user_notifications), 0, 'Aucune notification rétroactive');

-- Décisions de l'équipe (fonctions existantes) -------------------------------------
select set_config('request.jwt.claims', '{"sub":"a3333333-3333-4333-8333-333333333333","role":"authenticated","aal":"aal2"}', true);
set local role authenticated;
select lives_ok(
  $$ select public.admin_request_proposal_changes('e1111111-1111-4111-8111-111111111111', 'Peux-tu préciser l’accès ?', 'note interne') $$,
  'Demande de précisions'
);
select lives_ok(
  $$ select public.admin_review_proposal('e2222222-2222-4222-8222-222222222222', 'rejected', 'note interne') $$,
  'Refus'
);
select lives_ok(
  $$ select public.admin_review_proposal('e3333333-3333-4333-8333-333333333333', 'duplicate', null) $$,
  'Doublon'
);
select throws_ok(
  $$ select public.admin_review_proposal('e3333333-3333-4333-8333-333333333333', 'duplicate', null) $$,
  'P0001', 'proposal_already_reviewed',
  'Décision rejouée refusée'
);
select lives_ok(
  $$ select public.admin_review_proposal('e4444444-4444-4444-8444-444444444444', 'rejected', null) $$,
  'Refus pour une adresse non confirmée'
);
reset role;

select is(
  (select count(*)::int from public.user_notifications where user_id = 'a1111111-1111-4111-8111-111111111111'),
  3,
  'Trois notifications pour le contributeur (adresse sans tenir compte de la casse)'
);
select is(
  (select count(*)::int from public.user_notifications where user_id = 'a4444444-4444-4444-8444-444444444444'),
  0,
  'Aucune notification pour une adresse non confirmée'
);
select ok(
  not exists (
    select 1 from public.user_notifications
    where body ilike '%note interne%' or body ilike '%préciser l’accès%'
  ),
  'Ni note interne ni demande complète dans le message'
);
select is(
  (select kind from public.user_notifications where proposal_id = 'e1111111-1111-4111-8111-111111111111'),
  'proposal_changes_requested',
  'Type « précisions demandées »'
);

-- Réponse du contributeur : aucune notification ------------------------------------
update public.proposal_change_requests
set response = 'Accès par le parking nord.', response_key_hash = repeat('a', 64), responded_at = now(), closed_at = now()
where proposal_id = 'e1111111-1111-4111-8111-111111111111' and closed_at is null;
update public.proposals set state = 'submitted' where id = 'e1111111-1111-4111-8111-111111111111';
select is(
  (select count(*)::int from public.user_notifications where proposal_id = 'e1111111-1111-4111-8111-111111111111'),
  1,
  'La réponse du contributeur ne crée rien'
);

-- Publication (passage réel à approved) puis rejeu impossible -----------------------
update public.proposals set state = 'approved' where id = 'e1111111-1111-4111-8111-111111111111';
update public.proposals set state = 'approved' where id = 'e1111111-1111-4111-8111-111111111111';
select is(
  (select count(*)::int from public.user_notifications where event_key = 'proposal:e1111111-1111-4111-8111-111111111111:approved'),
  1,
  'Publication notifiée une seule fois'
);

-- Même transaction : horodatages égaux. La publication est datée après les
-- autres événements pour que l'ordre « plus récente d'abord » soit déterministe.
update public.user_notifications
set created_at = now() + interval '1 second'
where event_key = 'proposal:e1111111-1111-4111-8111-111111111111:approved';

-- Lecture par le compte ---------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a1111111-1111-4111-8111-111111111111","role":"authenticated","aal":"aal1","amr":[{"method":"password","timestamp":1}]}', true);
set local role authenticated;
select is((select public.count_my_unread_notifications()), 4, 'Compteur : 4 non lues');
select is(
  (select count(*)::int from public.list_my_notifications(null, null, 2)),
  2,
  'Pagination : taille de page respectée'
);
select is(
  (select tracking_id from public.list_my_notifications(null, null, 1)),
  'SPT-NOTIF00001',
  'La plus récente en premier, avec son numéro de suivi'
);
select ok(
  (select public.mark_my_notification_read(
    (select id from public.user_notifications where kind = 'proposal_rejected' limit 1)
  )),
  'Marquer une notification comme lue'
);
select is((select public.mark_all_my_notifications_read()), 3, 'Tout marquer comme lu');
select is((select public.count_my_unread_notifications()), 0, 'Compteur à zéro');
reset role;

-- Isolation ---------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a2222222-2222-4222-8222-222222222222","role":"authenticated","aal":"aal1"}', true);
set local role authenticated;
select is((select count(*)::int from public.user_notifications), 0, 'Un autre compte ne voit rien');
select is(
  (select public.mark_my_notification_read((select id from public.list_my_notifications(null, null, 1)))),
  false,
  'Aucune notification d’un autre compte accessible'
);
reset role;

-- Session de récupération refusée ------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"a1111111-1111-4111-8111-111111111111","role":"authenticated","aal":"aal1","amr":[{"method":"recovery","timestamp":1}]}', true);
set local role authenticated;
select throws_ok(
  $$ select public.count_my_unread_notifications() $$,
  'P0001', 'not_authenticated',
  'Session de récupération refusée'
);
reset role;

-- Suppression du compte ---------------------------------------------------------------
delete from auth.users where id = 'a1111111-1111-4111-8111-111111111111';
select is((select count(*)::int from public.user_notifications), 0, 'Notifications supprimées avec le compte');

select * from finish();
rollback;
