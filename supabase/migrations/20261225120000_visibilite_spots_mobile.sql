-- Spots déjà publiés : consultation et visibilité depuis l'administration
-- mobile (masquer / republier), avec contrôle de version.
--
-- Le site change l'état d'un spot avec admin_change_spot_state (note
-- obligatoire de 3 à 1 000 caractères, trace « publication_state_decision »,
-- règles de private.validate_spot_transition). Cette fonction ne compare
-- aucune version : un écran périmé pourrait annuler un changement plus
-- récent. admin_set_spot_visibility reprend exactement ces règles et cette
-- trace, et ajoute sous verrou :
-- - état déjà égal à la cible : « already_applied », aucune écriture ;
-- - version (updated_at) différente : « conflict », rien n'est écrit, même si
--   le spot est revenu à son état d'origine ;
-- - spot « sensible » : jamais republié en « publié » depuis l'application
--   (la position exacte serait exposée) → « invalid_transition ».
-- Cibles : published (republier, « vérifié aujourd'hui » comme le site) et
-- hidden (masquer). admin_change_spot_state (site) est inchangée.
-- Migration additive.

create or replace function public.admin_set_spot_visibility(
  p_spot_id uuid,
  p_state text,
  p_note text,
  p_expected_updated_at timestamptz
)
returns table (
  outcome text,
  current_state text,
  current_version timestamptz,
  spot_slug text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected public.spots%rowtype;
  next_version timestamptz;
  clean_note text := btrim(coalesce(p_note, ''));
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_state is null or p_state not in ('published', 'hidden') then
    raise exception 'invalid_state';
  end if;
  if char_length(clean_note) not between 3 and 1000 then
    raise exception 'note_required';
  end if;
  if p_expected_updated_at is null then
    raise exception 'invalid_version';
  end if;

  select * into selected
  from public.spots s
  where s.id = p_spot_id
  for update;
  if selected.id is null then
    raise exception 'spot_not_found';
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
  if p_state = 'published' and selected.publication_state = 'sensitive' then
    return query select 'invalid_transition'::text, selected.publication_state::text,
      selected.updated_at, selected.slug;
    return;
  end if;

  update public.spots s
  set publication_state = p_state::public.spot_state,
      last_verified_at = case when p_state = 'published' then current_date else s.last_verified_at end,
      last_verified_by = case when p_state = 'published' then auth.uid() else s.last_verified_by end
  where s.id = selected.id
  returning s.updated_at into next_version;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, next_state, details
  ) values (
    auth.uid(),
    'spot',
    selected.id::text,
    'publication_state_decision',
    selected.publication_state::text,
    p_state,
    jsonb_build_object('note', clean_note, 'source', 'mobile')
  );

  return query select 'changed'::text, p_state, next_version, selected.slug;
end;
$$;

revoke all on function public.admin_set_spot_visibility(uuid, text, text, timestamptz) from public, anon;
grant execute on function public.admin_set_spot_visibility(uuid, text, text, timestamptz) to authenticated;
