-- Rattachement durable des propositions au compte qui les envoie.
--
-- Problème corrigé : list_my_proposals, list_my_proposals_page et la
-- création des notifications rapprochaient une proposition d'un compte par
-- son adresse e-mail. Une adresse peut changer de titulaire : un compte qui
-- récupère une ancienne adresse aurait vu, et reçu les notifications, des
-- propositions d'un autre.
--
-- 1. public.proposals.owner_user_id : compte de la session vérifiée qui a
--    créé la proposition (create_my_proposal). Jamais déduit d'une adresse
--    saisie. Non modifiable ensuite (déclencheur), y compris par l'équipe ;
--    remis à null seulement par la suppression du compte (owner_released_at
--    est alors daté). Le parcours de confirmation par e-mail est inchangé :
--    la proposition reste « email_pending » jusqu'au lien de confirmation.
-- 2. Anciennes propositions et envois sans compte : aucun rattachement
--    rétroactif. Le projet ne conserve aucune preuve d'origine indépendante
--    de l'adresse (pas d'identifiant de compte ni d'appareil à l'envoi, le
--    secret d'envoi est effacé à la confirmation). Le suivi par reçu
--    (numéro + adresse) reste disponible pour elles, comme avant.
-- 3. Accès par numéro + adresse (lookup_proposal_statuses,
--    reply_to_proposal_request) : inchangé pour une proposition sans
--    propriétaire ; pour une proposition rattachée, seulement si l'adresse
--    de la proposition est encore l'adresse confirmée du propriétaire.
--    Après un changement d'adresse du propriétaire, ou la suppression de
--    son compte, l'ancienne adresse n'ouvre plus rien.
-- 4. Accès par le compte (session normale, jamais une session de
--    récupération) : list_my_proposals et list_my_proposals_page
--    (redéfinies), get_my_proposal_statuses, reply_to_my_proposal_request.
--    Propriété vérifiée à chaque appel.
-- 5. Notifications : créées pour le propriétaire uniquement. Une
--    proposition sans propriétaire ne crée plus de notification de compte
--    (le contributeur reçoit toujours l'e-mail). Les notifications déjà
--    enregistrées restent au compte qui les a reçues ; le numéro de suivi
--    n'y est plus renvoyé que si la proposition appartient au lecteur, ou,
--    pour une proposition sans propriétaire, si son adresse est encore
--    l'adresse confirmée du lecteur.
-- 6. E-mails de modération : admin_get_proposal_contact donne l'adresse à
--    utiliser (adresse confirmée actuelle du propriétaire, sinon adresse
--    de la proposition ; aucune si le compte propriétaire a été supprimé).
--
-- Migration additive : aucune migration existante n'est modifiée ; les
-- fonctions redéfinies gardent leur signature.

-- ---------------------------------------------------------------------------
-- 1. Propriétaire
-- ---------------------------------------------------------------------------

alter table public.proposals
  add column if not exists owner_user_id uuid references auth.users (id) on delete set null,
  add column if not exists owner_released_at timestamptz;

comment on column public.proposals.owner_user_id is
  'Compte de la session vérifiée qui a créé la proposition (create_my_proposal). Jamais déduit d''une adresse.';
comment on column public.proposals.owner_released_at is
  'Date de suppression du compte propriétaire : la proposition n''est plus accessible par son adresse.';

create index if not exists proposals_owner_idx
  on public.proposals (owner_user_id, (coalesce(submitted_at, created_at)) desc, tracking_id desc)
  where owner_user_id is not null;

create or replace function private.guard_proposal_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.owner_user_id is not distinct from old.owner_user_id
    and new.owner_released_at is not distinct from old.owner_released_at then
    return new;
  end if;
  -- Suppression du compte (on delete set null) : propriétaire libéré, daté.
  if old.owner_user_id is not null and new.owner_user_id is null then
    new.owner_released_at := coalesce(old.owner_released_at, now());
    return new;
  end if;
  -- Rattachement à la création uniquement (create_my_proposal).
  if old.owner_user_id is null
    and old.owner_released_at is null
    and new.owner_released_at is null
    and old.state = 'email_pending'
    and current_setting('spotride.proposal_owner_claim', true) = 'on' then
    return new;
  end if;
  raise exception 'owner_immutable';
end;
$$;

revoke all on function private.guard_proposal_owner() from public, anon, authenticated;

-- À l'insertion : jamais de propriétaire fourni directement (y compris par
-- l'équipe, dont la politique RLS autorise l'écriture sur la table).
create or replace function private.guard_new_proposal_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (new.owner_user_id is not null or new.owner_released_at is not null)
    and coalesce(current_setting('spotride.proposal_owner_claim', true), '') <> 'on' then
    raise exception 'owner_immutable';
  end if;
  return new;
