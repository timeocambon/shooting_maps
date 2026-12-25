import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Décision sur un avis photographe EN ATTENTE, partagée par l'action du
 * site (/admin/avis) et l'administration mobile. Passe par
 * `admin_decide_pending_photographer_review` (verrou, contrôle du statut,
 * décision et journal dans la même transaction) avec la session du
 * modérateur : son identité reste dans le journal.
 */
export const REVIEW_DECISIONS = ["approved", "rejected"] as const;
export type ReviewDecision = (typeof REVIEW_DECISIONS)[number];

export type ReviewDecisionFailure =
  | "forbidden"
  | "not_found"
  | "invalid_request"
  | "decision_failed";

export type ReviewDecisionResult =
  | {
      ok: true;
      /** decided : décision enregistrée ; already_applied : déjà appliquée (rejeu). */
      outcome: "decided" | "already_applied" | "already_reviewed";
      /** Statut à jour de l'avis (celui du premier traitement si déjà traité). */
      state: string;
    }
  | { ok: false; reason: ReviewDecisionFailure };

type Deps = { revalidate: (path: string, type?: "layout" | "page") => void };

function mapError(message: string): ReviewDecisionFailure {
  if (message.includes("forbidden")) return "forbidden";
  if (message.includes("review_not_found")) return "not_found";
  if (message.includes("invalid_decision")) return "invalid_request";
  return "decision_failed";
}

export async function decidePendingReview(
  supabase: SupabaseClient<Database>,
  reviewId: string,
  decision: ReviewDecision,
  deps: Partial<Deps> = {},
): Promise<ReviewDecisionResult> {
  const revalidate =
    deps.revalidate ?? ((path: string, type?: "layout" | "page") => revalidatePath(path, type));

  let row: { outcome?: unknown; moderation_state?: unknown } | null = null;
  try {
    const { data, error } = await supabase.rpc("admin_decide_pending_photographer_review", {
      p_review_id: reviewId,
      p_decision: decision,
    });
    if (error) return { ok: false, reason: mapError(error.message) };
    row = Array.isArray(data) ? (data[0] ?? null) : null;
  } catch {
    return { ok: false, reason: "decision_failed" };
  }
  const outcome = row?.outcome;
  const state = typeof row?.moderation_state === "string" ? row.moderation_state : null;
  if (
    (outcome !== "decided" && outcome !== "already_applied" && outcome !== "already_reviewed") ||
    !state
  ) {
    return { ok: false, reason: "decision_failed" };
  }

  if (outcome !== "already_reviewed") {
    // Mêmes pages que l'action du site : avis, note moyenne et compteur
    // de l'annuaire (`layout` régénère aussi les cartes de /photographes).
    try {
      revalidate("/admin/avis");
      revalidate("/admin");
      revalidate("/photographes", "layout");
    } catch {
      // Hors contexte Next (tests) : sans effet sur la décision.
    }
  }

  return { ok: true, outcome, state };
}
