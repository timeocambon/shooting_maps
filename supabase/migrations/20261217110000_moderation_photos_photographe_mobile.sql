-- Modération photo par photo d'un portfolio depuis l'administration mobile.
--
-- 1. Version de modération des photos. `moderation_version` augmente à chaque
--    changement effectif de `moderation_state`, quelle qu'en soit l'origine :
--    action du site (admin_set_photographer_photo_state), approbation
--    automatique des photos en attente lors de la publication initiale
--    (admin_review_photographer), application mobile. Une décision prise sur
--    un écran périmé est ainsi détectée, même si le statut est revenu à sa
--    valeur précédente. Le changement d'ordre ne modifie pas cette version.
--
-- 2. public.admin_moderate_photographer_photo : sous verrou et dans la même
--    transaction, vérifie que la photo appartient à la fiche indiquée,
--    compare l'état réel et la version lue par l'application, puis écrit
--    uniquement le statut de la photo et la trace du journal :
--    - état déjà égal à la cible : « already_applied », aucune écriture ni
--      seconde trace (relance identique) ;
--    - version différente : « conflict », rien n'est écrit ;
--    - sinon : « changed ».
--    Mêmes états cibles que le site (approved, hidden) et même trace
--    (entity_type 'photo', action 'photo_state_decision').
--
-- Fichier, URL, ordre du portfolio et statut de la fiche ne sont pas
-- modifiés. admin_set_photographer_photo_state (site) reste inchangée.
-- Migration additive.

alter table public.photographer_photos
  add column if not exists moderation_version bigint not null default 0;

create or replace function private.bump_photographer_photo_moderation_version()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.moderation_state is distinct from old.moderation_state then
    new.moderation_version := old.moderation_version + 1;
  else
    -- La version n'est modifiable que par ce déclencheur.
    new.moderation_version := old.moderation_version;
  end if;
  return new;
end;
$$;

drop trigger if exists photographer_photos_bump_moderation_version on public.photographer_photos;
create trigger photographer_photos_bump_moderation_version
  before update on public.photographer_photos
  for each row execute function private.bump_photographer_photo_moderation_version();

create or replace function public.admin_moderate_photographer_photo(
  p_photographer_id uuid,
  p_photo_id uuid,
  p_state text,
  p_expected_version bigint
)
returns table (outcome text, current_state text, current_version bigint)
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected public.photographer_photos%rowtype;
  next_version bigint;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_state is null or p_state not in ('approved', 'hidden') then
    raise exception 'invalid_state';
  end if;
  if p_expected_version is null or p_expected_version < 0 then
    raise exception 'invalid_version';
  end if;

  -- Photo verrouillée, et uniquement si elle appartient à la fiche indiquée :
  -- une photo d'une autre fiche est traitée comme introuvable.
  select * into selected
  from public.photographer_photos ph
  where ph.id = p_photo_id
    and ph.photographer_id = p_photographer_id
  for update;
  if selected.id is null then
    raise exception 'photo_not_found';
  end if;

  if selected.moderation_state::text = p_state then
    return query select 'already_applied'::text, selected.moderation_state::text,
      selected.moderation_version;
    return;
  end if;

  if selected.moderation_version <> p_expected_version then
    return query select 'conflict'::text, selected.moderation_state::text,
      selected.moderation_version;
    return;
  end if;

  update public.photographer_photos ph
  set moderation_state = p_state::public.photo_moderation_state
  where ph.id = selected.id
  returning ph.moderation_version into next_version;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, next_state, details
  ) values (
    auth.uid(),
    'photo',
    selected.id::text,
    'photo_state_decision',
    selected.moderation_state::text,
    p_state,
    jsonb_build_object('photographer_id', selected.photographer_id, 'source', 'mobile')
  );

  return query select 'changed'::text, p_state, next_version;
end;
$$;

revoke all on function public.admin_moderate_photographer_photo(uuid, uuid, text, bigint)
  from public, anon;
grant execute on function public.admin_moderate_photographer_photo(uuid, uuid, text, bigint)
  to authenticated;
