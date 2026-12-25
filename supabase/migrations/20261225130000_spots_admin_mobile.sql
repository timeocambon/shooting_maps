-- Modification, création et suppression définitive de spots depuis
-- l'administration mobile.
--
-- Les fonctions du site restent inchangées et sont réutilisées :
-- admin_update_spot, admin_set_spot_address, admin_create_spot. Elles ne
-- comparent aucune version, n'empêchent pas une création en double après
-- une coupure, et admin_delete_spot n'est ni rejouable ni reprenable pour
-- le nettoyage des fichiers. Cette migration ajoute :
--
-- 1. admin_update_spot_checked : version (updated_at) comparée sous verrou
--    (« conflict » si le spot a changé ailleurs, rien n'est écrit) ; un spot
--    sensible (statut « sensible » ou emplacement « sensible ») ne peut pas
--    passer en position exacte ; puis admin_update_spot et
--    admin_set_spot_address dans la même transaction (mêmes contrôles, même
--    journal que le site).
-- 2. private.spot_creation_requests + admin_create_spot_once : clé de
--    demande stable ; un nouvel envoi après une coupure renvoie le spot déjà
--    créé, sans doublon. État initial : celui du site (publié).
-- 3. private.spot_deletion_requests + admin_delete_spot_checked : réservé
--    aux administrateurs (comme le site), version comparée sous verrou, trace
--    « permanently_deleted », demande et suppression dans la même
--    transaction ; rejeu = même résultat, sans seconde trace. Chemins des
--    fichiers lus en base. admin_spot_deletion_status relit le résultat sans
--    jamais supprimer ; admin_record_spot_deletion_cleanup enregistre l'état
--    du nettoyage du stockage pour le reprendre sans rejouer la suppression.
--
-- Migration additive.

-- 1. Modification avec version ---------------------------------------------------

create or replace function public.admin_update_spot_checked(
  p_spot_id uuid,
  p_expected_updated_at timestamptz,
  p_name text,
  p_address text,
  p_latitude double precision,
  p_longitude double precision,
  p_municipality text,
  p_postal_code text,
  p_short_description text,
  p_category_slugs text[],
  p_best_times text[],
  p_light_orientation text,
  p_access_level text,
  p_parking text,
  p_walking_approach text,
  p_surface_type text,
  p_attendance text,
  p_location_status text,
  p_display_precision text,
  p_warnings text[],
  p_mark_verified boolean default false
)
returns table (outcome text, current_version timestamptz, spot_slug text)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  selected public.spots%rowtype;
  slug text;
  next_version timestamptz;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_expected_updated_at is null then
    raise exception 'invalid_version';
  end if;

  select * into selected from public.spots s where s.id = p_spot_id for update;
  if selected.id is null then
    raise exception 'spot_not_found';
  end if;
  if selected.updated_at <> p_expected_updated_at then
    return query select 'conflict'::text, selected.updated_at, selected.slug;
    return;
  end if;
  -- Jamais de position exacte pour un spot sensible.
  if p_display_precision = 'exact'
    and (selected.publication_state = 'sensitive' or p_location_status = 'sensitive') then
    raise exception 'sensitive_precision';
  end if;

  slug := public.admin_update_spot(
    p_spot_id, p_name, p_latitude, p_longitude, p_municipality, p_postal_code,
    p_short_description, p_category_slugs, p_best_times, p_light_orientation,
    p_access_level, p_parking, p_walking_approach, p_surface_type, p_attendance,
    p_location_status, p_display_precision, p_warnings, p_mark_verified
  );
  perform public.admin_set_spot_address(p_spot_id, p_address);

  select s.updated_at into next_version from public.spots s where s.id = p_spot_id;
  return query select 'saved'::text, next_version, slug;
end;
$$;

revoke all on function public.admin_update_spot_checked(uuid, timestamptz, text, text, double precision, double precision, text, text, text, text[], text[], text, text, text, text, text, text, text, text, text[], boolean) from public, anon;
grant execute on function public.admin_update_spot_checked(uuid, timestamptz, text, text, double precision, double precision, text, text, text, text[], text[], text, text, text, text, text, text, text, text, text[], boolean) to authenticated;

-- 2. Création sans doublon --------------------------------------------------------

create table if not exists private.spot_creation_requests (
  request_key uuid primary key,
  actor_user_id uuid,
  spot_id uuid,
  spot_slug text not null,
  created_at timestamptz not null default now()
);
revoke all on private.spot_creation_requests from public, anon, authenticated;

create or replace function public.admin_create_spot_once(
  p_request_key uuid,
  p_name text,
  p_slug text,
  p_address text,
  p_latitude double precision,
  p_longitude double precision,
  p_municipality text,
  p_postal_code text,
  p_short_description text,
  p_category_slug text,
  p_best_time text,
  p_access_level text,
  p_parking text,
  p_walking_approach text,
  p_surface_type text,
  p_attendance text,
  p_location_status text,
  p_display_precision text,
  p_warnings text[] default '{}'
)
returns table (outcome text, spot_id uuid, spot_slug text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous private.spot_creation_requests%rowtype;
  created uuid;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_request_key is null then
    raise exception 'invalid_request';
  end if;
  if p_display_precision = 'exact' and p_location_status = 'sensitive' then
    raise exception 'sensitive_precision';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('spot_creation:' || p_request_key::text, 0));
  select * into previous from private.spot_creation_requests r where r.request_key = p_request_key;
  if previous.request_key is not null then
    if previous.actor_user_id is distinct from auth.uid() then
      raise exception 'request_key_conflict';
    end if;
    return query select 'existing'::text, previous.spot_id, previous.spot_slug;
    return;
  end if;

  created := public.admin_create_spot(
    p_name, p_slug, p_latitude, p_longitude, p_municipality, p_postal_code,
    p_short_description, p_category_slug, p_best_time, p_access_level, p_parking,
    p_walking_approach, p_surface_type, p_attendance, p_location_status,
    p_display_precision, p_warnings
  );
  perform public.admin_set_spot_address(created, p_address);

  insert into private.spot_creation_requests (request_key, actor_user_id, spot_id, spot_slug)
  values (p_request_key, auth.uid(), created, p_slug);

  return query select 'created'::text, created, p_slug;
end;
$$;

revoke all on function public.admin_create_spot_once(uuid, text, text, text, double precision, double precision, text, text, text, text, text, text, text, text, text, text, text, text, text[]) from public, anon;
grant execute on function public.admin_create_spot_once(uuid, text, text, text, double precision, double precision, text, text, text, text, text, text, text, text, text, text, text, text, text[]) to authenticated;

-- 3. Suppression définitive vérifiée et rejouable -----------------------------------

create table if not exists private.spot_deletion_requests (
  request_key uuid primary key,
  spot_id uuid not null,
  actor_user_id uuid,
  spot_name text not null,
  spot_slug text not null,
  original_paths text[] not null default '{}',
  published_paths text[] not null default '{}',
  cleanup_state text not null default 'pending'
    check (cleanup_state in ('pending', 'done', 'incomplete')),
  remaining_original text[] not null default '{}',
  remaining_published text[] not null default '{}',
  deleted_at timestamptz not null default now(),
  cleanup_updated_at timestamptz
);
create index if not exists spot_deletion_requests_spot_idx on private.spot_deletion_requests (spot_id);
revoke all on private.spot_deletion_requests from public, anon, authenticated;

create or replace function private.spot_deleted_elsewhere(p_spot_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.moderation_actions ma
    where ma.entity_type = 'spot'
      and ma.entity_id = p_spot_id::text
      and ma.action = 'permanently_deleted'
  );
$$;
revoke all on function private.spot_deleted_elsewhere(uuid) from public, anon, authenticated;

create or replace function public.admin_delete_spot_checked(
  p_spot_id uuid,
  p_expected_updated_at timestamptz,
  p_request_key uuid
)
returns table (
  outcome text,
  replayed boolean,
  spot_slug text,
  original_paths text[],
  published_paths text[],
  cleanup_state text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous private.spot_deletion_requests%rowtype;
  selected public.spots%rowtype;
  originals text[];
  published text[];
begin
  if not private.is_administrator() then
    raise exception 'forbidden';
  end if;
  if p_spot_id is null or p_request_key is null or p_expected_updated_at is null then
    raise exception 'invalid_request';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('spot_deletion:' || p_request_key::text, 0));
  select * into previous from private.spot_deletion_requests r where r.request_key = p_request_key;
  if previous.request_key is not null then
    if previous.spot_id <> p_spot_id then
      raise exception 'request_key_conflict';
    end if;
    return query select 'deleted'::text, true, previous.spot_slug,
      case when previous.cleanup_state = 'pending' then previous.original_paths else previous.remaining_original end,
      case when previous.cleanup_state = 'pending' then previous.published_paths else previous.remaining_published end,
      previous.cleanup_state;
    return;
  end if;

  select * into selected from public.spots s where s.id = p_spot_id for update;
  if selected.id is null then
    return query select
      case when private.spot_deleted_elsewhere(p_spot_id) then 'deleted_by_other' else 'not_found' end,
      false, null::text, '{}'::text[], '{}'::text[], null::text;
    return;
  end if;
  if selected.updated_at <> p_expected_updated_at then
    return query select 'modified'::text, false, selected.slug, '{}'::text[], '{}'::text[], null::text;
    return;
  end if;

  select
    coalesce(array_agg(sp.original_object_path) filter (where sp.original_object_path is not null), '{}'::text[]),
    coalesce(array_agg(sp.published_object_path) filter (where sp.published_object_path is not null), '{}'::text[])
  into originals, published
  from public.spot_photos sp
  where sp.spot_id = selected.id;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, details
  ) values (
    auth.uid(), 'spot', selected.id::text, 'permanently_deleted',
    selected.publication_state::text,
    jsonb_build_object('name', selected.name, 'slug', selected.slug,
      'request_key', p_request_key, 'source', 'mobile')
  );

  insert into private.spot_deletion_requests (
    request_key, spot_id, actor_user_id, spot_name, spot_slug, original_paths, published_paths
  ) values (
    p_request_key, selected.id, auth.uid(), selected.name, selected.slug, originals, published
  );

  delete from public.spots s where s.id = selected.id;

  return query select 'deleted'::text, false, selected.slug, originals, published, 'pending'::text;
