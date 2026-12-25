import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Demandes de retrait pour l'administration mobile. Réduites aux champs de
 * la décision : ni adresse e-mail du demandeur (consultable sur le site), ni
 * ancienne note interne. Lecture avec la session du modérateur (RLS « staff
 * manage withdrawal requests »).
 */
const EXCERPT_LENGTH = 160;

type Spot = { id: string; name: string; slug: string; municipality: string; publication_state: string };

export type MobileWithdrawalItem = {
  id: string;
  kind: "photo" | "data";
  state: string;
  excerpt: string;
  createdAt: string;
  spot: { id: string; name: string; slug: string; municipality: string; state: string } | null;
};

export type MobileWithdrawalDetail = Omit<MobileWithdrawalItem, "excerpt"> & {
  description: string;
  trackingId: string | null;
  decision: string | null;
  handledAt: string | null;
  photos: { id: string; url: string | null; state: string }[];
};

const readSpot = (value: Spot | Spot[] | null) => {
  const spot = Array.isArray(value) ? (value[0] ?? null) : value;
  return spot
    ? { id: spot.id, name: spot.name, slug: spot.slug, municipality: spot.municipality, state: spot.publication_state }
    : null;
};

const excerpt = (text: string) => {
  const clean = text.replace(/\s+/g, " ").trim();
  return clean.length > EXCERPT_LENGTH ? `${clean.slice(0, EXCERPT_LENGTH - 1)}…` : clean;
};

/** Demandes ouvertes ou en cours, les plus anciennes d'abord (comme le site). */
export async function getMobileWithdrawalQueue(
  supabase: SupabaseClient<Database>,
): Promise<{ items: MobileWithdrawalItem[]; count: number }> {
  const { data, error } = await supabase
    .from("withdrawal_requests")
    .select("id, kind, state, description, created_at, spots(id, name, slug, municipality, publication_state)")
    .in("state", ["open", "in_review"])
    .order("created_at", { ascending: true })
    .limit(100);
  if (error) throw error;
  const items = (data ?? []).map((row) => ({
    id: row.id,
    kind: row.kind as MobileWithdrawalItem["kind"],
    state: row.state,
    excerpt: excerpt(row.description),
    createdAt: row.created_at,
    spot: readSpot(row.spots as Spot | Spot[] | null),
  }));
  return { items, count: items.length };
}

export async function getMobileWithdrawal(
  supabase: SupabaseClient<Database>,
  id: string,
): Promise<MobileWithdrawalDetail | null> {
  const { data, error } = await supabase
    .from("withdrawal_requests")
    .select(
      "id, kind, state, description, decision, proposal_tracking_id, created_at, handled_at, spots(id, name, slug, municipality, publication_state)",
    )
    .eq("id", id)
    .maybeSingle();
  if (error) throw error;
  if (!data) return null;
  const spot = readSpot(data.spots as Spot | Spot[] | null);
  let photos: MobileWithdrawalDetail["photos"] = [];
  if (spot) {
    const { data: rows, error: photosError } = await supabase
      .from("spot_photos")
      .select("id, display_order, public_url, moderation_state")
      .eq("spot_id", spot.id)
      .in("moderation_state", ["approved", "hidden"])
      .order("display_order", { ascending: true });
    if (photosError) throw photosError;
    photos = (rows ?? []).map((photo) => ({
      id: photo.id,
      url: photo.public_url,
      state: photo.moderation_state,
    }));
  }
  return {
    id: data.id,
    kind: data.kind as MobileWithdrawalItem["kind"],
    state: data.state,
    description: data.description,
    trackingId: data.proposal_tracking_id,
    decision: data.decision,
    createdAt: data.created_at,
    handledAt: data.handled_at,
    spot,
    photos,
  };
}
