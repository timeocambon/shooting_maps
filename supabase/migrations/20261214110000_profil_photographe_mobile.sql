-- « Mon profil photographe » dans l'application mobile.
--
-- Le parcours web reste inchangé (create_public_photographer,
-- claim_photographer_profiles, get_my_photographer_profile,
-- update_my_photographer_profile). L'application lit et modifie la fiche
-- avec les deux dernières. Cette migration ajoute seulement deux RPC
-- réservées aux comptes connectés, qui apportent les garanties absentes du
-- contrat web :
--
-- 1. claim_my_photographer_profile : rattache une ancienne fiche du site
--    seulement si l'adresse du compte est confirmée et qu'une seule fiche
--    sans propriétaire porte cette adresse de contact. Plusieurs fiches :
--    « ambiguous », rien n'est modifié.
-- 2. create_my_photographer_profile : création idempotente, propriétaire et
--    e-mail de contact déterminés côté serveur (adresse confirmée du compte,
--    jamais fournie par l'application), statut initial du site (pending),
--    verrou par compte contre les envois simultanés, aucun second profil.
--
-- Les sessions de récupération de mot de passe sont refusées. Aucun droit
-- public n'est élargi. Migration additive.

create or replace function private.require_normal_session()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := auth.uid();
begin
  if reader is null then
    raise exception 'not_authenticated';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(
      case
        when jsonb_typeof(auth.jwt() -> 'amr') = 'array' then auth.jwt() -> 'amr'
        else '[]'::jsonb
      end
    ) as method
    where method ->> 'method' = 'recovery'
  ) then
    raise exception 'not_authenticated';
  end if;
  return reader;
end;
$$;

revoke all on function private.require_normal_session() from public, anon, authenticated;

-- Adresse confirmée du compte connecté (null si non confirmée).
create or replace function private.confirmed_email(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select lower(btrim(u.email))
  from auth.users u
  where u.id = p_user_id
    and u.email_confirmed_at is not null
    and nullif(btrim(coalesce(u.email, '')), '') is not null;
$$;

revoke all on function private.confirmed_email(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1. Rattachement d'une ancienne fiche
-- ---------------------------------------------------------------------------

create or replace function public.claim_my_photographer_profile()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  email text;
  candidates integer;
  claimed record;
begin
  perform pg_advisory_xact_lock(hashtextextended('photographer_owner:' || reader::text, 0));

  if exists (select 1 from public.photographers p where p.owner_user_id = reader) then
    return 'already_owner';
  end if;

  email := private.confirmed_email(reader);
  if email is null then
    return 'email_not_confirmed';
  end if;

  select count(*) into candidates
  from public.photographers p
  where p.owner_user_id is null and lower(p.contact_email) = email;

  if candidates = 0 then
    return 'none';
  end if;
  if candidates > 1 then
    -- Propriété ambiguë : aucune fiche n'est modifiée.
    return 'ambiguous';
  end if;

  update public.photographers p
  set owner_user_id = reader
  where p.owner_user_id is null and lower(p.contact_email) = email
  returning p.id, p.name into claimed;

  insert into public.moderation_actions (actor_user_id, entity_type, entity_id, action, details)
  values (
    reader,
    'photographer',
    claimed.id::text,
    'profile_claimed',
    jsonb_build_object('name', claimed.name, 'source', 'mobile')
  );

  return 'claimed';
end;
$$;

-- ---------------------------------------------------------------------------
-- 2. Création idempotente
-- ---------------------------------------------------------------------------

create or replace function public.create_my_photographer_profile(
  p_name text,
  p_tagline text,
  p_bio text,
  p_location_label text,
  p_socials jsonb
)
returns table (photographer_id uuid, outcome text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  email text;
  existing uuid;
  base_slug text;
  candidate_slug text;
  suffix integer := 1;
  new_id uuid;
  item integer;
begin
  -- Un seul envoi à la fois par compte (nouvel appui, réponse perdue, tentative simultanée).
  perform pg_advisory_xact_lock(hashtextextended('photographer_owner:' || reader::text, 0));

  select p.id into existing
  from public.photographers p
  where p.owner_user_id = reader
  order by p.created_at
  limit 1;
  if existing is not null then
    return query select existing, 'existing'::text;
    return;
  end if;

  email := private.confirmed_email(reader);
  if email is null then
    raise exception 'email_not_confirmed';
  end if;

  -- Ancienne fiche du site à rattacher d'abord (jamais de doublon).
  if exists (
    select 1 from public.photographers p
    where p.owner_user_id is null and lower(p.contact_email) = email
  ) then
    raise exception 'claim_required';
  end if;

  if char_length(btrim(coalesce(p_name, ''))) not between 2 and 80 then raise exception 'invalid_name'; end if;
  if char_length(btrim(coalesce(p_tagline, ''))) not between 10 and 160 then raise exception 'invalid_tagline'; end if;
  if char_length(btrim(coalesce(p_bio, ''))) not between 20 and 2000 then raise exception 'invalid_bio'; end if;
  if p_location_label is not null and char_length(btrim(p_location_label)) > 120 then raise exception 'invalid_location'; end if;
  perform private.validate_socials(p_socials);
  for item in 0 .. jsonb_array_length(p_socials) - 1 loop
    if (p_socials -> item ->> 'platform') not in ('instagram', 'facebook', 'tiktok', 'youtube', 'threads') then
      raise exception 'invalid_socials';
    end if;
  end loop;

  -- Même limite que le site : deux fiches par adresse et par jour.
  if (
    select count(*) from public.photographers ph
    where lower(ph.contact_email) = email
      and ph.created_at > now() - interval '1 day'
  ) >= 2 then
    raise exception 'rate_limit';
  end if;

  base_slug := trim(both '-' from regexp_replace(lower(extensions.unaccent(btrim(p_name))), '[^a-z0-9]+', '-', 'g'));
  if base_slug = '' then base_slug := 'photographe'; end if;
  candidate_slug := base_slug;
  while exists (select 1 from public.photographers where slug = candidate_slug) loop
    suffix := suffix + 1;
    candidate_slug := base_slug || '-' || suffix;
  end loop;

  -- Statut initial du site (pending) : examen par la modération avant publication.
  insert into public.photographers (slug, name, tagline, bio, location_label, socials, contact_email, owner_user_id)
  values (
    candidate_slug,
    btrim(p_name),
    btrim(p_tagline),
    btrim(p_bio),
    nullif(btrim(coalesce(p_location_label, '')), ''),
    p_socials,
    email,
    reader
  )
  returning id into new_id;

  return query select new_id, 'created'::text;
end;
$$;

revoke all on function public.claim_my_photographer_profile() from public, anon;
revoke all on function public.create_my_photographer_profile(text, text, text, text, jsonb) from public, anon;
grant execute on function public.claim_my_photographer_profile() to authenticated;
grant execute on function public.create_my_photographer_profile(text, text, text, text, jsonb) to authenticated;
