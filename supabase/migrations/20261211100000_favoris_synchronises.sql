-- Favoris synchronisés entre l'application mobile et le compte Supabase.
--
-- Migration additive. Seuls l'identifiant du compte, celui du spot et la date
-- d'ajout sont stockés : aucune coordonnée, aucun historique de navigation ni
-- de recherche. L'application écrit directement dans la table avec la session
-- de l'utilisateur (RLS) : aucune API serveur, aucune clé de service.
--
-- - Chacun ne lit, n'ajoute et ne retire que ses propres lignes ; aucun droit
--   UPDATE ; aucun accès anonyme ; aucun accès élargi pour l'équipe.
-- - Clé primaire (user_id, spot_id) : un même favori ne peut exister deux fois.
-- - Suppression du compte → favoris supprimés (cascade) ; suppression
--   définitive d'un spot → relations supprimées (cascade). Un spot masqué ou
--   archivé reste une ligne valide.
-- - 500 favoris au plus par compte (même limite que l'application).
-- - `spot_id` est un UUID : les spots de démonstration (`demo-…`) ne peuvent
--   jamais y être enregistrés.

create table public.user_favorite_spots (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  spot_id uuid not null references public.spots (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, spot_id)
);

-- Suppression en cascade d'un spot sans parcours complet de la table.
create index user_favorite_spots_spot_idx on public.user_favorite_spots (spot_id);

alter table public.user_favorite_spots enable row level security;

revoke all on table public.user_favorite_spots from public, anon, authenticated;
grant select, insert, delete on table public.user_favorite_spots to authenticated;

create policy "users read own favorites"
  on public.user_favorite_spots for select to authenticated
  using (user_id = auth.uid());

create policy "users add own favorites"
  on public.user_favorite_spots for insert to authenticated
  with check (user_id = auth.uid());

create policy "users remove own favorites"
  on public.user_favorite_spots for delete to authenticated
  using (user_id = auth.uid());

-- Limite de 500 favoris par compte. Verrou consultatif par compte : deux
-- insertions simultanées ne peuvent pas dépasser la limite ensemble.
create or replace function private.enforce_favorite_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_count integer;
begin
  -- Favori déjà présent : l'insertion sera ignorée ou refusée comme doublon,
  -- elle ne doit pas compter contre la limite.
  if exists (
    select 1 from public.user_favorite_spots f
    where f.user_id = new.user_id and f.spot_id = new.spot_id
  ) then
    return new;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('user_favorite_spots:' || new.user_id::text, 0));
  select count(*) into current_count
  from public.user_favorite_spots f
  where f.user_id = new.user_id;
  if current_count >= 500 then
    raise exception 'favorites_limit' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

revoke all on function private.enforce_favorite_limit() from public;

create trigger user_favorite_spots_limit
  before insert on public.user_favorite_spots
  for each row execute function private.enforce_favorite_limit();

comment on table public.user_favorite_spots is
  'Favoris d''un compte (application mobile) : identifiants seulement, 500 au plus, RLS par propriétaire.';
