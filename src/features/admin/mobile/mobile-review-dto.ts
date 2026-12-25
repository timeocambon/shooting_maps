import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Avis photographes pour l'administration mobile. Volontairement réduits :
 * ni adresse e-mail de l'auteur, ni identifiant de son compte, ni clé de
 * soumission, ni note interne. Lecture avec la session du modérateur (RLS
 * « staff manage photographer reviews »).
 */
export const MOBILE_REVIEWS_PAGE_SIZE = 20;

/** Filtres : en attente (par défaut), publiés et masqués. */
export const MOBILE_REVIEW_FILTERS = ["pending", "approved", "hidden"] as const;
export type MobileReviewFilter = (typeof MOBILE_REVIEW_FILTERS)[number];
const EXCERPT_LENGTH = 140;

export type MobileReviewItem = {
  id: string;
  rating: number;
  excerpt: string;
  reviewerName: string | null;
  createdAt: string;
  photographer: { name: string; slug: string };
};

export type MobileReviewDetail = Omit<MobileReviewItem, "excerpt"> & {
  comment: string;
  /** pending, approved, rejected ou hidden (statut à jour). */
  state: string;
  /** Version de modération lue, renvoyée telle quelle avec un masquage. */
  version: number;
};

type Row = {
  id: string;
  rating: number;
  comment: string;
  reviewer_name: string | null;
  created_at: string;
  moderation_state: string;
  moderation_version?: number | string;
  photographers: { name: string; slug: string } | { name: string; slug: string }[] | null;
};

const SELECT =
  "id, rating, comment, reviewer_name, created_at, moderation_state, moderation_version, photographers(name, slug)";

function photographerOf(row: Row) {
  const value = Array.isArray(row.photographers) ? row.photographers[0] : row.photographers;
  return { name: value?.name ?? "Photographe inconnu", slug: value?.slug ?? "" };
}

function excerpt(comment: string) {
  const clean = comment.replace(/\s+/g, " ").trim();
  return clean.length > EXCERPT_LENGTH ? `${clean.slice(0, EXCERPT_LENGTH - 1)}…` : clean;
}

export type ReviewCursor = { createdAt: string; id: string } | null;

/**
 * Avis d'un statut (en attente par défaut, les plus anciens d'abord comme le
 * site), paginés. `count` : total du filtre ; `pendingCount` : avis en attente.
 */
export async function getMobileReviewQueue(
  supabase: SupabaseClient<Database>,
  cursor: ReviewCursor,
  filter: MobileReviewFilter = "pending",
): Promise<{
  items: MobileReviewItem[];
  filter: MobileReviewFilter;
  count: number;
  pendingCount: number;
  nextCursor: ReviewCursor;
}> {
  let query = supabase
    .from("photographer_reviews")
    .select(SELECT)
    .eq("moderation_state", filter)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true })
    .limit(MOBILE_REVIEWS_PAGE_SIZE + 1);
  if (cursor) {
    query = query.or(
      `created_at.gt."${cursor.createdAt}",and(created_at.eq."${cursor.createdAt}",id.gt.${cursor.id})`,
    );
  }
  const { data, error } = await query;
  if (error) throw error;

  const countOf = async (state: MobileReviewFilter) => {
    const { count, error: countError } = await supabase
      .from("photographer_reviews")
      .select("id", { count: "exact", head: true })
      .eq("moderation_state", state);
    if (countError) throw countError;
    return count ?? 0;
  };
  const pendingCount = await countOf("pending");
  const count = filter === "pending" ? pendingCount : await countOf(filter);

  const rows = (data ?? []) as unknown as Row[];
  const page = rows.slice(0, MOBILE_REVIEWS_PAGE_SIZE);
  const last = page[page.length - 1];
  return {
    items: page.map((row) => ({
      id: row.id,
      rating: row.rating,
      excerpt: excerpt(row.comment),
      reviewerName: row.reviewer_name,
      createdAt: row.created_at,
      photographer: photographerOf(row),
    })),
    filter,
    count,
    pendingCount,
    nextCursor:
      rows.length > MOBILE_REVIEWS_PAGE_SIZE && last
        ? { createdAt: last.created_at, id: last.id }
        : null,
  };
}

/** Détail d'un avis (tout statut : un avis déjà traité affiche son résultat). */
export async function getMobileReview(
  supabase: SupabaseClient<Database>,
  id: string,
): Promise<MobileReviewDetail | null> {
  const { data, error } = await supabase
    .from("photographer_reviews")
    .select(SELECT)
    .eq("id", id)
    .maybeSingle();
  if (error) throw error;
  if (!data) return null;
  const row = data as unknown as Row;
  return {
    id: row.id,
    rating: row.rating,
    comment: row.comment,
    reviewerName: row.reviewer_name,
    createdAt: row.created_at,
    state: row.moderation_state,
    version: Number(row.moderation_version) || 0,
    photographer: photographerOf(row),
  };
}
