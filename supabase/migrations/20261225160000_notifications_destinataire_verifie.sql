-- Anciennes notifications de propositions : visibles seulement si leur
-- destinataire est le propriétaire établi de façon fiable.
--
-- Problème corrigé : 20261225150000 laissait encore
-- private.notification_tracking rapprocher une proposition sans propriétaire
-- par l'adresse e-mail actuelle du lecteur, et list_my_notifications /
-- get_my_notification / count_my_unread_notifications ainsi que la lecture
-- directe de public.user_notifications renvoyaient le contenu des
-- notifications créées avec l'ancienne règle (rapprochement par adresse).
-- Une adresse peut changer de titulaire : ces notifications ne peuvent pas
-- être attribuées avec certitude.
--
-- 1. user_notifications.recipient_verified_at : daté uniquement quand le
--    destinataire est le propriétaire durable de la proposition
--    (proposals.owner_user_id). Posé par le déclencheur de création ; les
--    lignes existantes ne sont datées que si la proposition appartient
--    déjà à leur destinataire (cas possible seulement après 20261225150000).
--    Aucune autre ligne n'est datée : l'adresse e-mail ne suffit jamais.
-- 2. Règle unique private.notification_visible (destinataire vérifié ET,
--    si la proposition existe encore, propriétaire = destinataire),
--    appliquée à la liste, au compteur, à l'ouverture par identifiant, au
--    marquage comme lu, à la lecture directe (RLS) et aux envois push.
-- 3. Les anciennes notifications non attribuables restent en base (audit)
--    mais ne sont plus lisibles, comptées ni envoyées ; leurs livraisons
--    push encore en attente sont closes (`unverified_recipient`).
-- 4. Le numéro de suivi d'une notification n'est renvoyé que pour une
--    proposition du lecteur (plus aucun rapprochement par adresse). Le
--    suivi par reçu des anciennes propositions (numéro + adresse) est
--    inchangé.
--
-- Migration additive : aucune migration existante n'est modifiée.

-- ---------------------------------------------------------------------------
-- 1. Destinataire vérifié
-- ---------------------------------------------------------------------------

alter table public.user_notifications
  add column if not exists recipient_verified_at timestamptz;

comment on column public.user_notifications.recipient_verified_at is
  'Daté quand le destinataire est le propriétaire durable de la proposition. Null : ancienne notification non attribuable (conservée pour audit, jamais lisible).';

update public.user_notifications n
set recipient_verified_at = n.created_at
from public.proposals p
where p.id = n.proposal_id
  and p.owner_user_id = n.user_id
  and n.recipient_verified_at is null;

create index if not exists user_notifications_visible_feed_idx
  on public.user_notifications (user_id, created_at desc, id desc)
  where recipient_verified_at is not null;
create index if not exists user_notifications_visible_unread_idx
  on public.user_notifications (user_id)
  where recipient_verified_at is not null and read_at is null;

create or replace function private.notification_visible(
  p_user_id uuid,
  p_proposal_id uuid,
  p_verified_at timestamptz
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_verified_at is not null
    and (
      p_proposal_id is null
      or not exists (select 1 from public.proposals p where p.id = p_proposal_id)
      or exists (
        select 1 from public.proposals p
        where p.id = p_proposal_id and p.owner_user_id = p_user_id
      )
    );
$$;

revoke all on function private.notification_visible(uuid, uuid, timestamptz) from public, anon;
-- Utilisée par la politique RLS ci-dessous : exécutable par les comptes.
grant execute on function private.notification_visible(uuid, uuid, timestamptz) to authenticated;
grant usage on schema private to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Création : destinataire = propriétaire, vérifié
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
    insert into public.user_notifications (
      user_id, kind, proposal_id, title, body, event_key, recipient_verified_at
    ) values (
      recipient, notification_kind, new.id, notification_title,
      left(notification_body, 300), notification_key, now()
    )
    on conflict (user_id, event_key) do nothing;
  exception when others then
    raise warning 'user_notification_skipped';
  end;

  return null;
end;
$$;

revoke all on function private.notify_proposal_state_change() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Lecture directe (RLS)
-- ---------------------------------------------------------------------------

drop policy if exists "users read own notifications" on public.user_notifications;
create policy "users read own verified notifications"
  on public.user_notifications
  for select to authenticated
  using (
    user_id = auth.uid()
    and private.notification_visible(user_id, proposal_id, recipient_verified_at)
  );

-- ---------------------------------------------------------------------------
-- 4. RPC du centre de notifications (signatures inchangées)
-- ---------------------------------------------------------------------------

-- Numéro de suivi : proposition du lecteur uniquement.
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
    and p.owner_user_id = p_reader;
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
    and private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at)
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
  where n.id = p_notification_id
    and n.user_id = reader
    and private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at);
