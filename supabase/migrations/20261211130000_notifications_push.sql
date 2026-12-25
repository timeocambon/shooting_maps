-- Notifications push mobiles (alerte vers le centre de notifications).
--
-- 1. private.push_installations : une ligne par installation de
--    l'application (identifiant aléatoire généré sur le téléphone), liée à
--    un seul compte à la fois, avec son jeton Expo Push. Aucune donnée sur
--    le modèle, le nom ou les contacts du téléphone. Schéma `private` :
--    jamais exposé par l'API, jetons jamais renvoyés aux comptes.
-- 2. private.push_deliveries : une livraison par notification et par
--    installation (anti-doublon en cas de nouvel appel du webhook).
-- 3. RPC de l'application (auth.uid(), session de récupération refusée pour
--    l'enregistrement) : register_push_installation,
--    disable_push_installation, get_push_installation_state.
-- 4. public.get_my_notification : lecture d'une notification du compte
--    (ouverture d'un push).
-- 5. RPC de l'Edge Function `send-mobile-notification` (rôle service
--    uniquement) : claim_push_deliveries, complete_push_deliveries.
--
-- L'envoi est déclenché par un Database Webhook (INSERT sur
-- public.user_notifications), configuré à part : la création d'une
-- notification ou une décision de modération n'échoue jamais à cause du
-- service push. Migration additive.

-- ---------------------------------------------------------------------------
-- 1. Installations
-- ---------------------------------------------------------------------------

create table private.push_installations (
  id uuid primary key default extensions.gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  -- Identifiant aléatoire propre à l'installation (jamais matériel).
  installation_id uuid not null,
  expo_push_token text not null
    check (expo_push_token ~ '^Expo(nent)?PushToken\[[A-Za-z0-9_-]{8,200}\]$'),
  platform text not null check (platform in ('android', 'ios')),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  last_confirmed_at timestamptz not null default now(),
  disabled_at timestamptz,
  -- Une installation n'appartient qu'à un seul compte à la fois.
  constraint push_installations_installation_unique unique (installation_id),
  constraint push_installations_state check ((active and disabled_at is null) or (not active and disabled_at is not null))
);

-- Un jeton ne produit qu'un seul enregistrement actif.
create unique index push_installations_active_token_idx
  on private.push_installations (expo_push_token)
  where active;
create index push_installations_user_active_idx
  on private.push_installations (user_id)
  where active;

alter table private.push_installations enable row level security;
revoke all on table private.push_installations from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Livraisons (anti-doublon)
-- ---------------------------------------------------------------------------

create table private.push_deliveries (
  notification_id uuid not null references public.user_notifications (id) on delete cascade,
  installation_id uuid not null references private.push_installations (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'sent', 'failed')),
  attempts integer not null default 0 check (attempts >= 0),
  claimed_at timestamptz,
  ticket_id text check (ticket_id is null or char_length(ticket_id) <= 200),
  error_code text check (error_code is null or char_length(error_code) <= 80),
  updated_at timestamptz not null default now(),
  primary key (notification_id, installation_id)
);

create index push_deliveries_installation_idx on private.push_deliveries (installation_id);

alter table private.push_deliveries enable row level security;
revoke all on table private.push_deliveries from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. RPC de l'application
-- ---------------------------------------------------------------------------

