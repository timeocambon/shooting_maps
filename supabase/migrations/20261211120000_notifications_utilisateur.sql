-- Centre de notifications des contributeurs (application mobile).
--
-- 1. public.user_notifications : notifications visibles dans l'application,
--    une ligne par compte et par évènement métier (clé `event_key` unique
--    par compte). Supprimées avec le compte (cascade) ; une proposition
--    supprimée laisse la notification (proposal_id remis à null).
-- 2. Création uniquement par le déclencheur private.notify_proposal_state_change,
--    après un vrai changement d'état de public.proposals (donc après
--    admin_review_proposal ou admin_request_proposal_changes réussies, dans
--    la même transaction). Évènements : changes_requested (demande de
--    précisions), approved (publiée), rejected (refusée), duplicate
--    (doublon). La réponse du contributeur (changes_requested → submitted)
--    et les autres transitions ne créent rien. Aucune notification
--    rétroactive.
-- 3. Destinataire : compte dont l'adresse confirmée correspond à
--    proposals.contributor_email (les propositions ne portent pas d'user_id).
-- 4. Contenu : titre et message courts, nom de la proposition au plus. Jamais
--    de message de modération, de demande ou de réponse complète, de
--    coordonnée, d'adresse ni de jeton.
-- 5. Lecture et marquage par RPC (auth.uid() uniquement, jamais d'user_id
--    fourni par le client). Aucun droit d'écriture direct sur la table.
--
-- Migration additive : aucune migration existante n'est modifiée.

-- ---------------------------------------------------------------------------
-- 1. Table
-- ---------------------------------------------------------------------------

create table public.user_notifications (
  id uuid primary key default extensions.gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  kind text not null check (
    kind in (
      'proposal_changes_requested',
      'proposal_approved',
      'proposal_rejected',
      'proposal_duplicate'
    )
  ),
  proposal_id uuid references public.proposals (id) on delete set null,
  title text not null check (char_length(title) between 1 and 120),
  body text not null check (char_length(body) between 1 and 300),
  event_key text not null check (char_length(event_key) between 1 and 200),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  constraint user_notifications_event_unique unique (user_id, event_key)
);

comment on table public.user_notifications is
  'Notifications visibles dans l''application (suivi des propositions). Créées uniquement par le déclencheur de public.proposals ; lues et marquées par RPC.';

create index user_notifications_feed_idx
  on public.user_notifications (user_id, created_at desc, id desc);
create index user_notifications_unread_idx
  on public.user_notifications (user_id)
  where read_at is null;
create index user_notifications_proposal_idx
  on public.user_notifications (proposal_id)
  where proposal_id is not null;

alter table public.user_notifications enable row level security;
revoke all on table public.user_notifications from public, anon, authenticated;

-- Lecture directe limitée à ses propres lignes (l'application passe par les
-- RPC ci-dessous). Aucune insertion, modification ni suppression directe,
-- y compris pour l'équipe de modération.
grant select on table public.user_notifications to authenticated;
create policy "users read own notifications"
  on public.user_notifications
  for select to authenticated
  using (user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- 2. Création après un vrai changement d'état d'une proposition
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
  -- Aucun évènement si l'état ne change pas (décision rejouée ou identique).
  if new.state is not distinct from old.state then
    return null;
  end if;
  if new.state not in ('changes_requested', 'approved', 'rejected', 'duplicate') then
    return null;
  end if;

  -- Compte dont l'adresse est confirmée (jamais une adresse non vérifiée).
  select u.id into recipient
  from auth.users u
  where lower(u.email) = lower(btrim(new.contributor_email))
    and u.email_confirmed_at is not null
  limit 1;
  if recipient is null then
    return null;
  end if;

  proposal_name := left(btrim(regexp_replace(coalesce(new.payload ->> 'name', ''), '\s+', ' ', 'g')), 80);
  label := case
    when proposal_name <> '' then 'ta proposition « ' || proposal_name || ' »'
    else 'ta proposition ' || new.tracking_id
  end;

  if new.state = 'changes_requested' then
    -- Une notification par demande (plusieurs allers-retours possibles).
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
    values (
      recipient,
      notification_kind,
      new.id,
      notification_title,
      left(notification_body, 300),
      notification_key
    )
    on conflict (user_id, event_key) do nothing;
  exception when others then
    -- Une notification ne doit jamais empêcher une décision de modération.
    raise warning 'user_notification_skipped';
  end;

  return null;
end;
$$;

revoke all on function private.notify_proposal_state_change() from public, anon, authenticated;

create trigger proposals_notify_contributor
  after update of state on public.proposals
  for each row
  when (old.state is distinct from new.state)
  execute function private.notify_proposal_state_change();

-- ---------------------------------------------------------------------------
-- 3. Lecture et marquage (compte connecté uniquement)
-- ---------------------------------------------------------------------------

-- Session normale exigée : une session de récupération de mot de passe
-- (méthode `recovery`) n'accède pas aux notifications.
create or replace function private.notification_reader()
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

-- Appelée uniquement par les fonctions security definer ci-dessous.
revoke all on function private.notification_reader() from public, anon, authenticated;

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
  select n.id, n.kind, n.title, n.body, n.proposal_id, p.tracking_id, n.created_at, n.read_at
  from public.user_notifications n
  left join public.proposals p on p.id = n.proposal_id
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
    where n.user_id = reader and n.read_at is null
  );
end;
$$;

-- Renvoie true si la notification appartient au compte (déjà lue ou non).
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
  where n.id = p_notification_id and n.user_id = reader;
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
  where n.user_id = reader and n.read_at is null;
  get diagnostics changed = row_count;
  return changed;
end;
$$;

revoke all on function public.list_my_notifications(timestamptz, uuid, integer) from public, anon;
revoke all on function public.count_my_unread_notifications() from public, anon;
revoke all on function public.mark_my_notification_read(uuid) from public, anon;
revoke all on function public.mark_all_my_notifications_read() from public, anon;
grant execute on function public.list_my_notifications(timestamptz, uuid, integer) to authenticated;
grant execute on function public.count_my_unread_notifications() to authenticated;
grant execute on function public.mark_my_notification_read(uuid) to authenticated;
grant execute on function public.mark_all_my_notifications_read() to authenticated;
