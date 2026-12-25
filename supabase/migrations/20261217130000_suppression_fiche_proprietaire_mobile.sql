-- Suppression de sa propre fiche photographe depuis l'application, avec
-- version confirmée, clé de demande et reprise du nettoyage. Le compte
-- Spotride est conservé.
--
-- delete_my_photographer_profile (site, suppression du compte entier) reste
-- inchangée. Elle ne vérifie aucune version et n'a pas de clé de demande.
-- Cette migration réutilise la table de reprise de la suppression par
-- l'équipe (20261217120000) :
--
-- 1. private.photographer_deletion_requests.origin : 'staff' ou 'owner'.
-- 2. public.get_my_photographer_deletion_target : fiche du compte (session
--    normale), avec son nom exact, son nombre de photos et sa version
--    (fiche + portfolio) à confirmer.
-- 3. public.delete_my_photographer_profile_checked : propriétaire en session
--    normale (jamais une session de récupération) ; l'identifiant transmis
--    confirme la fiche visée et ne permet jamais de choisir celle d'un autre
--    compte. Sous verrous (clé, compte, portfolio, fiche) : rejeu = même
--    résultat sans seconde trace ; propriété et version vérifiées ; trace
--    « owner_deleted », demande et suppression dans la même transaction.
-- 4. public.my_photographer_deletion_status : résultat d'une demande après
--    une coupure, sans jamais supprimer, limité aux demandes du compte.
-- 5. public.service_record_photographer_deletion_cleanup : état du
--    nettoyage du stockage, réservé au rôle de service (serveur du site).
--
-- Une fiche introuvable ne suffit pas à prouver la réussite : seule la clé
-- de demande enregistrée pour ce compte le prouve. Une nouvelle fiche créée
-- entre-temps a un autre identifiant et n'est jamais visée par une relance.
--
-- Migration additive. Dépend de 20261217120000.

alter table private.photographer_deletion_requests
  add column if not exists origin text not null default 'staff';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'photographer_deletion_requests_origin_check'
  ) then
    alter table private.photographer_deletion_requests
      add constraint photographer_deletion_requests_origin_check
      check (origin in ('staff', 'owner'));
  end if;
end;
$$;