-- Enregistre ou actualise l'installation présentée par l'application, pour
-- le compte connecté. Si elle appartenait à un autre compte (autre compte
-- connecté sur le même téléphone), elle lui est réaffectée. Le même jeton
-- sur une autre installation (réinstallation) y est désactivé.
create or replace function public.register_push_installation(
  p_installation_id uuid,
  p_expo_push_token text,
  p_platform text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.notification_reader();
  token text := btrim(coalesce(p_expo_push_token, ''));
begin
  if p_installation_id is null then
    raise exception 'invalid_installation';
  end if;
  if token !~ '^Expo(nent)?PushToken\[[A-Za-z0-9_-]{8,200}\]$' then
    raise exception 'invalid_token';
  end if;
  if p_platform is null or p_platform not in ('android', 'ios') then
    raise exception 'invalid_platform';
  end if;

  update private.push_installations i
  set active = false, disabled_at = now()
  where i.expo_push_token = token
    and i.installation_id <> p_installation_id
    and i.active;

  insert into private.push_installations (user_id, installation_id, expo_push_token, platform)
  values (reader, p_installation_id, token, p_platform)
  on conflict (installation_id) do update
  set user_id = excluded.user_id,
      expo_push_token = excluded.expo_push_token,
      platform = excluded.platform,
      active = true,
      disabled_at = null,
      last_confirmed_at = now();

  return true;
end;
$$;

-- Désactive l'installation présentée, si elle appartient au compte connecté
-- (accepté aussi pendant une récupération : fermeture de session).
create or replace function public.disable_push_installation(p_installation_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := auth.uid();
begin
  if reader is null then
    raise exception 'not_authenticated';
  end if;
  update private.push_installations i
  set active = false, disabled_at = now()
  where i.installation_id = p_installation_id
    and i.user_id = reader
    and i.active;
  return found;
end;
$$;

-- État de l'installation présentée pour le compte connecté (jamais le jeton).
create or replace function public.get_push_installation_state(p_installation_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.notification_reader();
  is_active boolean;
begin
  select i.active into is_active
  from private.push_installations i
  where i.installation_id = p_installation_id and i.user_id = reader;
  if is_active is null then
    return 'none';
  end if;
  return case when is_active then 'active' else 'inactive' end;
end;
$$;

-- Une notification du compte connecté (ouverture d'un push).
create or replace function public.get_my_notification(p_notification_id uuid)
returns table (
  id uuid,
  kind text,
  title text,
  body text,
  proposal_id uuid,
  tracking_id text,
  created_at timestamptz,
  read_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.notification_reader();
begin
  return query
  select n.id, n.kind, n.title, n.body, n.proposal_id, p.tracking_id, n.created_at, n.read_at
  from public.user_notifications n
  left join public.proposals p on p.id = n.proposal_id
  where n.id = p_notification_id and n.user_id = reader;
end;
$$;

revoke all on function public.register_push_installation(uuid, text, text) from public, anon;
revoke all on function public.disable_push_installation(uuid) from public, anon;
revoke all on function public.get_push_installation_state(uuid) from public, anon;
revoke all on function public.get_my_notification(uuid) from public, anon;
grant execute on function public.register_push_installation(uuid, text, text) to authenticated;
grant execute on function public.disable_push_installation(uuid) to authenticated;
grant execute on function public.get_push_installation_state(uuid) to authenticated;
grant execute on function public.get_my_notification(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. RPC de l'Edge Function (rôle service uniquement)
-- ---------------------------------------------------------------------------

-- Réserve les livraisons d'une notification récente vers les installations
-- actives de son destinataire. Une livraison déjà envoyée n'est jamais
-- renvoyée ; une livraison réservée depuis moins de 2 minutes (appel
-- concurrent) non plus.
create or replace function public.claim_push_deliveries(p_notification_id uuid)
returns table (installation uuid, expo_push_token text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  recipient uuid;
begin
  select n.user_id into recipient
  from public.user_notifications n
  where n.id = p_notification_id
    and n.created_at > now() - interval '1 hour';
  if recipient is null then
    return;
  end if;

  insert into private.push_deliveries (notification_id, installation_id)
  select p_notification_id, i.id
  from private.push_installations i
  where i.user_id = recipient and i.active
  on conflict (notification_id, installation_id) do nothing;

  return query
  with claimed as (
    update private.push_deliveries d
    set claimed_at = now(), attempts = d.attempts + 1, updated_at = now()
    from private.push_installations i
    where d.notification_id = p_notification_id
      and d.installation_id = i.id
      and i.active
      and i.user_id = recipient
      and d.status = 'pending'
      and d.attempts < 5
      and (d.claimed_at is null or d.claimed_at < now() - interval '2 minutes')
    returning d.installation_id
  )
  select i.id, i.expo_push_token
  from claimed c
  join private.push_installations i on i.id = c.installation_id;
end;
$$;

-- Résultats renvoyés par l'API Expo : [{ installation, status, ticket_id, error_code }]
-- status : 'sent' (accepté par Expo), 'invalid' (jeton à désactiver),
-- 'failed' (définitif), 'retry' (laissé en attente).
create or replace function public.complete_push_deliveries(
  p_notification_id uuid,
  p_results jsonb
)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  target uuid;
  outcome text;
  changed integer := 0;
begin
  if jsonb_typeof(p_results) <> 'array' or jsonb_array_length(p_results) > 500 then
    raise exception 'invalid_results';
  end if;
  for item in select value from jsonb_array_elements(p_results) loop
    begin
      target := (item ->> 'installation')::uuid;
    exception when others then
      continue;
    end;
    outcome := item ->> 'status';
    if outcome = 'retry' or outcome is null then
      continue;
    end if;
    update private.push_deliveries d
    set status = case when outcome = 'sent' then 'sent' else 'failed' end,
        ticket_id = case when outcome = 'sent' then left(item ->> 'ticket_id', 200) else null end,
        error_code = case when outcome = 'sent' then null else left(item ->> 'error_code', 80) end,
        updated_at = now()
    where d.notification_id = p_notification_id
      and d.installation_id = target
      and d.status = 'pending';
    if found then
      changed := changed + 1;
    end if;
    if outcome = 'invalid' then
      update private.push_installations i
      set active = false, disabled_at = now()
      where i.id = target and i.active;
    end if;
  end loop;
  return changed;
end;
$$;

revoke all on function public.claim_push_deliveries(uuid) from public, anon, authenticated;
revoke all on function public.complete_push_deliveries(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.claim_push_deliveries(uuid) to service_role;
grant execute on function public.complete_push_deliveries(uuid, jsonb) to service_role;
