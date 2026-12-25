-- Reprise automatique du nettoyage du stockage après la suppression d'une
-- fiche photographe (suppressions mobiles par l'équipe et par le
-- propriétaire).
--
-- private.photographer_deletion_requests sert de file de reprise. Une demande
-- n'existe que si la suppression en base est confirmée (même transaction que
-- la suppression). La reprise ne porte que sur les fichiers : elle ne
-- supprime jamais de fiche et n'écrit jamais dans moderation_actions.
--
-- Coordination (tâche planifiée et routes mobiles) par bail :
-- - une tentative « prend » une demande (`cleanup_lease_token`,
--   `cleanup_lease_until`) ; une autre tentative ne peut pas la prendre tant
--   que le bail court ;
-- - une tentative interrompue libère la demande automatiquement à
--   l'expiration du bail ;
-- - le résultat n'est enregistré que par le détenteur du bail courant : une
--   tentative périmée ne peut pas écraser un résultat plus récent ;
-- - après un échec, la demande attend (`cleanup_next_attempt_at`) selon un
--   délai croissant (15 min, 30 min, 1 h… jusqu'à 24 h).
-- Une demande n'est prise que si la fiche n'existe plus.
--
-- Fonctions réservées au rôle de service (serveur du site) ou à l'équipe
-- (route de suppression par un modérateur, qui nettoie avec sa session).
-- admin_record_photographer_deletion_cleanup et
-- service_record_photographer_deletion_cleanup ne sont plus appelées par le
-- code : elles sont désormais refusées pour ne jamais contourner le bail.
--
-- Migration additive. Dépend de 20261217120000 et 20261217130000.

alter table private.photographer_deletion_requests
  add column if not exists cleanup_attempts integer not null default 0,
  add column if not exists cleanup_next_attempt_at timestamptz not null default now(),
  add column if not exists cleanup_lease_token uuid,
  add column if not exists cleanup_lease_until timestamptz,
  add column if not exists cleanup_last_error_at timestamptz;

create index if not exists photographer_deletion_requests_cleanup_queue_idx
  on private.photographer_deletion_requests (cleanup_next_attempt_at)
  where cleanup_state in ('pending', 'incomplete');

-- Appelant autorisé : rôle de service ou membre de l'équipe.
create or replace function private.may_run_photographer_cleanup()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(auth.role(), '') = 'service_role' or private.is_staff();
$$;

revoke all on function private.may_run_photographer_cleanup() from public, anon, authenticated;

-- Délai avant la prochaine tentative après `attempts` échecs.
create or replace function private.photographer_cleanup_backoff(attempts integer)
returns interval
language sql
immutable
set search_path = ''
as $$
  select least(
    interval '24 hours',
    interval '15 minutes' * power(2, greatest(0, least(coalesce(attempts, 1) - 1, 10)))
  );
$$;

revoke all on function private.photographer_cleanup_backoff(integer) from public, anon, authenticated;

-- Prise d'une demande précise (routes mobiles, juste après la suppression).
-- status : claimed (bail obtenu) ; done (déjà nettoyée) ; busy (bail tenu
-- ailleurs) ; not_found (clé inconnue) ; fiche_exists (fiche encore présente,
-- aucun nettoyage).
create or replace function public.claim_photographer_cleanup(
  p_request_key uuid,
  p_lease_seconds integer default 120
)
returns table (
  status text,
  lease_token uuid,
  photographer_id uuid,
  object_paths text[]
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected private.photographer_deletion_requests%rowtype;
  token uuid := extensions.gen_random_uuid();
begin
  if not private.may_run_photographer_cleanup() then
    raise exception 'forbidden';
  end if;

  select * into selected
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key
  for update;

  if selected.request_key is null then
    return query select 'not_found'::text, null::uuid, null::uuid, '{}'::text[];
    return;
  end if;
  if selected.cleanup_state = 'done' then
    return query select 'done'::text, null::uuid, selected.photographer_id, '{}'::text[];
    return;
  end if;
  if selected.cleanup_lease_until is not null and selected.cleanup_lease_until > now() then
    return query select 'busy'::text, null::uuid, selected.photographer_id, '{}'::text[];
    return;
  end if;
  if exists (select 1 from public.photographers p where p.id = selected.photographer_id) then
    return query select 'fiche_exists'::text, null::uuid, selected.photographer_id, '{}'::text[];
    return;
  end if;

  update private.photographer_deletion_requests r
  set cleanup_lease_token = token,
      cleanup_lease_until = now() + make_interval(secs => greatest(30, least(coalesce(p_lease_seconds, 120), 900))),
      cleanup_attempts = r.cleanup_attempts + 1
  where r.request_key = selected.request_key;

  return query select 'claimed'::text, token, selected.photographer_id,
    selected.object_paths || selected.remaining_paths;
end;
$$;

revoke all on function public.claim_photographer_cleanup(uuid, integer) from public, anon;
grant execute on function public.claim_photographer_cleanup(uuid, integer) to authenticated, service_role;

-- Prise d'un lot (tâche planifiée) : demandes à reprendre, échéance passée,
-- sans bail en cours, fiche absente. SKIP LOCKED : deux passages simultanés
-- ne prennent jamais la même demande.
create or replace function public.service_claim_photographer_cleanups(
  p_limit integer default 10,
  p_lease_seconds integer default 300
)
returns table (
  request_key uuid,
  lease_token uuid,
  photographer_id uuid,
  object_paths text[]
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'forbidden';
  end if;

  return query
  with candidates as (
    select r.request_key
    from private.photographer_deletion_requests r
    where r.cleanup_state in ('pending', 'incomplete')
      and r.cleanup_next_attempt_at <= now()
      and (r.cleanup_lease_until is null or r.cleanup_lease_until <= now())
      and not exists (select 1 from public.photographers p where p.id = r.photographer_id)
    order by r.cleanup_next_attempt_at, r.deleted_at
    limit greatest(1, least(coalesce(p_limit, 10), 50))
    for update of r skip locked
  )
  update private.photographer_deletion_requests r
  set cleanup_lease_token = extensions.gen_random_uuid(),
      cleanup_lease_until = now() + make_interval(secs => greatest(60, least(coalesce(p_lease_seconds, 300), 900))),
      cleanup_attempts = r.cleanup_attempts + 1
  from candidates c
  where r.request_key = c.request_key
  returning r.request_key, r.cleanup_lease_token, r.photographer_id,
    r.object_paths || r.remaining_paths;
end;
$$;

revoke all on function public.service_claim_photographer_cleanups(integer, integer)
  from public, anon, authenticated;
grant execute on function public.service_claim_photographer_cleanups(integer, integer) to service_role;

-- Résultat d'une tentative, accepté uniquement du détenteur du bail courant.
-- `done` seulement si le dossier a été relu vide et qu'il ne reste aucun
-- chemin. Sinon `incomplete` avec un délai avant la prochaine tentative.
-- Renvoie done, incomplete ou stale (bail perdu : rien n'est écrit).
create or replace function public.complete_photographer_cleanup(
  p_request_key uuid,
  p_lease_token uuid,
  p_folder_empty boolean,
  p_remaining_paths text[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected private.photographer_deletion_requests%rowtype;
  remaining text[];
  finished boolean;
begin
  if not private.may_run_photographer_cleanup() then
    raise exception 'forbidden';
  end if;

  select * into selected
  from private.photographer_deletion_requests r
  where r.request_key = p_request_key
  for update;

  if selected.request_key is null
    or p_lease_token is null
    or selected.cleanup_lease_token is distinct from p_lease_token then
    return 'stale';
  end if;

  select coalesce(array_agg(distinct path), '{}'::text[]) into remaining
  from unnest(coalesce(p_remaining_paths, '{}'::text[])) as path
  where path ~ ('^photographers/' || selected.photographer_id::text || '/[^/]+$');

  finished := coalesce(p_folder_empty, false) and cardinality(remaining) = 0;

  update private.photographer_deletion_requests r
  set cleanup_state = case when finished then 'done' else 'incomplete' end,
      remaining_paths = remaining,
      cleanup_updated_at = now(),
      cleanup_lease_token = null,
      cleanup_lease_until = null,
      cleanup_last_error_at = case when finished then r.cleanup_last_error_at else now() end,
      cleanup_next_attempt_at = case
        when finished then r.cleanup_next_attempt_at
        else now() + private.photographer_cleanup_backoff(r.cleanup_attempts)
      end
  where r.request_key = selected.request_key;

  return case when finished then 'done' else 'incomplete' end;
end;
$$;

revoke all on function public.complete_photographer_cleanup(uuid, uuid, boolean, text[]) from public, anon;
grant execute on function public.complete_photographer_cleanup(uuid, uuid, boolean, text[])
  to authenticated, service_role;

-- Anciennes fonctions d'enregistrement sans bail : refusées désormais, pour
-- qu'aucun appel ne puisse écraser le résultat d'une tentative en cours.
create or replace function public.admin_record_photographer_deletion_cleanup(
  p_request_key uuid,
  p_remaining_paths text[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'deprecated_use_complete_photographer_cleanup';
end;
$$;

create or replace function public.service_record_photographer_deletion_cleanup(
  p_request_key uuid,
  p_remaining_paths text[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'deprecated_use_complete_photographer_cleanup';
end;
$$;
