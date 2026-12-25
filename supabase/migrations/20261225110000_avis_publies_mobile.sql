-- Avis déjà publiés : consultation et masquage réversible depuis
-- l'administration mobile.
--
-- Le site prévoit déjà l'état « hidden » pour un avis
-- (admin_review_photographer_review accepte approved, rejected, hidden).
-- Cette migration ajoute, pour l'application, un chemin protégé contre les
-- décisions concurrentes :
--
-- 1. photographer_reviews.moderation_version : augmente à chaque changement
--    effectif de moderation_state, quelle qu'en soit l'origine (site,
--    application, décision initiale). Un écran périmé est ainsi détecté même
--    si le statut est revenu à sa valeur d'origine.
-- 2. admin_set_photographer_review_visibility(p_review_id, p_state,
--    p_expected_version) : équipe en AAL2, avis verrouillé ; transitions
--    approved ↔ hidden uniquement ; même état → « already_applied » sans
--    écriture ni seconde trace ; version différente → « conflict » ; sinon
--    changement et trace « review_visibility » dans la même transaction.
--
-- Le retrait par l'auteur, la décision initiale et la suppression du site ne
-- changent pas. Migration additive. Dépend de 20261216130000.

alter table public.photographer_reviews
  add column if not exists moderation_version bigint not null default 0;

create or replace function private.bump_photographer_review_moderation_version()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.moderation_state is distinct from old.moderation_state then
    new.moderation_version := old.moderation_version + 1;
  else
    new.moderation_version := old.moderation_version;
  end if;
  return new;
end;
$$;

drop trigger if exists photographer_reviews_bump_moderation_version on public.photographer_reviews;
create trigger photographer_reviews_bump_moderation_version
  before update on public.photographer_reviews
  for each row execute function private.bump_photographer_review_moderation_version();

create or replace function public.admin_set_photographer_review_visibility(
  p_review_id uuid,
  p_state text,
  p_expected_version bigint
)
returns table (
  outcome text,
  current_state text,
  current_version bigint,
  photographer_slug text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected public.photographer_reviews%rowtype;
  slug text;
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

  select * into selected
  from public.photographer_reviews r
  where r.id = p_review_id
  for update;
  if selected.id is null then
    raise exception 'review_not_found';
  end if;

  select p.slug into slug from public.photographers p where p.id = selected.photographer_id;

  if selected.moderation_state::text = p_state then
    return query select 'already_applied'::text, selected.moderation_state::text,
      selected.moderation_version, slug;
    return;
  end if;
  if selected.moderation_version <> p_expected_version then
    return query select 'conflict'::text, selected.moderation_state::text,
      selected.moderation_version, slug;
    return;
  end if;
  if selected.moderation_state not in ('approved', 'hidden') then
    return query select 'invalid_transition'::text, selected.moderation_state::text,
      selected.moderation_version, slug;
    return;
  end if;

  update public.photographer_reviews r
  set moderation_state = p_state::public.photo_moderation_state
  where r.id = selected.id
  returning r.moderation_version into next_version;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, next_state, details
  ) values (
    auth.uid(),
    'photographer_review',
    selected.id::text,
    'review_visibility',
    selected.moderation_state::text,
    p_state,
    jsonb_build_object('photographer_id', selected.photographer_id, 'source', 'mobile')
  );

  return query select 'changed'::text, p_state, next_version, slug;
end;
$$;

revoke all on function public.admin_set_photographer_review_visibility(uuid, text, bigint) from public, anon;
grant execute on function public.admin_set_photographer_review_visibility(uuid, text, bigint) to authenticated;
