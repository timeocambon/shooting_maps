import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Décision initiale sur une fiche photographe EN ATTENTE (publier ou
 * refuser), pour l'administration mobile. Réutilise
 * `admin_review_photographer` tel quel : la fiche est verrouillée, elle doit
 * être en attente (sinon `already_reviewed`), et le déclencheur
 * `audit_state_change` écrit une seule trace avec l'identité du modérateur
 * (session du modérateur, `auth.uid()`). La publication approuve aussi les
 * photos encore en attente.
 *
 * `already_reviewed` : l'état réel est relu. S'il correspond à la décision
 * demandée, c'est un rejeu (aucune écriture, aucune trace) ; sinon la
 * première décision est conservée et transmise telle quelle.
 */
export const PHOTOGRAPHER_DECISIONS = ["published", "rejected"] as const;
export type PhotographerDecision = (typeof PHOTOGRAPHER_DECISIONS)[number];
export const MAX_PHOTOGRAPHER_NOTE_LENGTH = 2000;

export type PhotographerDecisionFailure =
  | "forbidden"
  | "not_found"
  | "invalid_request"
  | "invalid_note"
  | "decision_failed";

export type PhotographerDecisionResult =
  | { ok: true; outcome: "decided" | "already_applied" | "already_reviewed"; state: string }
  | { ok: false; reason: PhotographerDecisionFailure };

type Revalidate = (path: string, type?: "layout" | "page") => void;

function mapError(message: string): PhotographerDecisionFailure | "already_reviewed" {
  if (message.includes("already_reviewed")) return "already_reviewed";
  if (message.toLowerCase().includes("forbidden")) return "forbidden";
  if (message.includes("photographer_not_found")) return "not_found";
  if (message.includes("invalid_note")) return "invalid_note";
  if (message.includes("invalid_decision")) return "invalid_request";
  return "decision_failed";
}

async function readState(
  supabase: SupabaseClient<Database>,
  id: string,
): Promise<{ state: string; slug: string } | null> {
  const { data, error } = await supabase
    .from("photographers")
    .select("publication_state, slug")
    .eq("id", id)
    .maybeSingle();
  if (error || !data) return null;
  return { state: data.publication_state, slug: data.slug };
}

export async function decidePendingPhotographer(
  supabase: SupabaseClient<Database>,
  photographerId: string,
  decision: PhotographerDecision,
  internalNote: string,
  deps: { revalidate?: Revalidate } = {},
): Promise<PhotographerDecisionResult> {
  const revalidate: Revalidate =
    deps.revalidate ?? ((path, type) => revalidatePath(path, type));
  const note = internalNote.trim();
  if (note.length > MAX_PHOTOGRAPHER_NOTE_LENGTH) return { ok: false, reason: "invalid_note" };

  let failure: PhotographerDecisionFailure | "already_reviewed" | null = null;
  try {
    const { error } = await supabase.rpc("admin_review_photographer", {
      p_photographer_id: photographerId,
      p_decision: decision,
      p_internal_note: note,
    });
    if (error) failure = mapError(error.message);
  } catch {
    failure = "decision_failed";
  }

  if (failure && failure !== "already_reviewed") return { ok: false, reason: failure };

  // Après décision ou refus « déjà traité » : état réel relu.
  const current = await readState(supabase, photographerId);
  if (!current) return { ok: false, reason: failure ? "decision_failed" : "not_found" };

  if (failure === "already_reviewed") {
    return current.state === decision
      ? { ok: true, outcome: "already_applied", state: current.state }
      : { ok: true, outcome: "already_reviewed", state: current.state };
  }

  // Mêmes pages que l'action du site, plus la fiche publique et la fiche
  // d'administration (« layout » couvre déjà /photographes/[slug]).
  try {
    revalidate("/");
    revalidate("/photographes", "layout");
    revalidate(`/photographes/${current.slug}`);
    revalidate("/admin");
    revalidate("/admin/photographes");
    revalidate(`/admin/photographes/${photographerId}`);
  } catch {
    // Hors contexte Next (tests) : sans effet sur la décision.
  }

  return { ok: true, outcome: "decided", state: current.state };
}