create or replace function public.get_my_photographer_deletion_target()
returns table (
  photographer_id uuid,
  photographer_name text,
  photo_count integer,
  deletion_version text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
begin
  return query
  select
    p.id,
    p.name,
    (select count(*)::integer from public.photographer_photos ph where ph.photographer_id = p.id),
    private.photographer_admin_version(p.id)
  from public.photographers p
  where p.owner_user_id = reader
  order by p.created_at
  limit 1;
end;
$$;

revoke all on function public.get_my_photographer_deletion_target() from public, anon;
grant execute on function public.get_my_photographer_deletion_target() to authenticated;

create or replace function public.delete_my_photographer_profile_checked(
  p_photographer_id uuid,
  p_expected_version text,
  p_request_key uuid
)
returns table (
  outcome text,
  replayed boolean,
  object_paths text[],
  cleanup_state text,
  photographer_slug text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  previous private.photographer_deletion_requests%rowtype;
  target public.photographers%rowtype;
  paths text[];
begin
  if p_photographer_id is null or p_request_key is null
    or p_expected_version is null or char_length(p_expected_version) > 200 then
    raise exception 'invalid_request';
  end if;

  -- 1. Demande rejouée : même clé, même compte, même fiche → même résultat.
  perform pg_advisory_xact_lock(hashtextextended('photographer_deletion:' || p_request_key::text, 0));
  select * into previous
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key;
  if previous.request_key is not null then
    if previous.origin <> 'owner'
      or previous.actor_user_id is distinct from reader
      or previous.photographer_id <> p_photographer_id then
      raise exception 'request_key_conflict';
    end if;
    return query select 'deleted'::text, true, previous.remaining_paths
      || case when previous.cleanup_state = 'pending' then previous.object_paths else '{}'::text[] end,
      previous.cleanup_state, previous.photographer_slug;
    return;
  end if;

  -- 2. Mêmes verrous que la création, le rattachement et le portfolio.
  perform pg_advisory_xact_lock(hashtextextended('photographer_owner:' || reader::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('photographer_photos:' || p_photographer_id::text, 0));
  select * into target
  from public.photographers p
  where p.id = p_photographer_id
  for update;

  if target.id is null then
    return query select
      case when private.photographer_deleted_elsewhere(p_photographer_id)
        then 'deleted_elsewhere' else 'not_found' end,
      false, '{}'::text[], null::text, null::text;
    return;
  end if;

  -- 3. La fiche confirmée doit encore appartenir à ce compte.
  if target.owner_user_id is distinct from reader then
    return query select 'not_owner'::text, false, '{}'::text[], null::text, null::text;
    return;
  end if;

  perform 1 from public.photographer_photos ph where ph.photographer_id = target.id for update;

  -- 4. Version confirmée par l'utilisateur.
  if private.photographer_admin_version(target.id) is distinct from p_expected_version then
    return query select 'modified'::text, false, '{}'::text[], null::text, target.slug;
    return;
  end if;

  select coalesce(array_agg(ph.object_path order by ph.display_order), '{}'::text[])
  into paths
  from public.photographer_photos ph
  where ph.photographer_id = target.id
    and ph.object_path ~ ('^photographers/' || target.id::text || '/[^/]+$');

  -- 5. Trace, demande et suppression dans la même transaction.
  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, details
  ) values (
    reader,
    'photographer',
    target.id::text,
    'owner_deleted',
    target.publication_state::text,
    jsonb_build_object(
      'name', target.name,
      'slug', target.slug,
      'request_key', p_request_key,
      'source', 'mobile'
    )
  );

  insert into private.photographer_deletion_requests (
    request_key, photographer_id, actor_user_id, photographer_name, photographer_slug,
    object_paths, origin
  ) values (
    p_request_key, target.id, reader, target.name, target.slug, paths, 'owner'
  );

  -- Photos et avis par cascade ; compte, favoris et profil conservés.
  delete from public.photographers p where p.id = target.id;

  return query select 'deleted'::text, false, paths, 'pending'::text, target.slug;
end;
$$;

revoke all on function public.delete_my_photographer_profile_checked(uuid, text, uuid) from public, anon;
grant execute on function public.delete_my_photographer_profile_checked(uuid, text, uuid) to authenticated;

create or replace function public.my_photographer_deletion_status(
  p_photographer_id uuid,
  p_expected_version text,
  p_request_key uuid
)
returns table (
  result text,
  object_paths text[],
  cleanup_state text,
  photographer_slug text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  previous private.photographer_deletion_requests%rowtype;
  target public.photographers%rowtype;
begin
  if p_photographer_id is null or p_request_key is null or p_expected_version is null then
    raise exception 'invalid_request';
  end if;

  -- Attend la fin d'une demande encore en cours avec la même clé.
  perform pg_advisory_xact_lock(hashtextextended('photographer_deletion:' || p_request_key::text, 0));
  select * into previous
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key;

  if previous.request_key is not null then
    if previous.origin <> 'owner'
      or previous.actor_user_id is distinct from reader
      or previous.photographer_id <> p_photographer_id then
      raise exception 'request_key_conflict';
    end if;
    return query select 'deleted'::text, previous.remaining_paths
      || case when previous.cleanup_state = 'pending' then previous.object_paths else '{}'::text[] end,
      previous.cleanup_state, previous.photographer_slug;
    return;
  end if;

  select * into target from public.photographers p where p.id = p_photographer_id;
  if target.id is null then
    return query select
      case when private.photographer_deleted_elsewhere(p_photographer_id)
        then 'deleted_elsewhere' else 'unknown' end,
      '{}'::text[], null::text, null::text;
    return;
  end if;
  if target.owner_user_id is distinct from reader then
    return query select 'not_owner'::text, '{}'::text[], null::text, null::text;
    return;
  end if;

  return query select
    case when private.photographer_admin_version(target.id) = p_expected_version
      then 'not_applied' else 'modified' end,
    '{}'::text[], null::text, null::text;
end;
$$;

revoke all on function public.my_photographer_deletion_status(uuid, text, uuid) from public, anon;
grant execute on function public.my_photographer_deletion_status(uuid, text, uuid) to authenticated;

-- État du nettoyage, écrit par le serveur du site avec la clé de service
-- (le propriétaire n'a plus de droit de suppression sur le dossier une fois
-- la fiche supprimée). Chemins restants limités au dossier de la fiche.
create or replace function public.service_record_photographer_deletion_cleanup(
  p_request_key uuid,
  p_remaining_paths text[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous private.photographer_deletion_requests%rowtype;
  remaining text[];
begin
  select * into previous
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key
  for update;
  if previous.request_key is null then
    raise exception 'request_not_found';
  end if;

  select coalesce(array_agg(distinct path), '{}'::text[]) into remaining
  from unnest(coalesce(p_remaining_paths, '{}'::text[])) as path
  where path ~ ('^photographers/' || previous.photographer_id::text || '/[^/]+$');

  update private.photographer_deletion_requests r
  set cleanup_state = case when cardinality(remaining) = 0 then 'done' else 'incomplete' end,
      remaining_paths = remaining,
      cleanup_updated_at = now()
  where r.request_key = previous.request_key;

  return case when cardinality(remaining) = 0 then 'done' else 'incomplete' end;
end;
$$;

revoke all on function public.service_record_photographer_deletion_cleanup(uuid, text[])
  from public, anon, authenticated;
grant execute on function public.service_record_photographer_deletion_cleanup(uuid, text[])
  to service_role;
