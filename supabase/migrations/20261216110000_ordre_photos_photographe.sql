-- Ordre des photos du portfolio photographe (application mobile).
--
-- `display_order` reste la source commune au site et à l'application :
-- l'annuaire (list_public_photographers, list_public_photographers_page,
-- get_public_photographer) prend comme couverture la première photo
-- approuvée dans cet ordre, et la galerie suit le même ordre.
--
-- 1. La contrainte unique (photographer_id, display_order) devient
--    DEFERRABLE INITIALLY IMMEDIATE : comportement inchangé pour les
--    écritures existantes (contrôle immédiat), mais vérifiée en fin
--    d'instruction, ce qui permet d'échanger deux positions en une seule
--    mise à jour (même approche que spot_photos, 20260917090000).
-- 2. reorder_my_photographer_photos(p_expected_ids, p_ordered_ids) :
--    propriétaire en session normale, fiche déterminée par le compte, verrou
--    commun aux ajouts et retraits mobiles, lignes de la fiche verrouillées
--    (écritures du site), contrôle de l'ordre de départ, liste exacte des
--    photos actuelles (chacune une seule fois), positions compactées 0..n-1
--    en une transaction. Fichiers, URL et statuts de modération inchangés.
--    Résultats : saved, unchanged (déjà enregistré : répétition réussie),
--    conflict (la galerie a changé depuis le départ).
--
-- Migration additive (aucune autre fonction modifiée).

alter table public.photographer_photos
  drop constraint photographer_photos_photographer_id_display_order_key;
alter table public.photographer_photos
  add constraint photographer_photos_photographer_id_display_order_key
  unique (photographer_id, display_order) deferrable initially immediate;

create or replace function public.reorder_my_photographer_photos(
  p_expected_ids uuid[],
  p_ordered_ids uuid[]
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  target public.photographers%rowtype;
  current_ids uuid[];
begin
  select * into target
  from public.photographers p
  where p.owner_user_id = reader
  order by p.created_at
  limit 1;
  if target.id is null then
    raise exception 'not_owner';
  end if;

  -- Même verrou que attach/detach mobiles ; les lignes de la fiche sont
  -- aussi verrouillées face aux écritures du site.
  perform pg_advisory_xact_lock(hashtextextended('photographer_photos:' || target.id::text, 0));
  perform 1 from public.photographer_photos ph where ph.photographer_id = target.id for update;

  select coalesce(array_agg(ph.id order by ph.display_order), '{}'::uuid[]) into current_ids
  from public.photographer_photos ph
  where ph.photographer_id = target.id;

  -- Nouvel ordre déjà enregistré : répétition de la demande réussie.
  if p_ordered_ids is not distinct from current_ids then
    return 'unchanged';
  end if;

  -- Ajout, retrait ou déplacement par une autre session depuis le départ.
  if p_expected_ids is distinct from current_ids then
    return 'conflict';
  end if;

  -- Liste exacte des photos actuelles, chacune une seule fois.
  if p_ordered_ids is null
    or cardinality(p_ordered_ids) <> cardinality(current_ids)
    or cardinality(p_ordered_ids) > 6
    or (select count(distinct x) from unnest(p_ordered_ids) as x) <> cardinality(p_ordered_ids)
    or exists (select 1 from unnest(p_ordered_ids) as x where not (x = any (current_ids))) then
    raise exception 'invalid_order';
  end if;

  -- Une seule instruction : unicité vérifiée en fin d'instruction (échanges possibles).
  update public.photographer_photos ph
  set display_order = (array_position(p_ordered_ids, ph.id) - 1)::smallint
  where ph.photographer_id = target.id;

  return 'saved';
end;
$$;

revoke all on function public.reorder_my_photographer_photos(uuid[], uuid[]) from public, anon;
grant execute on function public.reorder_my_photographer_photos(uuid[], uuid[]) to authenticated;