end;
$$;

revoke all on function public.admin_delete_spot_checked(uuid, timestamptz, uuid) from public, anon;
grant execute on function public.admin_delete_spot_checked(uuid, timestamptz, uuid) to authenticated;

-- Résultat d'une demande après une coupure : ne supprime jamais.
create or replace function public.admin_spot_deletion_status(
  p_spot_id uuid,
  p_expected_updated_at timestamptz,
  p_request_key uuid
)
returns table (
  result text,
  spot_slug text,
  original_paths text[],
  published_paths text[],
  cleanup_state text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous private.spot_deletion_requests%rowtype;
  selected public.spots%rowtype;
begin
  if not private.is_administrator() then
    raise exception 'forbidden';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('spot_deletion:' || p_request_key::text, 0));
  select * into previous from private.spot_deletion_requests r where r.request_key = p_request_key;
  if previous.request_key is not null then
    if previous.spot_id <> p_spot_id then
      raise exception 'request_key_conflict';
    end if;
    return query select 'deleted'::text, previous.spot_slug,
      case when previous.cleanup_state = 'pending' then previous.original_paths else previous.remaining_original end,
      case when previous.cleanup_state = 'pending' then previous.published_paths else previous.remaining_published end,
      previous.cleanup_state;
    return;
  end if;
  select * into selected from public.spots s where s.id = p_spot_id;
  if selected.id is null then
    return query select
      case when private.spot_deleted_elsewhere(p_spot_id) then 'deleted_by_other' else 'unknown' end,
      null::text, '{}'::text[], '{}'::text[], null::text;
    return;
  end if;
  return query select
    case when selected.updated_at = p_expected_updated_at then 'not_applied' else 'modified' end,
    selected.slug, '{}'::text[], '{}'::text[], null::text;