end;
$$;

revoke all on function private.guard_new_proposal_owner() from public, anon, authenticated;

drop trigger if exists proposals_guard_new_owner on public.proposals;
create trigger proposals_guard_new_owner
  before insert on public.proposals
  for each row execute function private.guard_new_proposal_owner();

drop trigger if exists proposals_guard_owner on public.proposals;
create trigger proposals_guard_owner
  before update of owner_user_id, owner_released_at on public.proposals
  for each row execute function private.guard_proposal_owner();

-- Une adresse ouvre-t-elle encore l'accès par numéro + adresse ?
create or replace function private.proposal_email_access(
  p_contributor_email text,
  p_owner uuid,
  p_released_at timestamptz
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_owner is null and p_released_at is null then true
    when p_owner is null then false
    else lower(btrim(coalesce(p_contributor_email, ''))) = coalesce(private.confirmed_email(p_owner), '')
  end;
$$;

revoke all on function private.proposal_email_access(text, uuid, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Création depuis une session vérifiée
-- ---------------------------------------------------------------------------

create or replace function public.create_my_proposal(
  p_payload jsonb,
  p_email text,
  p_pseudonym text,
  p_email_token_hash text,
  p_upload_secret_hash text,
  p_rights_declared boolean,
  p_people_confirmed boolean,
  p_charter_accepted boolean,
  p_terms_accepted boolean,
  p_privacy_accepted boolean
)
returns table (proposal_id uuid, tracking_id text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  owner uuid := private.require_normal_session();
  created record;
begin
  -- Mêmes contrôles et même état initial que le formulaire public.
  select * into created
  from public.create_public_proposal(
    p_payload, p_email, p_pseudonym, p_email_token_hash, p_upload_secret_hash,
    p_rights_declared, p_people_confirmed, p_charter_accepted, p_terms_accepted, p_privacy_accepted
  );

  perform set_config('spotride.proposal_owner_claim', 'on', true);
  update public.proposals p
  set owner_user_id = owner
  where p.id = created.proposal_id;
  perform set_config('spotride.proposal_owner_claim', 'off', true);

  return query select created.proposal_id, created.tracking_id;
end;
$$;

revoke all on function public.create_my_proposal(jsonb, text, text, text, text, boolean, boolean, boolean, boolean, boolean) from public, anon;
grant execute on function public.create_my_proposal(jsonb, text, text, text, text, boolean, boolean, boolean, boolean, boolean) to authenticated;

-- ---------------------------------------------------------------------------
-- 3. Accès par numéro + adresse (signatures inchangées)
-- ---------------------------------------------------------------------------

create or replace function public.lookup_proposal_statuses(
  p_items jsonb,
  p_client_key text
)
returns table (
  tracking_id text,
  status text,
  updated_at timestamptz,
  request_message text,
  requested_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  item_tracking text;
  item_email text;
  item_hash text;
  recent_failures integer;
  found_id uuid;
  found_state public.proposal_state;
  found_updated_at timestamptz;
  open_message text;
  open_requested_at timestamptz;
  seen text[] := array[]::text[];
begin
  if p_client_key is null or p_client_key !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_request';
  end if;

  if p_items is null
    or jsonb_typeof(p_items) <> 'array'
    or jsonb_array_length(p_items) not between 1 and 20 then
    raise exception 'invalid_request';
  end if;

  for item in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(item) <> 'object'
      or jsonb_typeof(item -> 'trackingId') is distinct from 'string'
      or jsonb_typeof(item -> 'email') is distinct from 'string'
      or (item ->> 'trackingId') !~ '^SPT-[A-Z0-9]{10}$'
      or char_length(btrim(item ->> 'email')) not between 3 and 320 then
      raise exception 'invalid_request';
    end if;
  end loop;

  delete from private.proposal_status_requests r where r.created_at < now() - interval '1 day';
  delete from private.proposal_status_failures f where f.created_at < now() - interval '1 day';

  if (
    select count(*) from private.proposal_status_requests r
    where r.client_key = p_client_key and r.created_at > now() - interval '10 minutes'
  ) >= 20 then
    raise exception 'rate_limit';
  end if;

  if (
    select count(*) from private.proposal_status_requests r
    where r.created_at > now() - interval '1 minute'
  ) >= 600 then
    raise exception 'rate_limit';
  end if;

  insert into private.proposal_status_requests (client_key, item_count)
  values (p_client_key, jsonb_array_length(p_items));

  for item in select value from jsonb_array_elements(p_items) loop
    item_tracking := item ->> 'trackingId';
    item_email := lower(btrim(item ->> 'email'));

    if item_tracking = any(seen) then
      continue;
    end if;
    seen := seen || item_tracking;

    item_hash := encode(extensions.digest(item_tracking, 'sha256'), 'hex');
    select count(*) into recent_failures
    from private.proposal_status_failures f
    where f.tracking_hash = item_hash and f.created_at > now() - interval '1 hour';

    found_id := null;
    found_state := null;
    found_updated_at := null;
    open_message := null;
    open_requested_at := null;
    if recent_failures < 10 then
      select p.id, p.state, p.updated_at
      into found_id, found_state, found_updated_at
      from public.proposals p
      where p.tracking_id = item_tracking
        and lower(p.contributor_email) = item_email
        and private.proposal_email_access(p.contributor_email, p.owner_user_id, p.owner_released_at);
    end if;

    tracking_id := item_tracking;
    if found_state is null then
      if recent_failures < 10 then
        insert into private.proposal_status_failures (tracking_hash) values (item_hash);
      end if;
      status := 'unknown';
      updated_at := null;
    else
      status := case found_state
        when 'draft' then 'email_pending'
        when 'email_pending' then 'email_pending'
        when 'submitted' then 'in_review'
        when 'changes_requested' then 'changes_requested'
        when 'approved' then 'published'
        when 'rejected' then 'rejected'
        when 'duplicate' then 'duplicate'
        when 'withdrawn' then 'withdrawn'
        else 'unknown'
      end;
      updated_at := case when status = 'unknown' then null else found_updated_at end;
      -- Seule la demande publique ouverte est exposée (jamais la note interne).
      if found_state = 'changes_requested' then
        select r.public_message, r.requested_at
        into open_message, open_requested_at
        from public.proposal_change_requests r
        where r.proposal_id = found_id and r.closed_at is null;
      end if;
    end if;
    request_message := open_message;
    requested_at := open_requested_at;
    return next;
  end loop;
end;
$$;


revoke all on function public.lookup_proposal_statuses(jsonb, text) from public, anon, authenticated;
grant execute on function public.lookup_proposal_statuses(jsonb, text) to service_role;

create or replace function public.reply_to_proposal_request(
  p_tracking_id text,
  p_email text,
  p_response text,
  p_idempotency_key text,
  p_client_key text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  normalized_email text := lower(btrim(coalesce(p_email, '')));
  response_text text := btrim(coalesce(p_response, ''));
  key_hash text;
  tracking_hash_value text;
  recent_failures integer;
  found_id uuid;
  found_state public.proposal_state;
  open_request_id uuid;
begin
  if p_client_key is null or p_client_key !~ '^[0-9a-f]{64}$'
    or p_tracking_id is null or p_tracking_id !~ '^SPT-[A-Z0-9]{10}$'
    or char_length(normalized_email) not between 3 and 320
    or p_idempotency_key is null or p_idempotency_key !~ '^[A-Za-z0-9-]{16,64}$' then
    raise exception 'invalid_request';
  end if;

  if char_length(response_text) not between 1 and 2000 then
    raise exception 'invalid_response';
  end if;

  delete from private.proposal_reply_requests r where r.created_at < now() - interval '1 day';

  if (
    select count(*) from private.proposal_reply_requests r
    where r.client_key = p_client_key and r.created_at > now() - interval '1 hour'
  ) >= 10 then
    raise exception 'rate_limit';
  end if;

  if (
    select count(*) from private.proposal_reply_requests r
    where r.created_at > now() - interval '1 minute'
  ) >= 120 then
    raise exception 'rate_limit';
  end if;

  insert into private.proposal_reply_requests (client_key) values (p_client_key);

  tracking_hash_value := encode(extensions.digest(p_tracking_id, 'sha256'), 'hex');
  key_hash := encode(extensions.digest(p_idempotency_key, 'sha256'), 'hex');

  -- Même verrou anti-essais que le suivi (échecs partagés par numéro).
  select count(*) into recent_failures
  from private.proposal_status_failures f
  where f.tracking_hash = tracking_hash_value and f.created_at > now() - interval '1 hour';

  if recent_failures < 10 then
    select p.id, p.state into found_id, found_state
    from public.proposals p
    where p.tracking_id = p_tracking_id
      and lower(p.contributor_email) = normalized_email
      and private.proposal_email_access(p.contributor_email, p.owner_user_id, p.owner_released_at)
    for update;
  end if;

  -- Double appui ou nouvelle tentative après une coupure : même clé, même
  -- résultat, aucune seconde réponse.
  if found_id is not null and exists (
    select 1 from public.proposal_change_requests r
    where r.proposal_id = found_id and r.response_key_hash = key_hash
  ) then
    return 'already_received';
  end if;

  if found_id is not null and found_state = 'changes_requested' then
    select r.id into open_request_id
    from public.proposal_change_requests r
    where r.proposal_id = found_id and r.closed_at is null
    for update;
  end if;

  -- Numéro inconnu, mauvais e-mail, aucune demande ouverte : même résultat.
  -- Pas d'exception : elle annulerait l'enregistrement de l'échec et de la
  -- requête, et la limitation ne compterait plus les essais.
  if open_request_id is null then
    if recent_failures < 10 then
      insert into private.proposal_status_failures (tracking_hash) values (tracking_hash_value);
    end if;
    return 'not_found';
  end if;

  update public.proposal_change_requests
  set response = response_text,
      response_key_hash = key_hash,
      responded_at = now(),
      closed_at = now()
  where id = open_request_id;

  -- Retour dans la file « En cours de vérification » (transition autorisée
  -- par private.validate_proposal_transition, journalisée par
  -- private.audit_state_change).
  update public.proposals
  set state = 'submitted'
  where id = found_id;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, next_state, details
  ) values (
    null,
    'proposal',
    found_id::text,
    'contributor_replied',
    'changes_requested',
    'submitted',
    jsonb_build_object('change_request_id', open_request_id)
  );

  return 'received';
end;
$$;


revoke all on function public.reply_to_proposal_request(text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.reply_to_proposal_request(text, text, text, text, text) to service_role;

-- ---------------------------------------------------------------------------
-- 4. Accès par le compte
-- ---------------------------------------------------------------------------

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
begin
  return query
  select
    p.tracking_id,
    lower(btrim(p.contributor_email)),
    left(btrim(regexp_replace(coalesce(p.payload ->> 'name', ''), '\s+', ' ', 'g')), 120),
    coalesce(p.submitted_at, p.created_at)
  from public.proposals p
  where p.owner_user_id = reader
    and p.tracking_id is not null
  order by coalesce(p.submitted_at, p.created_at) desc, p.tracking_id desc
  limit greatest(1, least(coalesce(p_limit, 20), 20));
end;
$$;

revoke all on function public.list_my_proposals(integer) from public, anon;
grant execute on function public.list_my_proposals(integer) to authenticated;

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
begin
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
  where p.owner_user_id = reader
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

-- Statut public des propositions du compte : même correspondance que le
-- suivi par reçu, demande publique ouverte seulement. Numéro qui
-- n'appartient pas au compte : « unknown », comme un numéro inexistant.
create or replace function public.get_my_proposal_statuses(p_tracking_ids text[])
returns table (
  tracking_id text,
  status text,
  updated_at timestamptz,
  request_message text,
  requested_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
begin
  if p_tracking_ids is null
    or cardinality(p_tracking_ids) not between 1 and 20
    or exists (select 1 from unnest(p_tracking_ids) t where t is null or t !~ '^SPT-[A-Z0-9]{10}$') then
    raise exception 'invalid_request';
  end if;
  return query
  with wanted as (
    select distinct on (t) t as tracking, ord
    from unnest(p_tracking_ids) with ordinality as u(t, ord)
    order by t, ord
  ),
  owned as (
    select
      w.tracking,
      w.ord,
      case p.state
        when 'draft' then 'email_pending'
        when 'email_pending' then 'email_pending'
        when 'submitted' then 'in_review'
        when 'changes_requested' then 'changes_requested'
        when 'approved' then 'published'
        when 'rejected' then 'rejected'
        when 'duplicate' then 'duplicate'
        when 'withdrawn' then 'withdrawn'
        else 'unknown'
      end as public_status,
      p.updated_at as changed_at,
      p.id as pid,
      p.state as pstate
    from wanted w
    left join public.proposals p
      on p.tracking_id = w.tracking and p.owner_user_id = reader
  )
  select
    o.tracking,
    coalesce(o.public_status, 'unknown'),
    case when o.public_status is null or o.public_status = 'unknown' then null else o.changed_at end,
    r.public_message,
    r.requested_at
  from owned o
  left join public.proposal_change_requests r
    on o.pstate = 'changes_requested' and r.proposal_id = o.pid and r.closed_at is null
  order by o.ord;
end;
$$;

revoke all on function public.get_my_proposal_statuses(text[]) from public, anon;
grant execute on function public.get_my_proposal_statuses(text[]) to authenticated;

-- Réponse à une demande de précisions depuis le compte propriétaire :
-- mêmes règles que reply_to_proposal_request (idempotence, limitation,
-- résultat neutre), propriété vérifiée au lieu de l'adresse.
create or replace function public.reply_to_my_proposal_request(
  p_tracking_id text,
  p_response text,
  p_idempotency_key text
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  account_key text := encode(extensions.digest('account:' || reader::text, 'sha256'), 'hex');
  response_text text := btrim(coalesce(p_response, ''));
  key_hash text;
  found_id uuid;
  found_state public.proposal_state;
  open_request_id uuid;
begin
  if p_tracking_id is null or p_tracking_id !~ '^SPT-[A-Z0-9]{10}$'
    or p_idempotency_key is null or p_idempotency_key !~ '^[A-Za-z0-9-]{16,64}$' then
    raise exception 'invalid_request';
  end if;
  if char_length(response_text) not between 1 and 2000 then
    raise exception 'invalid_response';
  end if;

  delete from private.proposal_reply_requests r where r.created_at < now() - interval '1 day';
  if (
    select count(*) from private.proposal_reply_requests r
    where r.client_key = account_key and r.created_at > now() - interval '1 hour'
  ) >= 10 then
    raise exception 'rate_limit';
  end if;
  insert into private.proposal_reply_requests (client_key) values (account_key);

  key_hash := encode(extensions.digest(p_idempotency_key, 'sha256'), 'hex');

  select p.id, p.state into found_id, found_state
  from public.proposals p
  where p.tracking_id = p_tracking_id
    and p.owner_user_id = reader
  for update;

  if found_id is not null and exists (
    select 1 from public.proposal_change_requests r
    where r.proposal_id = found_id and r.response_key_hash = key_hash
  ) then
    return 'already_received';
  end if;

  if found_id is not null and found_state = 'changes_requested' then
    select r.id into open_request_id
    from public.proposal_change_requests r
    where r.proposal_id = found_id and r.closed_at is null
    for update;
  end if;

  if open_request_id is null then
    return 'not_found';
  end if;

  update public.proposal_change_requests
  set response = response_text,
      response_key_hash = key_hash,
      responded_at = now(),
      closed_at = now()
  where id = open_request_id;

  update public.proposals
  set state = 'submitted'
  where id = found_id;

  insert into public.moderation_actions (
    actor_user_id, entity_type, entity_id, action, previous_state, next_state, details
  ) values (
    reader,
    'proposal',
    found_id::text,
    'contributor_replied',
    'changes_requested',
    'submitted',
    jsonb_build_object('change_request_id', open_request_id, 'channel', 'account')
  );

  return 'received';
end;
$$;

revoke all on function public.reply_to_my_proposal_request(text, text, text) from public, anon;
grant execute on function public.reply_to_my_proposal_request(text, text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Notifications : propriétaire uniquement
-- ---------------------------------------------------------------------------

create or replace function private.notify_proposal_state_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  recipient uuid;
  notification_kind text;
  notification_title text;
  notification_body text;
  notification_key text;
  open_request uuid;
  proposal_name text;
  label text;
begin
  if new.state is not distinct from old.state then
    return null;
  end if;
  if new.state not in ('changes_requested', 'approved', 'rejected', 'duplicate') then
    return null;
  end if;

  -- Rattachement durable uniquement : jamais par l'adresse e-mail.
  recipient := new.owner_user_id;
  if recipient is null then
    return null;
  end if;

  proposal_name := left(btrim(regexp_replace(coalesce(new.payload ->> 'name', ''), '\s+', ' ', 'g')), 80);
  label := case
    when proposal_name <> '' then 'ta proposition « ' || proposal_name || ' »'
    else 'ta proposition ' || new.tracking_id
  end;

  if new.state = 'changes_requested' then
    select r.id into open_request
    from public.proposal_change_requests r
    where r.proposal_id = new.id and r.closed_at is null
    order by r.requested_at desc
    limit 1;
    notification_kind := 'proposal_changes_requested';
    notification_title := 'Précisions demandées';
    notification_body := 'L’équipe Spotride a besoin de précisions sur ' || label
      || '. Ouvre-la pour lire la demande et répondre.';
    notification_key := 'proposal:' || new.id || ':changes_requested:'
      || coalesce(open_request::text, to_char(now(), 'YYYYMMDDHH24MISSUS'));
  elsif new.state = 'approved' then
    notification_kind := 'proposal_approved';
    notification_title := 'Proposition publiée';
    notification_body := 'Bonne nouvelle : ' || label || ' a été acceptée et publiée sur Spotride. Merci !';
    notification_key := 'proposal:' || new.id || ':approved';
  elsif new.state = 'rejected' then
    notification_kind := 'proposal_rejected';
    notification_title := 'Proposition non retenue';
    notification_body := 'Après vérification, ' || label || ' n’a pas été retenue.';
    notification_key := 'proposal:' || new.id || ':rejected';
  else
    notification_kind := 'proposal_duplicate';
    notification_title := 'Spot déjà présent';
    notification_body := 'Merci ! ' || initcap(left(label, 1)) || substr(label, 2)
      || ' correspond à un spot déjà présent sur Spotride.';
    notification_key := 'proposal:' || new.id || ':duplicate';
  end if;

  begin
    insert into public.user_notifications (user_id, kind, proposal_id, title, body, event_key)
    values (recipient, notification_kind, new.id, notification_title, left(notification_body, 300), notification_key)
    on conflict (user_id, event_key) do nothing;
  exception when others then
    raise warning 'user_notification_skipped';
  end;

  return null;
end;
$$;

revoke all on function private.notify_proposal_state_change() from public, anon, authenticated;

-- Numéro de suivi d'une notification : seulement s'il est encore attribuable
-- au lecteur (voir l'en-tête, point 5).
create or replace function private.notification_tracking(p_proposal_id uuid, p_reader uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select p.tracking_id
  from public.proposals p
  where p.id = p_proposal_id
    and (
      p.owner_user_id = p_reader
      or (
        p.owner_user_id is null
        and p.owner_released_at is null
        and lower(btrim(p.contributor_email)) = coalesce(private.confirmed_email(p_reader), '')
      )
    );
$$;

revoke all on function private.notification_tracking(uuid, uuid) from public, anon, authenticated;

create or replace function public.list_my_notifications(
  p_before_created_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 20
)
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
  page_size integer := least(greatest(coalesce(p_limit, 20), 1), 50);
begin
  return query
  select n.id, n.kind, n.title, n.body, n.proposal_id,
    private.notification_tracking(n.proposal_id, reader), n.created_at, n.read_at
  from public.user_notifications n
  where n.user_id = reader
    and (
      p_before_created_at is null
      or n.created_at < p_before_created_at
      or (n.created_at = p_before_created_at and p_before_id is not null and n.id < p_before_id)
    )
  order by n.created_at desc, n.id desc
  limit page_size;
end;
$$;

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
  select n.id, n.kind, n.title, n.body, n.proposal_id,
    private.notification_tracking(n.proposal_id, reader), n.created_at, n.read_at
  from public.user_notifications n
  where n.id = p_notification_id and n.user_id = reader;
end;
$$;

-- ---------------------------------------------------------------------------
-- 6. Adresse des e-mails de modération (équipe uniquement)
-- ---------------------------------------------------------------------------

create or replace function public.admin_get_proposal_contact(p_proposal_id uuid)
returns table (email text, tracking_id text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  return query
  select
    case
      when p.owner_user_id is not null then private.confirmed_email(p.owner_user_id)
      when p.owner_released_at is not null then null
      else lower(btrim(p.contributor_email))
    end,
    p.tracking_id
  from public.proposals p
  where p.id = p_proposal_id;
end;
$$;

revoke all on function public.admin_get_proposal_contact(uuid) from public, anon;
grant execute on function public.admin_get_proposal_contact(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 7. Audit des notifications enregistrées avec l'ancienne règle
-- ---------------------------------------------------------------------------

-- Notifications de propositions sans propriétaire, dont l'adresse n'est plus
-- celle du compte destinataire : attribution impossible à confirmer. Elles
-- restent au compte qui les a reçues (elles ne contiennent que le nom de la
-- proposition) ; leur numéro de suivi n'est plus renvoyé. Équipe uniquement,
-- comptes uniquement (aucune adresse ni identifiant de compte renvoyé).
create or replace function public.admin_audit_legacy_notifications()
returns table (
  legacy_total bigint,
  still_matching bigint,
  unverifiable bigint,
  proposal_deleted bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_administrator() then
    raise exception 'forbidden';
  end if;
  return query
  select
    count(*) filter (where p.id is null or p.owner_user_id is null),
    count(*) filter (where p.id is not null and p.owner_user_id is null and p.owner_released_at is null
      and lower(btrim(p.contributor_email)) = coalesce(private.confirmed_email(n.user_id), '')),
    count(*) filter (where p.id is not null and p.owner_user_id is null
      and (p.owner_released_at is not null
        or lower(btrim(p.contributor_email)) <> coalesce(private.confirmed_email(n.user_id), ''))),
    count(*) filter (where p.id is null)
  from public.user_notifications n
  left join public.proposals p on p.id = n.proposal_id
  where n.kind like 'proposal_%';
end;
$$;

revoke all on function public.admin_audit_legacy_notifications() from public, anon;
grant execute on function public.admin_audit_legacy_notifications() to authenticated;
