import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { socialLinkSchema, type SocialLink } from "@/features/photographers/domain/photographer";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Fiches photographes pour l'administration mobile. Volontairement réduites :
 * ni e-mail de contact, ni identifiant du propriétaire, ni note interne.
 * Lecture avec la session du modérateur (RLS de l'équipe).
 */
export const MOBILE_PHOTOGRAPHERS_PAGE_SIZE = 20;

/** Filtres de l'administration mobile (mêmes statuts que le site). */
export const MOBILE_PHOTOGRAPHER_FILTERS = ["pending", "published", "hidden"] as const;
export type MobilePhotographerFilter = (typeof MOBILE_PHOTOGRAPHER_FILTERS)[number];

export type MobilePhotographerItem = {
  id: string;
  name: string;
  tagline: string;
  locationLabel: string | null;
  createdAt: string;
  photoCount: number;
};

export type MobilePhotographerPhoto = {
  id: string;
  /** null : image indisponible (repli affiché par l'application). */
  url: string | null;
  /** pending, approved, hidden ou rejected. */
  state: string;
  /** Version de modération lue, renvoyée telle quelle lors d'une décision. */
  version: number;
};

export type MobilePhotographerDetail = Omit<MobilePhotographerItem, "photoCount"> & {
  slug: string;
  bio: string;
  socials: SocialLink[];
  /** pending, published, rejected ou hidden (état à jour). */
  state: string;
  /**
   * Version lue (updated_at), renvoyée telle quelle lors d'un masquage ou
   * d'une remise en ligne pour détecter un changement intervenu depuis.
   */
  version: string;
  /**
   * Version affichée pour la suppression définitive (fiche + portfolio),
   * renvoyée telle quelle avec la demande de suppression.
   */
  deletionVersion: string;
  /** Photos dans leur ordre actuel. */
  photos: MobilePhotographerPhoto[];
};

export type PhotographerCursor = { createdAt: string; id: string } | null;

function parseSocials(value: unknown): SocialLink[] {
  if (!Array.isArray(value)) return [];
  return value.flatMap((item) => {
    const parsed = socialLinkSchema.safeParse(item);
    return parsed.success ? [parsed.data] : [];
  });
}

type QueueRow = {
  id: string;
  name: string;
  tagline: string;
  location_label: string | null;
  created_at: string;
  photographer_photos: { count: number }[] | null;
};

/**
 * Fiches d'un statut (en attente par défaut), par ordre d'arrivée comme le
 * site, paginées. `count` : total du filtre ; `pendingCount` : fiches en
 * attente (compteur de l'entrée d'administration).
 */
export async function getMobilePhotographerQueue(
  supabase: SupabaseClient<Database>,
  cursor: PhotographerCursor,
  filter: MobilePhotographerFilter = "pending",
): Promise<{
  items: MobilePhotographerItem[];
  filter: MobilePhotographerFilter;
  count: number;
  pendingCount: number;
  nextCursor: PhotographerCursor;
}> {
  let query = supabase
    .from("photographers")
    .select("id, name, tagline, location_label, created_at, photographer_photos(count)")
    .eq("publication_state", filter)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true })
    .limit(MOBILE_PHOTOGRAPHERS_PAGE_SIZE + 1);
  if (cursor) {
    query = query.or(
      `created_at.gt."${cursor.createdAt}",and(created_at.eq."${cursor.createdAt}",id.gt.${cursor.id})`,
    );
  }
  const { data, error } = await query;
  if (error) throw error;

  const countOf = async (state: MobilePhotographerFilter) => {
    const { count, error: countError } = await supabase
      .from("photographers")
      .select("id", { count: "exact", head: true })
      .eq("publication_state", state);
    if (countError) throw countError;
    return count ?? 0;
  };
  const pendingCount = await countOf("pending");
  const count = filter === "pending" ? pendingCount : await countOf(filter);

  const rows = (data ?? []) as unknown as QueueRow[];
  const page = rows.slice(0, MOBILE_PHOTOGRAPHERS_PAGE_SIZE);
  const last = page[page.length - 1];
  return {
    items: page.map((row) => ({
      id: row.id,
      name: row.name,
      tagline: row.tagline,
      locationLabel: row.location_label,
      createdAt: row.created_at,
      photoCount: row.photographer_photos?.[0]?.count ?? 0,
    })),
    filter,
    count,
    pendingCount,
    nextCursor:
      rows.length > MOBILE_PHOTOGRAPHERS_PAGE_SIZE && last
        ? { createdAt: last.created_at, id: last.id }
        : null,
  };
}

type DetailRow = {
  id: string;
  slug: string;
  name: string;
  tagline: string;
  bio: string;
  location_label: string | null;
  socials: unknown;
  publication_state: string;
  created_at: string;
  updated_at: string;
  photographer_photos:
    | {
        id: string;
        display_order: number;
        public_url: string | null;
        moderation_state: string;
        moderation_version: number | string;
      }[]
    | null;
};

/** Détail d'une fiche, tout état (une fiche déjà traitée affiche son résultat). */
export async function getMobilePhotographer(
  supabase: SupabaseClient<Database>,
  id: string,
): Promise<MobilePhotographerDetail | null> {
  // Version lue AVANT la fiche : un changement intervenu entre les deux
  // lectures rend la version plus ancienne que l'affichage, et la
  // suppression est alors refusée (jamais l'inverse).
  const { data: deletionVersion, error: versionError } = await supabase.rpc(
    "admin_photographer_version",
    { p_photographer_id: id },
  );
  if (versionError) throw versionError;

  const { data, error } = await supabase
    .from("photographers")
    .select(
      "id, slug, name, tagline, bio, location_label, socials, publication_state, created_at, updated_at, photographer_photos(id, display_order, public_url, moderation_state, moderation_version)",
    )
    .eq("id", id)
    .maybeSingle();
  if (error) throw error;
  if (!data || typeof deletionVersion !== "string" || !deletionVersion) return null;
  const row = data as unknown as DetailRow;
  return {
    id: row.id,
    slug: row.slug,
    name: row.name,
    tagline: row.tagline,
    bio: row.bio,
    locationLabel: row.location_label,
    socials: parseSocials(row.socials),
    state: row.publication_state,
    version: row.updated_at,
    deletionVersion,
    createdAt: row.created_at,
    photos: (row.photographer_photos ?? [])
      .slice()
      .sort((left, right) => left.display_order - right.display_order)
      .map((photo) => ({
        id: photo.id,
        url: photo.public_url,
        state: photo.moderation_state,
        version: Number(photo.moderation_version) || 0,
      })),
  };
}