end;
$$;

revoke all on function public.admin_spot_deletion_status(uuid, timestamptz, uuid) from public, anon;
grant execute on function public.admin_spot_deletion_status(uuid, timestamptz, uuid) to authenticated;

-- État du nettoyage (chemins restants limités au dossier du spot supprimé).
create or replace function public.admin_record_spot_deletion_cleanup(
  p_request_key uuid,
  p_remaining_original text[],
  p_remaining_published text[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  previous private.spot_deletion_requests%rowtype;
  originals text[];
  published text[];
  finished boolean;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  select * into previous from private.spot_deletion_requests r where r.request_key = p_request_key for update;
  if previous.request_key is null then
    raise exception 'request_not_found';
  end if;
  select coalesce(array_agg(distinct p), '{}'::text[]) into originals
  from unnest(coalesce(p_remaining_original, '{}'::text[])) p
  where p = any(previous.original_paths);
  select coalesce(array_agg(distinct p), '{}'::text[]) into published
  from unnest(coalesce(p_remaining_published, '{}'::text[])) p
  where p = any(previous.published_paths);
  finished := cardinality(originals) = 0 and cardinality(published) = 0;
  update private.spot_deletion_requests r
  set cleanup_state = case when finished then 'done' else 'incomplete' end,
      remaining_original = originals,
      remaining_published = published,
      cleanup_updated_at = now()
  where r.request_key = previous.request_key;
  return case when finished then 'done' else 'incomplete' end;
end;
$$;

revoke all on function public.admin_record_spot_deletion_cleanup(uuid, text[], text[]) from public, anon;
grant execute on function public.admin_record_spot_deletion_cleanup(uuid, text[], text[]) to authenticated;
