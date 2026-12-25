-- « Mes avis » dans l'application : suivi et retrait des avis envoyés par le
-- compte connecté.
--
-- Avis du compte = photographer_reviews.author_user_id = auth.uid(). Les
-- anciens avis du site sans auteur lié restent hors de « Mes avis » : aucun
-- rapprochement par nom ni par adresse e-mail.
--
-- 1. list_my_photographer_reviews : avis du compte, du plus récent au plus
--    ancien, pagination par curseur (created_at, id). Champs limités à
--    l'écran : ni e-mail, ni note interne, ni clé de soumission. Le slug du
--    photographe n'est renvoyé que si sa fiche est publiée (jamais de lien
--    vers une fiche privée).
-- 2. get_my_photographer_review : relecture d'un avis du compte (vérification
--    après une coupure) ; aucune ligne si absent ou d'un autre compte.
-- 3. delete_my_photographer_review : retrait définitif. Propriété vérifiée
--    sous verrou de ligne (FOR UPDATE, le même que la modération : une
--    décision en cours est attendue, jamais écrasée) ; trace
--    « author_deleted » et suppression dans la même transaction. Avis
--    introuvable ou d'un autre compte : même réponse neutre « unavailable ».
--
-- Session normale exigée partout (jamais une session de récupération).
-- La file de modération et les formulaires du site ne changent pas.
-- Migration additive. Dépend de 20261216120000 et 20261214110000.

create index if not exists photographer_reviews_author_page_idx
  on public.photographer_reviews (author_user_id, created_at desc, id desc)
  where author_user_id is not null;

create or replace function public.list_my_photographer_reviews(
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
returns table (
  id uuid,
  rating smallint,
  comment text,
  reviewer_name text,
  created_at timestamptz,
  moderation_state text,
  photographer_name text,
  photographer_slug text,
  photographer_public boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
begin
  if (p_before_created_at is null) <> (p_before_id is null) then
    raise exception 'invalid_cursor';
  end if;

  return query
  select
    r.id,
    r.rating,
    r.comment,
    r.reviewer_name,
    r.created_at,
    r.moderation_state::text,
    p.name,
    case when p.publication_state = 'published' then p.slug else null end,
    p.publication_state = 'published'
  from public.photographer_reviews r
  join public.photographers p on p.id = r.photographer_id
  where r.author_user_id = reader
    and (
      p_before_created_at is null
      or (r.created_at, r.id) < (p_before_created_at, p_before_id)
    )
  order by r.created_at desc, r.id desc
  limit greatest(1, least(coalesce(p_limit, 20), 50));
end;
$$;

revoke all on function public.list_my_photographer_reviews(timestamptz, uuid, integer) from public, anon;
grant execute on function public.list_my_photographer_reviews(timestamptz, uuid, integer) to authenticated;

create or replace function public.get_my_photographer_review(p_review_id uuid)
returns table (
  id uuid,
  rating smallint,
  comment text,
  reviewer_name text,
  created_at timestamptz,
  moderation_state text,
  photographer_name text,
  photographer_slug text,
  photographer_public boolean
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
    r.id,
    r.rating,
    r.comment,
    r.reviewer_name,
    r.created_at,
    r.moderation_state::text,
    p.name,
    case when p.publication_state = 'published' then p.slug else null end,
    p.publication_state = 'published'
  from public.photographer_reviews r
  join public.photographers p on p.id = r.photographer_id
  where r.id = p_review_id
    and r.author_user_id = reader;
end;
$$;

revoke all on function public.get_my_photographer_review(uuid) from public, anon;
grant execute on function public.get_my_photographer_review(uuid) to authenticated;

-- outcome : deleted (retiré par cet appel) ou unavailable (introuvable ou
-- d'un autre compte, réponse identique). was_public : l'avis était visible
-- (approuvé sur une fiche publiée). photographer_slug : pages du site à
-- actualiser (côté serveur uniquement).
create or replace function public.delete_my_photographer_review(p_review_id uuid)
returns table (outcome text, was_public boolean, photographer_slug text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  selected public.photographer_reviews%rowtype;
  fiche public.photographers%rowtype;
  public_review boolean;
begin
  if p_review_id is null then
    return query select 'unavailable'::text, false, null::text;
    return;
  end if;

  -- Verrou de ligne : attend une décision de modération en cours.
  select * into selected
  from public.photographer_reviews r
  where r.id = p_review_id
  for update;

  if selected.id is null or selected.author_user_id is distinct from reader then
    return query select 'unavailable'::text, false, null::text;
    return;
  end if;

  select * into fiche from public.photographers p where p.id = selected.photographer_id;
  public_review := selected.moderation_state = 'approved'
    and fiche.publication_state = 'published';

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, details
  ) values (
    reader,
    'photographer_review',
    selected.id::text,
    'author_deleted',
    selected.moderation_state::text,
    jsonb_build_object('photographer_id', selected.photographer_id, 'source', 'mobile')
  );

  delete from public.photographer_reviews r where r.id = selected.id;

  return query select 'deleted'::text, public_review, fiche.slug;
end;
$$;

revoke all on function public.delete_my_photographer_review(uuid) from public, anon;
grant execute on function public.delete_my_photographer_review(uuid) to authenticated;