end;
$$;

create or replace function public.count_my_unread_notifications()
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  reader uuid := private.notification_reader();
begin
  return (
    select count(*)::integer
    from public.user_notifications n
    where n.user_id = reader
      and n.read_at is null
      and private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at)
  );
end;
$$;

-- Notification non lisible : même résultat qu'un identifiant inconnu.
create or replace function public.mark_my_notification_read(p_notification_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.notification_reader();
begin
  update public.user_notifications n
  set read_at = coalesce(n.read_at, now())
  where n.id = p_notification_id
    and n.user_id = reader
    and private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at);
  return found;
end;
$$;

create or replace function public.mark_all_my_notifications_read()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  reader uuid := private.notification_reader();
  changed integer;
begin
  update public.user_notifications n
  set read_at = now()
  where n.user_id = reader
    and n.read_at is null
    and private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at);
  get diagnostics changed = row_count;
  return changed;
end;
$$;

revoke all on function public.list_my_notifications(timestamptz, uuid, integer) from public, anon;
revoke all on function public.get_my_notification(uuid) from public, anon;
revoke all on function public.count_my_unread_notifications() from public, anon;
revoke all on function public.mark_my_notification_read(uuid) from public, anon;
revoke all on function public.mark_all_my_notifications_read() from public, anon;
grant execute on function public.list_my_notifications(timestamptz, uuid, integer) to authenticated;
grant execute on function public.get_my_notification(uuid) to authenticated;
grant execute on function public.count_my_unread_notifications() to authenticated;
grant execute on function public.mark_my_notification_read(uuid) to authenticated;
grant execute on function public.mark_all_my_notifications_read() to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Push : jamais pour une notification non attribuable
-- ---------------------------------------------------------------------------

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
    and n.created_at > now() - interval '1 hour'
    and private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at);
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

revoke all on function public.claim_push_deliveries(uuid) from public, anon, authenticated;
grant execute on function public.claim_push_deliveries(uuid) to service_role;

-- Livraisons en attente de notifications non attribuables : closes.
update private.push_deliveries d
set status = 'failed', error_code = 'unverified_recipient', updated_at = now()
from public.user_notifications n
where n.id = d.notification_id
  and d.status = 'pending'
  and not private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at);

-- ---------------------------------------------------------------------------
-- 6. Audit (administrateurs) : nouvelles colonnes
-- ---------------------------------------------------------------------------

drop function if exists public.admin_audit_legacy_notifications();

create function public.admin_audit_legacy_notifications()
returns table (
  visible_verified bigint,
  hidden_unverified bigint,
  hidden_unverified_unread bigint,
  hidden_proposal_deleted bigint,
  push_closed bigint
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
    count(*) filter (where private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at)),
    count(*) filter (where not private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at)),
    count(*) filter (where not private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at) and n.read_at is null),
    count(*) filter (where not private.notification_visible(n.user_id, n.proposal_id, n.recipient_verified_at) and n.proposal_id is null),
    (select count(*) from private.push_deliveries d where d.error_code = 'unverified_recipient')
  from public.user_notifications n;
end;
$$;

revoke all on function public.admin_audit_legacy_notifications() from public, anon;
grant execute on function public.admin_audit_legacy_notifications() to authenticated;
