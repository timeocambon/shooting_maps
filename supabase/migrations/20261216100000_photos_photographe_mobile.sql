-- Photos du portfolio photographe depuis l'application mobile.
--
-- Le parcours web reste inchangé (add_my_photographer_photo,
-- remove_my_photographer_photo, politiques du bucket photographer-photos).
-- add_my_photographer_photo fait confiance à l'URL fournie par le client,
-- n'exige ni objet réellement téléversé, ni session normale, et rattacherait
-- deux fois le même fichier après une coupure. Cette migration ajoute deux
-- RPC réservées au parcours mobile :
--
-- 1. attach_my_photographer_photo(p_object_path) :
--    - session normale (récupération refusée), fiche déterminée par le compte ;
--    - chemin strict photographers/<id de la fiche>/<uuid>.(jpg|png|webp) ;
--    - objet réellement présent dans le bucket et téléversé par ce compte ;
--    - URL publique calculée par le serveur (URL du projet issue du jeton) ;
--    - idempotente : même chemin déjà rattaché → même photo renvoyée ;
--    - six photos au plus, sous verrou (ajouts simultanés) ;
--    - visibilité du site : approuvée d'emblée si la fiche est publiée,
--      sinon en attente d'examen.
-- 2. detach_my_photographer_photo(p_photo_id) : retrait par le propriétaire
--    (session normale), renvoie le chemin de l'objet à nettoyer ensuite par
--    la politique existante « photographer owners remove own photos ».
--    Photo absente → « already_removed » (nouvelle tentative sans erreur).
--
-- Aucun droit public élargi ; la clé service_role n'est jamais utilisée.
-- Migration additive.

create unique index if not exists photographer_photos_object_path_idx
  on public.photographer_photos (object_path);

create or replace function public.attach_my_photographer_photo(p_object_path text)
returns table (photo_id uuid, outcome text, moderation_state text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  target public.photographers%rowtype;
  existing public.photographer_photos%rowtype;
  base_url text;
  next_order smallint;
  new_id uuid;
  new_state public.photo_moderation_state;
begin
  select * into target
  from public.photographers p
  where p.owner_user_id = reader
  order by p.created_at
  limit 1;
  if target.id is null then
    raise exception 'not_owner';
  end if;

  -- Une seule écriture à la fois par fiche (limite de six respectée).
  perform pg_advisory_xact_lock(hashtextextended('photographer_photos:' || target.id::text, 0));

  if p_object_path is null
    or p_object_path !~ ('^photographers/' || target.id::text
      || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp)$') then
    raise exception 'invalid_object_path';
  end if;

  -- Nouvelle tentative après une coupure : la photo déjà rattachée est renvoyée.
  select * into existing
  from public.photographer_photos ph
  where ph.object_path = p_object_path;
  if existing.id is not null then
    if existing.photographer_id <> target.id then
      raise exception 'invalid_object_path';
    end if;
    return query select existing.id, 'existing'::text, existing.moderation_state::text;
    return;
  end if;

  -- Objet réellement téléversé dans le bucket par ce compte.
  if not exists (
    select 1 from storage.objects o
    where o.bucket_id = 'photographer-photos'
      and o.name = p_object_path
      and coalesce(o.owner_id, o.owner::text) = reader::text
  ) then
    raise exception 'object_not_found';
  end if;

  -- URL canonique du bucket public, calculée côté serveur.
  base_url := regexp_replace(coalesce(auth.jwt() ->> 'iss', ''), '/auth/v1/?$', '');
  if base_url !~ '^https://[A-Za-z0-9.-]+(:[0-9]+)?$' then
    raise exception 'invalid_project_url';
  end if;

  select min(g)::smallint into next_order
  from generate_series(0, 5) g
  where g not in (
    select ph.display_order from public.photographer_photos ph where ph.photographer_id = target.id
  );
  if next_order is null then
    raise exception 'too_many_photos';
  end if;

  -- Règle de visibilité du site (add_my_photographer_photo).
  new_state := (case when target.publication_state = 'published' then 'approved' else 'pending' end)::public.photo_moderation_state;

  insert into public.photographer_photos (photographer_id, object_path, public_url, display_order, moderation_state)
  values (
    target.id,
    p_object_path,
    base_url || '/storage/v1/object/public/photographer-photos/' || p_object_path,
    next_order,
    new_state
  )
  returning id into new_id;

  return query select new_id, 'attached'::text, new_state::text;
end;
$$;

create or replace function public.detach_my_photographer_photo(p_photo_id uuid)
returns table (object_path text, outcome text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  target public.photographers%rowtype;
  removed_path text;
begin
  select * into target
  from public.photographers p
  where p.owner_user_id = reader
  order by p.created_at
  limit 1;
  if target.id is null then
    raise exception 'not_owner';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('photographer_photos:' || target.id::text, 0));

  delete from public.photographer_photos ph
  where ph.id = p_photo_id and ph.photographer_id = target.id
  returning ph.object_path into removed_path;

  if removed_path is null then
    return query select null::text, 'already_removed'::text;
    return;
  end if;
  return query select removed_path, 'removed'::text;
end;
$$;

revoke all on function public.attach_my_photographer_photo(text) from public, anon;
revoke all on function public.detach_my_photographer_photo(uuid) from public, anon;
grant execute on function public.attach_my_photographer_photo(text) to authenticated;
grant execute on function public.detach_my_photographer_photo(uuid) to authenticated;
