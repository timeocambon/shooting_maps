-- Annuaire des photographes pour l'application mobile (onglet Communauté).
--
-- public.list_public_photographers (site) renvoie tout l'annuaire en une
-- fois : elle reste inchangée. Cette migration ajoute seulement trois RPC
-- publiques en lecture, avec les mêmes règles de visibilité que le site
-- (publication_state = 'published', photos approuvées uniquement) :
--
-- 1. list_public_photographers_page : liste paginée (curseur nom + id,
--    même ordre que le site), recherche sur le nom, l'accroche et la zone
--    publiques, filtre par zone publique.
-- 2. list_public_photographer_locations : zones publiques renseignées
--    (filtres), avec le nombre de photographes publiés.
-- 3. get_public_photographer : fiche publique par slug, et `is_mine` vrai
--    seulement pour le propriétaire connecté du profil.
--
-- Jamais renvoyés : contact_email, internal_note, owner_user_id, état de
-- modération, dates internes, avis non approuvés. Aucune donnée n'est
-- rendue publique en plus. Migration additive.

create or replace function public.list_public_photographers_page(
  p_query text default null,
  p_location text default null,
  p_after_name text default null,
  p_after_id uuid default null,
  p_limit integer default 20
)
returns table (
  id uuid,
  slug text,
  name text,
  tagline text,
  location_label text,
  cover_image_url text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  page_size integer := least(greatest(coalesce(p_limit, 20), 1), 30);
  search text := lower(extensions.unaccent(left(btrim(coalesce(p_query, '')), 80)));
  pattern text;
  zone text := lower(btrim(coalesce(p_location, '')));
begin
  pattern := '%' || replace(replace(replace(search, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return query
  select
    p.id,
    p.slug,
    p.name,
    p.tagline,
    p.location_label,
    (
      select ph.public_url
      from public.photographer_photos ph
      where ph.photographer_id = p.id and ph.moderation_state = 'approved'
      order by ph.display_order
      limit 1
    )
  from public.photographers p
  where p.publication_state = 'published'
    and (
      search = ''
      or lower(extensions.unaccent(p.name || ' ' || p.tagline || ' ' || coalesce(p.location_label, '')))
        like pattern escape '\'
    )
    and (zone = '' or lower(btrim(coalesce(p.location_label, ''))) = zone)
    and (
      p_after_name is null
      or p_after_id is null
      or (p.name, p.id) > (p_after_name, p_after_id)
    )
  order by p.name, p.id
  limit page_size;
end;
$$;

create or replace function public.list_public_photographer_locations()
returns table (location_label text, photographer_count integer)
language sql
stable
security definer
set search_path = ''
as $$
  select min(btrim(p.location_label)), count(*)::integer
  from public.photographers p
  where p.publication_state = 'published'
    and nullif(btrim(coalesce(p.location_label, '')), '') is not null
  group by lower(btrim(p.location_label))
  order by count(*) desc, min(btrim(p.location_label))
  limit 30;
$$;

create or replace function public.get_public_photographer(p_slug text)
returns table (
  id uuid,
  slug text,
  name text,
  tagline text,
  bio text,
  location_label text,
  socials jsonb,
  cover_image_url text,
  photo_urls text[],
  is_mine boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    p.id,
    p.slug,
    p.name,
    p.tagline,
    p.bio,
    p.location_label,
    p.socials,
    (
      select ph.public_url
      from public.photographer_photos ph
      where ph.photographer_id = p.id and ph.moderation_state = 'approved'
      order by ph.display_order
      limit 1
    ),
    coalesce(
      (
        select array_agg(ph.public_url order by ph.display_order)
        from public.photographer_photos ph
        where ph.photographer_id = p.id and ph.moderation_state = 'approved'
      ),
      '{}'::text[]
    ),
    coalesce(p.owner_user_id is not null and p.owner_user_id = auth.uid(), false)
  from public.photographers p
  where p.slug = p_slug
    and p.publication_state = 'published';
$$;

revoke all on function public.list_public_photographers_page(text, text, text, uuid, integer) from public;
revoke all on function public.list_public_photographer_locations() from public;
revoke all on function public.get_public_photographer(text) from public;
grant execute on function public.list_public_photographers_page(text, text, text, uuid, integer) to anon, authenticated;
grant execute on function public.list_public_photographer_locations() to anon, authenticated;
grant execute on function public.get_public_photographer(text) to anon, authenticated;
