-- « Mes propositions » : pagination au-delà des 20 plus récentes.
--
-- Même rattachement que list_my_proposals (20261225100000) : adresse de la
-- proposition confirmée par le lien du contributeur ET égale à l'adresse
-- confirmée actuelle du compte, session normale exigée. Après un changement
-- d'adresse confirmé, les propositions envoyées avec l'ancienne adresse ne
-- sont plus rattachées (elles restent suivies par numéro + adresse et par le
-- reçu du téléphone qui les a envoyées). Un changement en attente de
-- confirmation ne modifie rien.
--
-- Curseur stable : (date d'envoi, numéro de suivi), décroissant. Pages de
-- 20 au plus. Migration additive : list_my_proposals reste inchangée.

create or replace function public.list_my_proposals_page(
  p_limit integer default 20,
  p_before_at timestamptz default null,
  p_before_tracking_id text default null
)
returns table (
  tracking_id text,
  contributor_email text,
  spot_name text,
  submitted_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  email text := private.confirmed_email(reader);
begin
  if email is null then
    return;
  end if;
  if (p_before_at is null) <> (p_before_tracking_id is null) then
    raise exception 'invalid_cursor';
  end if;
  return query
  select
    p.tracking_id,
    lower(btrim(p.contributor_email)),
    left(btrim(regexp_replace(coalesce(p.payload ->> 'name', ''), '\s+', ' ', 'g')), 120),
    coalesce(p.submitted_at, p.created_at)
  from public.proposals p
  where lower(btrim(p.contributor_email)) = email
    and p.email_verified_at is not null
    and p.tracking_id is not null
    and (
      p_before_at is null
      or (coalesce(p.submitted_at, p.created_at), p.tracking_id) < (p_before_at, p_before_tracking_id)
    )
  order by coalesce(p.submitted_at, p.created_at) desc, p.tracking_id desc
  limit greatest(1, least(coalesce(p_limit, 20), 20));
end;
$$;

revoke all on function public.list_my_proposals_page(integer, timestamptz, text) from public, anon;
grant execute on function public.list_my_proposals_page(integer, timestamptz, text) to authenticated;
