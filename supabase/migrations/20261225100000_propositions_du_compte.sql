-- « Mes propositions » depuis n'importe quel appareil : propositions liées de
-- façon fiable au compte connecté.
--
-- Lien fiable : l'adresse de la proposition a été confirmée par le lien
-- envoyé au contributeur (proposals.email_verified_at) ET elle est égale à
-- l'adresse confirmée du compte (auth.users.email_confirmed_at). Les deux
-- confirmations prouvent le contrôle de la même boîte : c'est déjà la règle
-- des notifications du compte (20261211120000). Une proposition dont
-- l'adresse n'a jamais été confirmée n'est jamais rattachée : elle reste
-- suivie par le reçu enregistré sur le téléphone qui l'a envoyée.
--
-- Les fonctions ne renvoient que de quoi rebâtir le reçu de suivi (numéro de
-- suivi, adresse du compte, nom du spot, date d'envoi). Le statut, la
-- demande de précisions et la réponse passent ensuite par les routes
-- existantes du site (suivi par numéro + adresse), inchangées.
--
-- Session normale exigée (jamais une session de récupération). Migration
-- additive. Dépend de 20261214110000 (require_normal_session, confirmed_email).

create index if not exists proposals_contributor_email_lower_idx
  on public.proposals (lower(contributor_email), submitted_at desc)
  where email_verified_at is not null;

create or replace function public.list_my_proposals(p_limit integer default 20)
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
  order by coalesce(p.submitted_at, p.created_at) desc, p.id desc
  limit greatest(1, least(coalesce(p_limit, 20), 20));
end;
$$;

revoke all on function public.list_my_proposals(integer) from public, anon;
grant execute on function public.list_my_proposals(integer) to authenticated;
