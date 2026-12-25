-- Suppression définitive d'une fiche photographe depuis l'administration
-- mobile, avec version affichée, clé de demande et reprise du nettoyage.
--
-- admin_delete_photographer (site) reste inchangée. Elle ne vérifie aucune
-- version, n'a pas de clé de demande et ne conserve rien pour reprendre le
-- nettoyage du stockage. Cette migration ajoute :
--
-- 1. private.photographer_deletion_requests : une ligne par demande de
--    suppression aboutie (clé de demande, fiche, modérateur, chemins validés
--    à nettoyer, état du nettoyage). Schéma privé : lu et écrit uniquement
--    par les fonctions ci-dessous.
-- 2. private.photographer_admin_version / public.admin_photographer_version :
--    version affichée de la fiche, qui change à toute modification de la
--    fiche (updated_at) ou de son portfolio (ajout, retrait, ordre, statut ou
--    version de modération des photos).
-- 3. public.admin_delete_photographer_checked : sous verrous (clé de demande,
--    portfolio, fiche), retrouve le résultat d'une demande rejouée sans
--    seconde trace, refuse une version périmée, puis enregistre dans la même
--    transaction la trace du journal, la demande et la suppression (photos et
--    avis par cascade ; le compte du photographe est conservé).
-- 4. public.admin_photographer_deletion_status : lecture du résultat d'une
--    demande après une coupure, sans jamais supprimer.
-- 5. public.admin_record_photographer_deletion_cleanup : état du nettoyage
--    du stockage, fait par le serveur après la suppression.
--
-- Une fiche introuvable ne suffit pas à prouver qu'une demande a abouti :
-- seul l'enregistrement de la clé de demande le prouve. Une suppression par
-- une autre personne est reconnue grâce au journal.
--
-- Migration additive. Dépend de 20261217110000 (moderation_version).

create table if not exists private.photographer_deletion_requests (
  request_key uuid primary key,
  photographer_id uuid not null,
  actor_user_id uuid,
  photographer_name text not null,
  photographer_slug text not null,
  object_paths text[] not null default '{}',
  -- pending : nettoyage pas encore fait ; done : terminé ; incomplete :
  -- échec partiel, `remaining_paths` contient les chemins à reprendre.
  cleanup_state text not null default 'pending'
    check (cleanup_state in ('pending', 'done', 'incomplete')),
  remaining_paths text[] not null default '{}',
  deleted_at timestamptz not null default now(),
  cleanup_updated_at timestamptz
);

create index if not exists photographer_deletion_requests_photographer_idx
  on private.photographer_deletion_requests (photographer_id);

revoke all on private.photographer_deletion_requests from public, anon, authenticated;

