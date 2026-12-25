-- Masquage et remise en ligne d'une fiche photographe avec contrôle de
-- version (administration mobile).
--
-- admin_set_photographer_state (site) reste inchangée. Elle ne compare aucune
-- version : un écran périmé pourrait annuler un changement intervenu depuis.
-- Cette fonction compare, sous verrou et dans la même opération d'écriture,
-- la version lue par le client (updated_at, mis à jour par le déclencheur
-- photographers_set_updated_at à chaque modification de la fiche) et l'état
-- réel :
--
-- - état déjà égal à la cible : « already_applied », aucune écriture et donc
--   aucune seconde trace (relance identique) ;
-- - version différente : « conflict », rien n'est écrit, même si la fiche est
--   revenue entre-temps à son statut initial ;
-- - état hors published/hidden : « invalid_transition » ;
-- - sinon, changement d'état. Les règles de transition
--   (validate_photographer_transition) et le journal (audit_state_change,
--   identité du modérateur via auth.uid()) restent ceux en place.
--
-- Le profil, le slug, les photos, les avis et leurs statuts ne sont pas
-- modifiés. Migration additive.

create or replace function public.admin_set_photographer_visibility(
  p_photographer_id uuid,
  p_state text,
  p_expected_updated_at timestamptz
)
returns table (
  outcome text,
  current_state text,
  current_version timestamptz,
  photographer_slug text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected public.photographers%rowtype;
  next_version timestamptz;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_state is null or p_state not in ('published', 'hidden') then
    raise exception 'invalid_state';
  end if;
  if p_expected_updated_at is null then
    raise exception 'invalid_version';
  end if;

  select * into selected
  from public.photographers p
  where p.id = p_photographer_id
  for update;
  if selected.id is null then
    raise exception 'photographer_not_found';
  end if;

  if selected.publication_state::text = p_state then
    return query select 'already_applied'::text, selected.publication_state::text,
      selected.updated_at, selected.slug;
    return;
  end if;

  if selected.updated_at <> p_expected_updated_at then
    return query select 'conflict'::text, selected.publication_state::text,
      selected.updated_at, selected.slug;
    return;
  end if;

  if selected.publication_state not in ('published', 'hidden') then
    return query select 'invalid_transition'::text, selected.publication_state::text,
      selected.updated_at, selected.slug;
    return;
  end if;

  update public.photographers p
  set publication_state = p_state::public.photographer_state
  where p.id = selected.id
  returning p.updated_at into next_version;

  return query select 'changed'::text, p_state, next_version, selected.slug;
end;
$$;

revoke all on function public.admin_set_photographer_visibility(uuid, text, timestamptz)
  from public, anon;
grant execute on function public.admin_set_photographer_visibility(uuid, text, timestamptz)
  to authenticated;
