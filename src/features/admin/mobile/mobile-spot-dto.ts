import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Spots pour l'administration mobile (consultation et visibilité). Champs
 * utiles à l'écran uniquement ; lecture avec la session du modérateur (RLS
 * « staff manage spots »). Aucune coordonnée n'est renvoyée : la précision
 * affichée (exacte ou approximative) suffit à la décision.
 */
export const MOBILE_SPOTS_PAGE_SIZE = 20;
export const MOBILE_SPOT_FILTERS = ["published", "hidden", "review_due", "sensitive"] as const;
export type MobileSpotFilter = (typeof MOBILE_SPOT_FILTERS)[number];

export type MobileSpotItem = {
  id: string;
  slug: string;
  name: string;
  municipality: string;
  postalCode: string;
  state: string;
  precision: string;
  lastVerifiedAt: string;
};

export type MobileSpotDetail = MobileSpotItem & {
  description: string;
  locationStatus: string;
  /** Version lue (updated_at), renvoyée telle quelle avec un changement. */
  version: string;
  photoCount: number;
};

type Row = {
  id: string;
  slug: string;
  name: string;
  municipality: string;
  postal_code: string;
  publication_state: string;
  display_precision: string;
  last_verified_at: string;
  short_description?: string;
  location_status?: string;
  updated_at?: string;
  spot_photos?: { count: number }[] | null;
};

const LIST_SELECT =
  "id, slug, name, municipality, postal_code, publication_state, display_precision, last_verified_at";

const toItem = (row: Row): MobileSpotItem => ({
  id: row.id,
  slug: row.slug,
  name: row.name,
  municipality: row.municipality,
  postalCode: row.postal_code,
  state: row.publication_state,
  precision: row.display_precision,
  lastVerifiedAt: row.last_verified_at,
});

export type SpotCursor = { name: string; id: string } | null;

/** Spots d'un statut, par ordre alphabétique, paginés. */
export async function getMobileSpots(
  supabase: SupabaseClient<Database>,
  filter: MobileSpotFilter,
  cursor: SpotCursor,
): Promise<{ items: MobileSpotItem[]; count: number; nextCursor: SpotCursor }> {
  let query = supabase
    .from("spots")
    .select(LIST_SELECT)
    .eq("publication_state", filter)
    .order("name", { ascending: true })
    .order("id", { ascending: true })
    .limit(MOBILE_SPOTS_PAGE_SIZE + 1);
  if (cursor) {
    const name = cursor.name.replace(/"/g, '\\"');
    query = query.or(`name.gt."${name}",and(name.eq."${name}",id.gt.${cursor.id})`);
  }
  const { data, error } = await query;
  if (error) throw error;
  const { count, error: countError } = await supabase
    .from("spots")
    .select("id", { count: "exact", head: true })
    .eq("publication_state", filter);
  if (countError) throw countError;

  const rows = (data ?? []) as unknown as Row[];
  const page = rows.slice(0, MOBILE_SPOTS_PAGE_SIZE);
  const last = page[page.length - 1];
  return {
    items: page.map(toItem),
    count: count ?? page.length,
    nextCursor:
      rows.length > MOBILE_SPOTS_PAGE_SIZE && last ? { name: last.name, id: last.id } : null,
  };
}

export async function getMobileSpot(
  supabase: SupabaseClient<Database>,
  id: string,
): Promise<MobileSpotDetail | null> {
  const { data, error } = await supabase
    .from("spots")
    .select(`${LIST_SELECT}, short_description, location_status, updated_at, spot_photos(count)`)
    .eq("id", id)
    .maybeSingle();
  if (error) throw error;
  if (!data) return null;
  const row = data as unknown as Row;
  return {
    ...toItem(row),
    description: row.short_description ?? "",
    locationStatus: row.location_status ?? "",
    version: row.updated_at ?? "",
    photoCount: row.spot_photos?.[0]?.count ?? 0,
  };
}