-- Version affichée : fiche + portfolio. Époque en microsecondes pour ne pas
-- dépendre du fuseau horaire de la session.
create or replace function private.photographer_admin_version(p_photographer_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select
    (extract(epoch from p.updated_at) * 1000000)::bigint::text
    || ':'
    || coalesce(
      (
        select md5(string_agg(
          ph.id::text || '/' || ph.display_order::text || '/'
            || ph.moderation_state::text || '/' || ph.moderation_version::text,
          ',' order by ph.id
        ))
        from public.photographer_photos ph
        where ph.photographer_id = p.id
      ),
      'empty'
    )
  from public.photographers p
  where p.id = p_photographer_id;
$$;

revoke all on function private.photographer_admin_version(uuid) from public, anon, authenticated;

create or replace function public.admin_photographer_version(p_photographer_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  return private.photographer_admin_version(p_photographer_id);
end;
$$;

revoke all on function public.admin_photographer_version(uuid) from public, anon;
grant execute on function public.admin_photographer_version(uuid) to authenticated;

-- Une suppression de cette fiche est-elle tracée dans le journal (autre
-- modérateur, site, propriétaire) ?
create or replace function private.photographer_deleted_elsewhere(p_photographer_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.moderation_actions ma
    where ma.entity_type = 'photographer'
      and ma.entity_id = p_photographer_id::text
      and ma.action in ('deleted', 'owner_deleted')
  );
$$;

revoke all on function private.photographer_deleted_elsewhere(uuid) from public, anon, authenticated;

create or replace function public.admin_delete_photographer_checked(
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
  previous private.photographer_deletion_requests%rowtype;
  target public.photographers%rowtype;
  paths text[];
  current_version text;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_photographer_id is null or p_request_key is null
    or p_expected_version is null or char_length(p_expected_version) > 200 then
    raise exception 'invalid_request';
  end if;

  -- 1. Demande rejouée : même clé → même résultat, aucune seconde trace.
  perform pg_advisory_xact_lock(hashtextextended('photographer_deletion:' || p_request_key::text, 0));
  select * into previous
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key;
  if previous.request_key is not null then
    if previous.photographer_id <> p_photographer_id then
      raise exception 'request_key_conflict';
    end if;
    return query select 'deleted'::text, true, previous.remaining_paths
      || case when previous.cleanup_state = 'pending' then previous.object_paths else '{}'::text[] end,
      previous.cleanup_state, previous.photographer_slug;
    return;
  end if;

  -- 2. Coordination avec les écritures du portfolio (même verrou que l'ajout,
  --    le retrait et l'ordre des photos), puis verrou de la fiche.
  perform pg_advisory_xact_lock(hashtextextended('photographer_photos:' || p_photographer_id::text, 0));
  select * into target
  from public.photographers p
  where p.id = p_photographer_id
  for update;

  if target.id is null then
    -- Introuvable : supprimée ailleurs (journal) ou résultat inconnu.
    return query select
      case when private.photographer_deleted_elsewhere(p_photographer_id)
        then 'deleted_by_other' else 'not_found' end,
      false, '{}'::text[], null::text, null::text;
    return;
  end if;

  perform 1 from public.photographer_photos ph where ph.photographer_id = target.id for update;

  -- 3. Version affichée périmée : rien n'est supprimé.
  current_version := private.photographer_admin_version(target.id);
  if current_version is distinct from p_expected_version then
    return query select 'modified'::text, false, '{}'::text[], null::text, target.slug;
    return;
  end if;

  -- 4. Chemins de stockage validés pour cette fiche uniquement.
  select coalesce(array_agg(ph.object_path order by ph.display_order), '{}'::text[])
  into paths
  from public.photographer_photos ph
  where ph.photographer_id = target.id
    and ph.object_path ~ ('^photographers/' || target.id::text || '/[^/]+$');

  -- 5. Trace, demande et suppression dans la même transaction.
  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, details
  ) values (
    auth.uid(),
    'photographer',
    target.id::text,
    'deleted',
    target.publication_state::text,
    jsonb_build_object(
      'name', target.name,
      'slug', target.slug,
      'email', target.contact_email,
      'request_key', p_request_key,
      'source', 'mobile'
    )
  );

  insert into private.photographer_deletion_requests (
    request_key, photographer_id, actor_user_id, photographer_name, photographer_slug, object_paths
  ) values (
    p_request_key, target.id, auth.uid(), target.name, target.slug, paths
  );

  -- Photos et avis disparaissent par cascade ; le compte (auth.users) reste.
  delete from public.photographers p where p.id = target.id;

  return query select 'deleted'::text, false, paths, 'pending'::text, target.slug;
end;
$$;

revoke all on function public.admin_delete_photographer_checked(uuid, text, uuid) from public, anon;
grant execute on function public.admin_delete_photographer_checked(uuid, text, uuid) to authenticated;

-- Résultat d'une demande après une coupure. Ne supprime jamais. Attend la
-- fin d'une demande encore en cours avec la même clé.
create or replace function public.admin_photographer_deletion_status(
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
  previous private.photographer_deletion_requests%rowtype;
  current_version text;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_photographer_id is null or p_request_key is null or p_expected_version is null then
    raise exception 'invalid_request';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('photographer_deletion:' || p_request_key::text, 0));
  select * into previous
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key;

  if previous.request_key is not null then
    if previous.photographer_id <> p_photographer_id then
      raise exception 'request_key_conflict';
    end if;
    return query select 'deleted'::text, previous.remaining_paths
      || case when previous.cleanup_state = 'pending' then previous.object_paths else '{}'::text[] end,
      previous.cleanup_state, previous.photographer_slug;
    return;
  end if;

  current_version := private.photographer_admin_version(p_photographer_id);
  if current_version is null then
    return query select
      case when private.photographer_deleted_elsewhere(p_photographer_id)
        then 'deleted_by_other' else 'unknown' end,
      '{}'::text[], null::text, null::text;
    return;
  end if;

  return query select
    case when current_version = p_expected_version then 'not_applied' else 'modified' end,
    '{}'::text[], null::text, null::text;
end;
$$;

revoke all on function public.admin_photographer_deletion_status(uuid, text, uuid) from public, anon;
grant execute on function public.admin_photographer_deletion_status(uuid, text, uuid) to authenticated;

-- État du nettoyage du stockage après la suppression. Les chemins restants
-- doivent appartenir à cette fiche.
create or replace function public.admin_record_photographer_deletion_cleanup(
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
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;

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

revoke all on function public.admin_record_photographer_deletion_cleanup(uuid, text[]) from public, anon;
grant execute on function public.admin_record_photographer_deletion_cleanup(uuid, text[]) to authenticated;
