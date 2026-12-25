-- Avis sur les photographes depuis l'application mobile.
--
-- Le parcours web reste inchangé (list_public_photographer_reviews,
-- create_public_photographer_review, admin_review_photographer_review) :
-- les avis mobiles rejoignent la même table, le même statut initial
-- (pending) et la même file de modération.
--
-- 1. photographer_reviews : deux colonnes facultatives, jamais exposées
--    publiquement — author_user_id (compte auteur, remis à null à la
--    suppression du compte) et submission_key (clé de tentative de
--    l'application, unique par auteur : une réponse réseau perdue ne crée
--    pas de doublon).
-- 2. get_public_photographer_review_summary(p_slug) : moyenne et total des
--    avis approuvés, aucune ligne si la fiche n'est pas publiée.
-- 3. list_public_photographer_reviews_page(p_slug, curseur, p_limit) :
--    avis approuvés, du plus récent au plus ancien, pagination serveur
--    (20 au plus), champs d'affichage uniquement, fiche publiée vérifiée.
-- 4. create_my_photographer_review(...) : compte connecté en session
--    normale, adresse confirmée déterminée par le serveur (réservée à la
--    modération), avis refusé sur sa propre fiche, fiche publiée, mêmes
--    règles que le site (note 1 à 5, commentaire 10 à 800, nom public
--    facultatif de 80 caractères au plus), limite d'envoi, idempotent.
--
-- Migration additive.

alter table public.photographer_reviews
  add column author_user_id uuid references auth.users (id) on delete set null,
  add column submission_key uuid;

create unique index photographer_reviews_submission_idx
  on public.photographer_reviews (author_user_id, submission_key)
  where author_user_id is not null and submission_key is not null;
create index photographer_reviews_author_idx
  on public.photographer_reviews (author_user_id, created_at)
  where author_user_id is not null;
create index photographer_reviews_public_page_idx
  on public.photographer_reviews (photographer_id, created_at desc, id desc)
  where moderation_state = 'approved';

-- ---------------------------------------------------------------------------
-- Lecture publique
-- ---------------------------------------------------------------------------

create or replace function public.get_public_photographer_review_summary(p_slug text)
returns table (average_rating numeric, review_count integer)
language sql
stable
security definer
set search_path = ''
as $$
  select
    (select round(avg(r.rating)::numeric, 1)
     from public.photographer_reviews r
     where r.photographer_id = p.id and r.moderation_state = 'approved'),
    coalesce((select count(*)::integer
     from public.photographer_reviews r
     where r.photographer_id = p.id and r.moderation_state = 'approved'), 0)
  from public.photographers p
  where p.slug = p_slug and p.publication_state = 'published';
$$;

create or replace function public.list_public_photographer_reviews_page(
  p_slug text,
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 10
)
returns table (
  id uuid,
  rating smallint,
  comment text,
  reviewer_name text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  page_size integer := least(greatest(coalesce(p_limit, 10), 1), 20);
  target uuid;
begin
  select p.id into target
  from public.photographers p
  where p.slug = p_slug and p.publication_state = 'published';
  if target is null then
    raise exception 'photographer_unavailable';
  end if;

  return query
  select r.id, r.rating, r.comment, r.reviewer_name, r.created_at
  from public.photographer_reviews r
  where r.photographer_id = target
    and r.moderation_state = 'approved'
    and (
      p_before_created_at is null
      or r.created_at < p_before_created_at
      or (r.created_at = p_before_created_at and p_before_id is not null and r.id < p_before_id)
    )
  order by r.created_at desc, r.id desc
  limit page_size;
end;
$$;

revoke all on function public.get_public_photographer_review_summary(text) from public;
revoke all on function public.list_public_photographer_reviews_page(text, timestamptz, uuid, integer) from public;
grant execute on function public.get_public_photographer_review_summary(text) to anon, authenticated;
grant execute on function public.list_public_photographer_reviews_page(text, timestamptz, uuid, integer) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- Envoi depuis l'application (compte connecté)
-- ---------------------------------------------------------------------------

create or replace function public.create_my_photographer_review(
  p_photographer_id uuid,
  p_rating integer,
  p_comment text,
  p_reviewer_name text,
  p_submission_key uuid
)
returns table (review_id uuid, outcome text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  email text;
  target public.photographers%rowtype;
  existing uuid;
  new_id uuid;
begin
  if p_submission_key is null then
    raise exception 'invalid_request';
  end if;

  -- Un envoi à la fois par compte (nouvel appui, tentative simultanée).
  perform pg_advisory_xact_lock(hashtextextended('photographer_review:' || reader::text, 0));

  -- Réponse réseau perdue : la même tentative renvoie l'avis déjà créé.
  select r.id into existing
  from public.photographer_reviews r
  where r.author_user_id = reader and r.submission_key = p_submission_key;
  if existing is not null then
    return query select existing, 'existing'::text;
    return;
  end if;

  email := private.confirmed_email(reader);
  if email is null then
    raise exception 'email_not_confirmed';
  end if;

  select * into target from public.photographers p where p.id = p_photographer_id;
  if target.id is null or target.publication_state <> 'published' then
    raise exception 'photographer_unavailable';
  end if;
  if target.owner_user_id is not null and target.owner_user_id = reader then
    raise exception 'own_profile';
  end if;

  if p_rating is null or p_rating not between 1 and 5 then
    raise exception 'invalid_rating';
  end if;
  if char_length(btrim(coalesce(p_comment, ''))) not between 10 and 800 then
    raise exception 'invalid_comment';
  end if;
  if p_reviewer_name is not null and char_length(btrim(p_reviewer_name)) > 80 then
    raise exception 'invalid_name';
  end if;

  -- Limite d'envoi : 3 avis par heure et par compte (ou par adresse, comme
  -- le site), un seul avis par jour sur une même fiche.
  if (
    select count(*) from public.photographer_reviews r
    where (r.author_user_id = reader or lower(r.reviewer_email) = email)
      and r.created_at > now() - interval '1 hour'
  ) >= 3 then
    raise exception 'rate_limit';
  end if;
  if exists (
    select 1 from public.photographer_reviews r
    where r.photographer_id = target.id
      and (r.author_user_id = reader or lower(r.reviewer_email) = email)
      and r.created_at > now() - interval '1 day'
  ) then
    raise exception 'rate_limit';
  end if;

  -- Statut initial du site : en attente d'examen par la modération.
  insert into public.photographer_reviews (
    photographer_id, rating, comment, reviewer_name, reviewer_email, author_user_id, submission_key
  ) values (
    target.id,
    p_rating::smallint,
    btrim(p_comment),
    nullif(btrim(coalesce(p_reviewer_name, '')), ''),
    email,
    reader,
    p_submission_key
  )
  returning id into new_id;

  return query select new_id, 'created'::text;
end;
$$;

revoke all on function public.create_my_photographer_review(uuid, integer, text, text, uuid) from public, anon;
grant execute on function public.create_my_photographer_review(uuid, integer, text, text, uuid) to authenticated;
