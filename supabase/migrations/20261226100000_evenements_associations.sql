-- Événements publiés par des associations (application mobile).
--
-- 1. Données séparées des spots permanents :
--    - public.associations : associations reconnues par l'équipe ;
--    - public.association_members : comptes autorisés à gérer les
--      événements d'une association ;
--    - public.association_access_requests : demandes d'accès organisateur
--      (nom, commune, lien public facultatif) ;
--    - public.association_events : événements (brouillon → validation →
--      publication), point de rendez-vous public, horaires en UTC avec le
--      fuseau d'affichage (Europe/Paris).
--    Aucune de ces tables n'est lisible ni modifiable directement par
--    `anon` ou `authenticated` : tout passe par les fonctions ci-dessous.
-- 2. Lecture publique (anon et authenticated) : list_public_events et
--    get_public_event ne renvoient que les événements publiés dont l'heure
--    de fin n'est pas passée (filtre `ends_at > now()` évalué à chaque
--    requête : aucun retrait ne dépend d'une tâche planifiée) et seulement
--    les champs destinés aux visiteurs (ni compte, ni e-mail, ni motif de
--    modération, ni lien d'identification de l'association).
-- 3. Organisateur (session normale, jamais de récupération de mot de
--    passe) : l'appartenance à l'association est vérifiée dans la base à
--    chaque lecture et à chaque écriture. Une modification du contenu, du
--    lieu ou des horaires d'un événement publié le remet en validation
--    (retrait immédiat de l'affichage public). Fin postérieure au début
--    imposée par contrainte et par fonction. Version comparée sous verrou.
-- 4. Équipe (private.is_staff : rôle + AAL2) : décision sur les demandes
--    d'accès, publication, refus motivé, retrait motivé d'un événement
--    publié. Chaque décision est journalisée dans public.moderation_actions,
--    dans la même transaction.
--
-- Migration additive : aucune table ni fonction existante n'est modifiée,
-- sauf la liste des types d'entités acceptés par le journal (élargie).

-- ---------------------------------------------------------------------------
-- 0. Journal : nouveaux types d'entités
-- ---------------------------------------------------------------------------

alter table public.moderation_actions
  drop constraint moderation_actions_entity_type_check;
alter table public.moderation_actions
  add constraint moderation_actions_entity_type_check
  check (entity_type in (
    'spot', 'proposal', 'report', 'photo', 'setting', 'admin_user', 'withdrawal_request',
    'photographer', 'photographer_review',
    'association', 'association_request', 'association_event'
  ));

-- ---------------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------------

-- Lien HTTPS public : schéma https, hôte avec un point, sans espace, borné.
create or replace function private.is_public_https_url(p_url text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_url is null or (
    char_length(p_url) between 12 and 500
    and p_url ~ '^https://[A-Za-z0-9.-]+\.[A-Za-z]{2,}(:[0-9]{1,5})?([/?#][^[:space:]]*)?$'
  );
$$;
revoke all on function private.is_public_https_url(text) from public, anon, authenticated;

create table public.associations (
  id uuid primary key default extensions.gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 2 and 120),
  municipality text not null check (char_length(btrim(municipality)) between 1 and 120),
  -- Lien d'identification fourni avec la demande (réservé à l'équipe).
  public_url text check (private.is_public_https_url(public_url)),
  state text not null default 'active' check (state in ('active', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.association_members (
  association_id uuid not null references public.associations (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (association_id, user_id)
);
create index association_members_user_idx on public.association_members (user_id);

create table public.association_access_requests (
  id uuid primary key default extensions.gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  association_name text not null check (char_length(btrim(association_name)) between 2 and 120),
  municipality text not null check (char_length(btrim(municipality)) between 1 and 120),
  insee_code text check (insee_code is null or insee_code ~ '^[0-9][0-9AB][0-9]{3}$'),
  public_url text check (private.is_public_https_url(public_url)),
  state text not null default 'pending' check (state in ('pending', 'approved', 'rejected')),
  decision_reason text check (decision_reason is null or char_length(btrim(decision_reason)) between 3 and 500),
  association_id uuid references public.associations (id) on delete set null,
  decided_by uuid references auth.users (id) on delete set null,
  decided_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
-- Une seule demande en attente par compte.
create unique index association_access_requests_one_pending
  on public.association_access_requests (user_id) where state = 'pending';
create index association_access_requests_queue_idx
  on public.association_access_requests (state, created_at);

create table public.association_events (
  id uuid primary key default extensions.gen_random_uuid(),
  association_id uuid not null references public.associations (id) on delete cascade,
  created_by uuid references auth.users (id) on delete set null,
  -- Clé de création stable (envoi rejoué après une coupure : pas de doublon).
  request_key uuid unique,
  title text not null check (char_length(btrim(title)) between 3 and 120),
  description text not null check (char_length(btrim(description)) between 20 and 2000),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  -- Fuseau d'affichage des horaires (stockés en UTC).
  time_zone text not null default 'Europe/Paris' check (time_zone = 'Europe/Paris'),
  municipality text not null check (char_length(btrim(municipality)) between 1 and 120),
  postal_code text check (postal_code is null or postal_code ~ '^[0-9]{5}$'),
  insee_code text check (insee_code is null or insee_code ~ '^[0-9][0-9AB][0-9]{3}$'),
  -- Point de rendez-vous public (jamais une adresse privée exigée).
  meeting_point text check (meeting_point is null or char_length(btrim(meeting_point)) between 3 and 200),
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  info_url text check (private.is_public_https_url(info_url)),
  state text not null default 'draft'
    check (state in ('draft', 'pending', 'published', 'rejected', 'cancelled', 'withdrawn')),
  -- Motif de refus ou de retrait (affiché à l'organisateur, jamais au public).
  moderation_reason text check (moderation_reason is null or char_length(btrim(moderation_reason)) between 3 and 500),
  version integer not null default 1,
  submitted_at timestamptz,
  published_at timestamptz,
  decided_at timestamptz,
  decided_by uuid references auth.users (id) on delete set null,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint association_events_end_after_start check (ends_at > starts_at),
  constraint association_events_max_duration check (ends_at - starts_at <= interval '14 days')
);
create index association_events_public_idx
  on public.association_events (ends_at) where state = 'published';
create index association_events_association_idx
  on public.association_events (association_id, starts_at desc);
create index association_events_queue_idx
  on public.association_events (state, submitted_at);

alter table public.associations enable row level security;
alter table public.association_members enable row level security;
alter table public.association_access_requests enable row level security;
alter table public.association_events enable row level security;
revoke all on public.associations, public.association_members,
  public.association_access_requests, public.association_events
  from public, anon, authenticated;

comment on table public.association_events is
  'Événements temporaires des associations. Lecture publique uniquement par list_public_events / get_public_event (publiés et non terminés).';

-- ---------------------------------------------------------------------------
-- 2. Aides internes
-- ---------------------------------------------------------------------------

-- Appartenance du compte appelant à une association active.
create or replace function private.can_manage_association(p_association_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.association_members m
    join public.associations a on a.id = m.association_id
    where m.association_id = p_association_id
      and m.user_id = p_user_id
      and a.state = 'active'
  );
$$;
revoke all on function private.can_manage_association(uuid, uuid) from public, anon, authenticated;

-- Statut affiché : un événement non clos dont l'heure de fin est passée est « terminé ».
create or replace function private.event_display_state(p_state text, p_ends_at timestamptz)
returns text
language sql
stable
set search_path = ''
as $$
  select case
    when p_state in ('draft', 'pending', 'published', 'rejected') and p_ends_at <= now() then 'ended'
    else p_state
  end;
$$;
revoke all on function private.event_display_state(text, timestamptz) from public, anon;
grant execute on function private.event_display_state(text, timestamptz) to authenticated;

create or replace function private.clean_text(p_value text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(regexp_replace(coalesce(p_value, ''), '[\x01-\x09\x0B-\x1F\x7F]', '', 'g')), '');
$$;
revoke all on function private.clean_text(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Lecture publique
-- ---------------------------------------------------------------------------

-- Événements visibles : publiés, association active, fin non passée.
-- `server_now` permet à l'application de calculer « en cours » et
-- l'expiration avec l'heure du serveur.
create or replace function public.list_public_events()
returns table (
  id uuid,
  title text,
  association_name text,
  starts_at timestamptz,
  ends_at timestamptz,
  time_zone text,
  municipality text,
  latitude double precision,
  longitude double precision,
  server_now timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select e.id, e.title, a.name, e.starts_at, e.ends_at, e.time_zone, e.municipality,
         e.latitude, e.longitude, now()
  from public.association_events e
  join public.associations a on a.id = e.association_id
  where e.state = 'published'
    and e.ends_at > now()
    and a.state = 'active'
  order by e.starts_at, e.id
  limit 500;
$$;

create or replace function public.get_public_event(p_event_id uuid)
returns table (
  id uuid,
  title text,
  description text,
  association_name text,
  starts_at timestamptz,
  ends_at timestamptz,
  time_zone text,
  municipality text,
  postal_code text,
  meeting_point text,
  latitude double precision,
  longitude double precision,
  info_url text,
  server_now timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select e.id, e.title, e.description, a.name, e.starts_at, e.ends_at, e.time_zone,
         e.municipality, e.postal_code, e.meeting_point, e.latitude, e.longitude,
         e.info_url, now()
  from public.association_events e
  join public.associations a on a.id = e.association_id
  where e.id = p_event_id
    and e.state = 'published'
    and e.ends_at > now()
    and a.state = 'active';
$$;

revoke all on function public.list_public_events() from public;
revoke all on function public.get_public_event(uuid) from public;
grant execute on function public.list_public_events() to anon, authenticated;
grant execute on function public.get_public_event(uuid) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Demande d'accès association (compte connecté)
-- ---------------------------------------------------------------------------

create or replace function public.request_association_access(
  p_association_name text,
  p_municipality text,
  p_insee_code text default null,
  p_public_url text default null
)
returns table (id uuid, state text, created_at timestamptz)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  v_name text := private.clean_text(p_association_name);
  v_municipality text := private.clean_text(p_municipality);
  v_url text := private.clean_text(p_public_url);
  v_insee text := private.clean_text(p_insee_code);
  created public.association_access_requests%rowtype;
begin
  if private.confirmed_email(reader) is null then
    raise exception 'email_not_confirmed';
  end if;
  if v_name is null or char_length(v_name) not between 2 and 120 then
    raise exception 'invalid_name';
  end if;
  if v_municipality is null or char_length(v_municipality) > 120 then
    raise exception 'invalid_municipality';
  end if;
  if v_insee is not null and v_insee !~ '^[0-9][0-9AB][0-9]{3}$' then
    raise exception 'invalid_municipality';
  end if;
  if not private.is_public_https_url(v_url) then
    raise exception 'invalid_url';
  end if;

  -- Envois simultanés du même compte : sérialisés.
  perform pg_advisory_xact_lock(hashtextextended('association_request:' || reader::text, 0));
  if exists (
    select 1 from public.association_access_requests r
    where r.user_id = reader and r.state = 'pending'
  ) then
    raise exception 'request_pending';
  end if;
  if (
    select count(*) from public.association_access_requests r
    where r.user_id = reader and r.created_at > now() - interval '30 days'
  ) >= 3 then
    raise exception 'rate_limit';
  end if;

  insert into public.association_access_requests
    (user_id, association_name, municipality, insee_code, public_url)
  values (reader, v_name, v_municipality, v_insee, v_url)
  returning * into created;

  return query select created.id, created.state, created.created_at;
end;
$$;

-- Demandes du compte (les plus récentes d'abord) : statut et motif éventuel.
create or replace function public.list_my_association_requests()
returns table (
  id uuid,
  association_name text,
  municipality text,
  public_url text,
  state text,
  decision_reason text,
  created_at timestamptz,
  decided_at timestamptz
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
  select r.id, r.association_name, r.municipality, r.public_url, r.state,
         case when r.state = 'rejected' then r.decision_reason else null end,
         r.created_at, r.decided_at
  from public.association_access_requests r
  where r.user_id = reader
  order by r.created_at desc
  limit 10;
end;
$$;

-- Associations gérées par le compte.
create or replace function public.list_my_associations()
returns table (association_id uuid, name text, municipality text, joined_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
begin
  return query
  select a.id, a.name, a.municipality, m.created_at
  from public.association_members m
  join public.associations a on a.id = m.association_id
  where m.user_id = reader and a.state = 'active'
  order by a.name, a.id;
end;
$$;

revoke all on function public.request_association_access(text, text, text, text) from public, anon;
revoke all on function public.list_my_association_requests() from public, anon;
revoke all on function public.list_my_associations() from public, anon;
grant execute on function public.request_association_access(text, text, text, text) to authenticated;
grant execute on function public.list_my_association_requests() to authenticated;
grant execute on function public.list_my_associations() to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Espace « Mes événements » (organisateur)
-- ---------------------------------------------------------------------------

-- Tous les événements des associations du compte, y compris passés.
create or replace function public.list_my_events()
returns table (
  id uuid,
  association_id uuid,
  association_name text,
  title text,
  starts_at timestamptz,
  ends_at timestamptz,
  time_zone text,
  municipality text,
  state text,
  display_state text,
  moderation_reason text,
  version integer,
  updated_at timestamptz,
  server_now timestamptz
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
  select e.id, e.association_id, a.name, e.title, e.starts_at, e.ends_at, e.time_zone,
         e.municipality, e.state, private.event_display_state(e.state, e.ends_at),
         e.moderation_reason, e.version, e.updated_at, now()
  from public.association_events e
  join public.associations a on a.id = e.association_id
  where private.can_manage_association(e.association_id, reader)
  order by e.ends_at desc, e.id
  limit 200;
end;
$$;

create or replace function public.get_my_event(p_event_id uuid)
returns table (
  id uuid,
  association_id uuid,
  association_name text,
  title text,
  description text,
  starts_at timestamptz,
  ends_at timestamptz,
  time_zone text,
  municipality text,
  postal_code text,
  insee_code text,
  meeting_point text,
  latitude double precision,
  longitude double precision,
  info_url text,
  state text,
  display_state text,
  moderation_reason text,
  version integer,
  updated_at timestamptz,
  server_now timestamptz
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
  select e.id, e.association_id, a.name, e.title, e.description, e.starts_at, e.ends_at,
         e.time_zone, e.municipality, e.postal_code, e.insee_code, e.meeting_point,
         e.latitude, e.longitude, e.info_url, e.state,
         private.event_display_state(e.state, e.ends_at), e.moderation_reason,
         e.version, e.updated_at, now()
  from public.association_events e
  join public.associations a on a.id = e.association_id
  where e.id = p_event_id
    and private.can_manage_association(e.association_id, reader);
end;
$$;

-- Enregistrement (création ou modification) d'un événement.
--   p_submit = false : brouillon ; true : envoi en validation.
--   Événement publié modifié : toujours remis en validation (« resubmitted »),
--   retiré de l'affichage public dans la même transaction.
--   Résultats : created | existing | saved | submitted | resubmitted |
--   unchanged | conflict (version différente : rien n'est écrit).
create or replace function public.save_my_event(
  p_event_id uuid,
  p_association_id uuid,
  p_expected_version integer,
  p_request_key uuid,
  p_title text,
  p_description text,
  p_starts_at timestamptz,
  p_ends_at timestamptz,
  p_municipality text,
  p_postal_code text,
  p_insee_code text,
  p_meeting_point text,
  p_latitude double precision,
  p_longitude double precision,
  p_info_url text,
  p_submit boolean
)
returns table (outcome text, event_id uuid, state text, version integer)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  v_title text := private.clean_text(p_title);
  v_description text := private.clean_text(p_description);
  v_municipality text := private.clean_text(p_municipality);
  v_postal text := private.clean_text(p_postal_code);
  v_insee text := private.clean_text(p_insee_code);
  v_meeting text := private.clean_text(p_meeting_point);
  v_url text := private.clean_text(p_info_url);
  current_row public.association_events%rowtype;
  previous public.association_events%rowtype;
  next_state text;
  changed boolean;
  result_outcome text;
begin
  -- Validation (mêmes règles que l'application, appliquées ici).
  if v_title is null or char_length(v_title) not between 3 and 120 then
    raise exception 'invalid_title';
  end if;
  if v_description is null or char_length(v_description) not between 20 and 2000 then
    raise exception 'invalid_description';
  end if;
  if p_starts_at is null or p_ends_at is null then
    raise exception 'invalid_schedule';
  end if;
  if p_ends_at <= p_starts_at then
    raise exception 'end_before_start';
  end if;
  if p_ends_at - p_starts_at > interval '14 days' then
    raise exception 'invalid_duration';
  end if;
  if p_starts_at > now() + interval '1 year' then
    raise exception 'invalid_schedule';
  end if;
  if v_municipality is null or char_length(v_municipality) > 120 then
    raise exception 'invalid_municipality';
  end if;
  if v_postal is not null and v_postal !~ '^[0-9]{5}$' then
    raise exception 'invalid_municipality';
  end if;
  if v_insee is not null and v_insee !~ '^[0-9][0-9AB][0-9]{3}$' then
    raise exception 'invalid_municipality';
  end if;
  if v_meeting is not null and char_length(v_meeting) not between 3 and 200 then
    raise exception 'invalid_meeting_point';
  end if;
  if p_latitude is null or p_longitude is null
    or p_latitude not between -90 and 90 or p_longitude not between -180 and 180
    or (p_latitude = 0 and p_longitude = 0) then
    raise exception 'invalid_location';
  end if;
  if not private.is_public_https_url(v_url) then
    raise exception 'invalid_url';
  end if;
  if coalesce(p_submit, false) and p_ends_at <= now() then
    raise exception 'event_ended';
  end if;

  -- Création ---------------------------------------------------------------
  if p_event_id is null then
    if p_association_id is null or not private.can_manage_association(p_association_id, reader) then
      raise exception 'forbidden';
    end if;
    if p_request_key is null then
      raise exception 'invalid_request';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('association_event:' || p_request_key::text, 0));
    select * into previous from public.association_events e where e.request_key = p_request_key;
    if previous.id is not null then
      if previous.created_by is distinct from reader
        or not private.can_manage_association(previous.association_id, reader) then
        raise exception 'request_key_conflict';
      end if;
      return query select 'existing'::text, previous.id, previous.state, previous.version;
      return;
    end if;
    if (
      select count(*) from public.association_events e
      where e.association_id = p_association_id and e.created_at > now() - interval '1 day'
    ) >= 20 then
      raise exception 'rate_limit';
    end if;

    next_state := case when coalesce(p_submit, false) then 'pending' else 'draft' end;
    insert into public.association_events (
      association_id, created_by, request_key, title, description, starts_at, ends_at,
      municipality, postal_code, insee_code, meeting_point, latitude, longitude, info_url,
      state, submitted_at
    ) values (
      p_association_id, reader, p_request_key, v_title, v_description, p_starts_at, p_ends_at,
      v_municipality, v_postal, v_insee, v_meeting, p_latitude, p_longitude, v_url,
      next_state, case when next_state = 'pending' then now() end
    ) returning * into current_row;
    return query select 'created'::text, current_row.id, current_row.state, current_row.version;
    return;
  end if;

  -- Modification -----------------------------------------------------------
  select * into current_row from public.association_events e where e.id = p_event_id for update;
  if current_row.id is null
    or not private.can_manage_association(current_row.association_id, reader) then
    raise exception 'event_not_found';
  end if;
  if p_association_id is not null and p_association_id <> current_row.association_id then
    raise exception 'forbidden';
  end if;
  if p_expected_version is null or current_row.version <> p_expected_version then
    return query select 'conflict'::text, current_row.id, current_row.state, current_row.version;
    return;
  end if;
  if current_row.state in ('cancelled', 'withdrawn')
    or private.event_display_state(current_row.state, current_row.ends_at) = 'ended' then
    raise exception 'not_editable';
  end if;

  changed :=
    current_row.title is distinct from v_title
    or current_row.description is distinct from v_description
    or current_row.starts_at is distinct from p_starts_at
    or current_row.ends_at is distinct from p_ends_at
    or current_row.municipality is distinct from v_municipality
    or current_row.postal_code is distinct from v_postal
    or current_row.insee_code is distinct from v_insee
    or current_row.meeting_point is distinct from v_meeting
    or current_row.latitude is distinct from p_latitude
    or current_row.longitude is distinct from p_longitude
    or current_row.info_url is distinct from v_url;

  if current_row.state = 'published' then
    if not changed then
      return query select 'unchanged'::text, current_row.id, current_row.state, current_row.version;
      return;
    end if;
    next_state := 'pending';
    result_outcome := 'resubmitted';
  elsif coalesce(p_submit, false) then
    next_state := 'pending';
    result_outcome := 'submitted';
  else
    next_state := 'draft';
    result_outcome := 'saved';
  end if;

  if not changed and next_state = current_row.state then
    return query select 'unchanged'::text, current_row.id, current_row.state, current_row.version;
    return;
  end if;

  update public.association_events e set
    title = v_title,
    description = v_description,
    starts_at = p_starts_at,
    ends_at = p_ends_at,
    municipality = v_municipality,
    postal_code = v_postal,
    insee_code = v_insee,
    meeting_point = v_meeting,
    latitude = p_latitude,
    longitude = p_longitude,
    info_url = v_url,
    state = next_state,
    submitted_at = case when next_state = 'pending' then now() else e.submitted_at end,
    -- Le motif d'un ancien refus disparaît dès un nouvel envoi.
    moderation_reason = case when next_state = 'pending' then null else e.moderation_reason end,
    version = e.version + 1,
    updated_at = now()
  where e.id = current_row.id
  returning * into current_row;

  return query select result_outcome, current_row.id, current_row.state, current_row.version;
end;
$$;

-- Annulation par l'organisateur : retrait public immédiat.
create or replace function public.cancel_my_event(p_event_id uuid, p_expected_version integer)
returns table (outcome text, state text, version integer)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  reader uuid := private.require_normal_session();
  current_row public.association_events%rowtype;
begin
  select * into current_row from public.association_events e where e.id = p_event_id for update;
  if current_row.id is null
    or not private.can_manage_association(current_row.association_id, reader) then
    raise exception 'event_not_found';
  end if;
  if current_row.state = 'cancelled' then
    return query select 'already_cancelled'::text, current_row.state, current_row.version;
    return;
  end if;
  if p_expected_version is null or current_row.version <> p_expected_version then
    return query select 'conflict'::text, current_row.state, current_row.version;
    return;
  end if;
  if current_row.state = 'withdrawn' then
    raise exception 'not_editable';
  end if;

  update public.association_events e set
    state = 'cancelled',
    cancelled_at = now(),
    version = e.version + 1,
    updated_at = now()
  where e.id = current_row.id
  returning * into current_row;
  return query select 'cancelled'::text, current_row.state, current_row.version;
end;
$$;

revoke all on function public.list_my_events() from public, anon;
revoke all on function public.get_my_event(uuid) from public, anon;
revoke all on function public.save_my_event(uuid, uuid, integer, uuid, text, text, timestamptz, timestamptz, text, text, text, text, double precision, double precision, text, boolean) from public, anon;
revoke all on function public.cancel_my_event(uuid, integer) from public, anon;
grant execute on function public.list_my_events() to authenticated;
grant execute on function public.get_my_event(uuid) to authenticated;
grant execute on function public.save_my_event(uuid, uuid, integer, uuid, text, text, timestamptz, timestamptz, text, text, text, text, double precision, double precision, text, boolean) to authenticated;
grant execute on function public.cancel_my_event(uuid, integer) to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Administration (équipe en AAL2)
-- ---------------------------------------------------------------------------

create or replace function public.admin_count_association_queues()
returns table (pending_requests integer, pending_events integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  return query select
    (select count(*)::int from public.association_access_requests r where r.state = 'pending'),
    (select count(*)::int from public.association_events e
      where e.state = 'pending' and e.ends_at > now());
end;
$$;

-- p_state : pending (plus anciennes d'abord) | decided (plus récentes d'abord).
create or replace function public.admin_list_association_requests(p_state text default 'pending')
returns table (
  id uuid,
  association_name text,
  municipality text,
  public_url text,
  state text,
  requester_email text,
  created_at timestamptz,
  decided_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_state is null or p_state not in ('pending', 'decided') then
    raise exception 'invalid_request';
  end if;
  return query
  select r.id, r.association_name, r.municipality, r.public_url, r.state,
         u.email::text, r.created_at, r.decided_at
  from public.association_access_requests r
  left join auth.users u on u.id = r.user_id
  where (p_state = 'pending' and r.state = 'pending')
     or (p_state = 'decided' and r.state <> 'pending')
  order by
    case when p_state = 'pending' then r.created_at end asc,
    case when p_state = 'decided' then r.decided_at end desc,
    r.id
  limit 100;
end;
$$;

create or replace function public.admin_get_association_request(p_request_id uuid)
returns table (
  id uuid,
  association_name text,
  municipality text,
  insee_code text,
  public_url text,
  state text,
  decision_reason text,
  requester_email text,
  requester_email_confirmed boolean,
  requester_other_requests integer,
  association_id uuid,
  created_at timestamptz,
  decided_at timestamptz
)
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
  select r.id, r.association_name, r.municipality, r.insee_code, r.public_url, r.state,
         r.decision_reason, u.email::text, u.email_confirmed_at is not null,
         (select count(*)::int from public.association_access_requests o
           where o.user_id = r.user_id and o.id <> r.id),
         r.association_id, r.created_at, r.decided_at
  from public.association_access_requests r
  left join auth.users u on u.id = r.user_id
  where r.id = p_request_id;
end;
$$;

-- Décision : approved (crée l'association et l'accès du demandeur) ou
-- rejected (motif obligatoire). Même décision rejouée : already_applied ;
-- demande déjà traitée autrement : already_decided.
create or replace function public.admin_decide_association_request(
  p_request_id uuid,
  p_decision text,
  p_reason text default null
)
returns table (outcome text, state text, association_id uuid)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  v_reason text := private.clean_text(p_reason);
  selected public.association_access_requests%rowtype;
  created_association uuid;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_decision is null or p_decision not in ('approved', 'rejected') then
    raise exception 'invalid_decision';
  end if;
  if p_decision = 'rejected' and (v_reason is null or char_length(v_reason) not between 3 and 500) then
    raise exception 'invalid_reason';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'invalid_reason';
  end if;

  select * into selected from public.association_access_requests r
  where r.id = p_request_id for update;
  if selected.id is null then
    raise exception 'request_not_found';
  end if;
  if selected.state <> 'pending' then
    return query select
      case when selected.state = p_decision then 'already_applied' else 'already_decided' end,
      selected.state, selected.association_id;
    return;
  end if;

  if p_decision = 'approved' then
    insert into public.associations (name, municipality, public_url)
    values (selected.association_name, selected.municipality, selected.public_url)
    returning id into created_association;
    insert into public.association_members (association_id, user_id)
    values (created_association, selected.user_id)
    on conflict do nothing;
  end if;

  update public.association_access_requests r set
    state = p_decision,
    decision_reason = v_reason,
    association_id = created_association,
    decided_by = actor,
    decided_at = now(),
    updated_at = now()
  where r.id = selected.id;

  insert into public.moderation_actions
    (actor_user_id, entity_type, entity_id, action, previous_state, next_state, details)
  values (
    actor, 'association_request', selected.id::text,
    case when p_decision = 'approved' then 'association_access_approved' else 'association_access_rejected' end,
    'pending', p_decision,
    jsonb_build_object('association_id', created_association, 'has_reason', v_reason is not null)
  );

  return query select 'decided'::text, p_decision, created_association;
end;
$$;

-- p_state : pending | published (en ligne, non terminés) | archive (le reste).
create or replace function public.admin_list_events(p_state text default 'pending')
returns table (
  id uuid,
  title text,
  association_name text,
  municipality text,
  starts_at timestamptz,
  ends_at timestamptz,
  state text,
  display_state text,
  submitted_at timestamptz,
  updated_at timestamptz,
  version integer
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_state is null or p_state not in ('pending', 'published', 'archive') then
    raise exception 'invalid_request';
  end if;
  return query
  select e.id, e.title, a.name, e.municipality, e.starts_at, e.ends_at, e.state,
         private.event_display_state(e.state, e.ends_at), e.submitted_at, e.updated_at, e.version
  from public.association_events e
  join public.associations a on a.id = e.association_id
  where case p_state
    when 'pending' then e.state = 'pending' and e.ends_at > now()
    when 'published' then e.state = 'published' and e.ends_at > now()
    else e.state in ('rejected', 'cancelled', 'withdrawn')
      or (e.state in ('pending', 'published') and e.ends_at <= now())
  end
  order by
    case when p_state = 'pending' then e.submitted_at end asc,
    case when p_state = 'published' then e.starts_at end asc,
    case when p_state = 'archive' then e.updated_at end desc,
    e.id
  limit 100;
end;
$$;

create or replace function public.admin_get_event(p_event_id uuid)
returns table (
  id uuid,
  association_id uuid,
  association_name text,
  association_municipality text,
  association_url text,
  title text,
  description text,
  starts_at timestamptz,
  ends_at timestamptz,
  time_zone text,
  municipality text,
  postal_code text,
  meeting_point text,
  latitude double precision,
  longitude double precision,
  info_url text,
  state text,
  display_state text,
  moderation_reason text,
  version integer,
  submitted_at timestamptz,
  published_at timestamptz,
  decided_at timestamptz,
  updated_at timestamptz
)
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
  select e.id, e.association_id, a.name, a.municipality, a.public_url, e.title, e.description,
         e.starts_at, e.ends_at, e.time_zone, e.municipality, e.postal_code, e.meeting_point,
         e.latitude, e.longitude, e.info_url, e.state,
         private.event_display_state(e.state, e.ends_at), e.moderation_reason, e.version,
         e.submitted_at, e.published_at, e.decided_at, e.updated_at
  from public.association_events e
  join public.associations a on a.id = e.association_id
  where e.id = p_event_id;
end;
$$;

-- Décision de l'équipe :
--   publish  : événement en attente et non terminé → publié ;
--   reject   : en attente → refusé (motif obligatoire) ;
--   withdraw : publié → retiré (motif obligatoire), retrait public immédiat.
-- Version comparée sous verrou (« conflict » : l'organisateur a modifié
-- l'événement entre-temps). Journal dans la même transaction.
create or replace function public.admin_decide_event(
  p_event_id uuid,
  p_decision text,
  p_expected_version integer,
  p_reason text default null
)
returns table (outcome text, state text, version integer)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  v_reason text := private.clean_text(p_reason);
  selected public.association_events%rowtype;
  next_state text;
begin
  if not private.is_staff() then
    raise exception 'forbidden';
  end if;
  if p_decision is null or p_decision not in ('publish', 'reject', 'withdraw') then
    raise exception 'invalid_decision';
  end if;
  if p_decision in ('reject', 'withdraw')
    and (v_reason is null or char_length(v_reason) not between 3 and 500) then
    raise exception 'invalid_reason';
  end if;
  if v_reason is not null and char_length(v_reason) > 500 then
    raise exception 'invalid_reason';
  end if;

  select * into selected from public.association_events e where e.id = p_event_id for update;
  if selected.id is null then
    raise exception 'event_not_found';
  end if;

  next_state := case p_decision
    when 'publish' then 'published'
    when 'reject' then 'rejected'
    else 'withdrawn'
  end;

  -- Rejeu de la même décision : sans nouvelle trace.
  if selected.state = next_state then
    return query select 'already_applied'::text, selected.state, selected.version;
    return;
  end if;
  if p_expected_version is null or selected.version <> p_expected_version then
    return query select 'conflict'::text, selected.state, selected.version;
    return;
  end if;
  if (p_decision in ('publish', 'reject') and selected.state <> 'pending')
    or (p_decision = 'withdraw' and selected.state <> 'published') then
    return query select 'invalid_state'::text, selected.state, selected.version;
    return;
  end if;
  if p_decision = 'publish' and selected.ends_at <= now() then
    raise exception 'event_ended';
  end if;

  update public.association_events e set
    state = next_state,
    moderation_reason = case when p_decision = 'publish' then null else v_reason end,
    published_at = case when p_decision = 'publish' then now() else e.published_at end,
    decided_at = now(),
    decided_by = actor,
    version = e.version + 1,
    updated_at = now()
  where e.id = selected.id
  returning * into selected;

  insert into public.moderation_actions
    (actor_user_id, entity_type, entity_id, action, previous_state, next_state, details)
  values (
    actor, 'association_event', selected.id::text,
    case p_decision
      when 'publish' then 'event_published'
      when 'reject' then 'event_rejected'
      else 'event_withdrawn'
    end,
    case p_decision when 'withdraw' then 'published' else 'pending' end,
    next_state,
    jsonb_build_object('association_id', selected.association_id, 'has_reason', v_reason is not null)
  );

  return query select 'decided'::text, selected.state, selected.version;
end;
$$;

revoke all on function public.admin_count_association_queues() from public, anon;
revoke all on function public.admin_list_association_requests(text) from public, anon;
revoke all on function public.admin_get_association_request(uuid) from public, anon;
revoke all on function public.admin_decide_association_request(uuid, text, text) from public, anon;
revoke all on function public.admin_list_events(text) from public, anon;
revoke all on function public.admin_get_event(uuid) from public, anon;
revoke all on function public.admin_decide_event(uuid, text, integer, text) from public, anon;
grant execute on function public.admin_count_association_queues() to authenticated;
grant execute on function public.admin_list_association_requests(text) to authenticated;
grant execute on function public.admin_get_association_request(uuid) to authenticated;
grant execute on function public.admin_decide_association_request(uuid, text, text) to authenticated;
grant execute on function public.admin_list_events(text) to authenticated;
grant execute on function public.admin_get_event(uuid) to authenticated;
grant execute on function public.admin_decide_event(uuid, text, integer, text) to authenticated;
