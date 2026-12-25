-- Décision sur un avis photographe en attente, protégée contre les décisions
-- concurrentes (site et application mobile).
--
-- admin_review_photographer_review reste disponible pour les autres usages
-- (masquage d'un avis déjà traité, par exemple) ; le traitement des avis
-- EN ATTENTE passe désormais, sur le site comme dans l'application, par
-- admin_decide_pending_photographer_review :
--
-- - équipe de modération (private.is_staff), identité conservée
--   dans le journal (auth.uid()) ;
-- - avis verrouillé (FOR UPDATE) puis contrôlé : il doit être encore en
--   attente ;
-- - décision et entrée du journal dans la même transaction ;
-- - demande identique rejouée : « already_applied », aucune seconde entrée ;
-- - avis déjà traité autrement (autre modérateur, site) : « already_reviewed »
--   avec l'état à jour, rien n'est écrasé.
--
-- Migration additive.

create or replace function public.admin_decide_pending_photographer_review(
  p_review_id uuid,
  p_decision text
)
returns table (outcome text, moderation_state text, photographer_slug text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  selected public.photographer_reviews%rowtype;
  slug text;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'invalid_decision';
  end if;

  select * into selected
  from public.photographer_reviews r
  where r.id = p_review_id
  for update;
  if selected.id is null then
    raise exception 'review_not_found';
  end if;

  select p.slug into slug from public.photographers p where p.id = selected.photographer_id;

  if selected.moderation_state::text = p_decision then
    -- Demande rejouée : déjà appliquée, aucune seconde trace.
    return query select 'already_applied'::text, selected.moderation_state::text, slug;
    return;
  end if;
  if selected.moderation_state <> 'pending' then
    -- Déjà traité par une autre session : la première décision est conservée.
    return query select 'already_reviewed'::text, selected.moderation_state::text, slug;
    return;
  end if;

  update public.photographer_reviews r
  set moderation_state = p_decision::public.photo_moderation_state
  where r.id = selected.id;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, next_state, details
  ) values (
    auth.uid(),
    'photographer_review',
    selected.id::text,
    'review_decision',
    'pending',
    p_decision,
    jsonb_build_object('photographer_id', selected.photographer_id)
  );

  return query select 'decided'::text, p_decision, slug;
end;
$$;

revoke all on function public.admin_decide_pending_photographer_review(uuid, text) from public, anon;
grant execute on function public.admin_decide_pending_photographer_review(uuid, text) to authenticated;
