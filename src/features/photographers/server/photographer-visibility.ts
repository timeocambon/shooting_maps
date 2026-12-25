import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Masquage et remise en ligne d'une fiche photographe (administration
 * mobile), avec la session du modérateur. Passe par
 * `admin_set_photographer_visibility` : verrou, comparaison de la version lue
 * par le client et de l'état réel dans la même opération d'écriture, règles
 * de transition et journal existants.
 */
export const VISIBILITY_STATES = ["published", "hidden"] as const;
export type VisibilityState = (typeof VISIBILITY_STATES)[number];

export type VisibilityFailure = "forbidden" | "not_found" | "invalid_request" | "change_failed";

export type VisibilityResult =
  | {
      ok: true;
      /**
       * changed : changement enregistré ; already_applied : déjà dans l'état
       * demandé (aucune écriture) ; conflict : fiche modifiée depuis la
       * lecture ; invalid_transition : la fiche n'est plus publiée ni masquée.
       */
      outcome: "changed" | "already_applied" | "conflict" | "invalid_transition";
      state: string;
      version: string;
    }
  | { ok: false; reason: VisibilityFailure };

type Revalidate = (path: string, type?: "layout" | "page") => void;

function mapError(message: string): VisibilityFailure {
  if (message.toLowerCase().includes("forbidden")) return "forbidden";
  if (message.includes("photographer_not_found")) return "not_found";
  if (message.includes("invalid_state") || message.includes("invalid_version")) {
    return "invalid_request";
  }
  return "change_failed";
}

const OUTCOMES = ["changed", "already_applied", "conflict", "invalid_transition"] as const;

export async function setPhotographerVisibility(
  supabase: SupabaseClient<Database>,
  photographerId: string,
  state: VisibilityState,
  expectedVersion: string,
  deps: { revalidate?: Revalidate } = {},
): Promise<VisibilityResult> {
  const revalidate: Revalidate = deps.revalidate ?? ((path, type) => revalidatePath(path, type));

  let row: Record<string, unknown> | null = null;
  try {
    const { data, error } = await supabase.rpc("admin_set_photographer_visibility", {
      p_photographer_id: photographerId,
      p_state: state,
      p_expected_updated_at: expectedVersion,
    });
    if (error) return { ok: false, reason: mapError(error.message) };
    row = Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;
  } catch {
    return { ok: false, reason: "change_failed" };
  }

  const outcome = row?.outcome;
  const current = row?.current_state;
  const version = row?.current_version;
  const slug = row?.photographer_slug;
  if (
    !(OUTCOMES as readonly unknown[]).includes(outcome) ||
    typeof current !== "string" ||
    typeof version !== "string"
  ) {
    return { ok: false, reason: "change_failed" };
  }

  if (outcome === "changed") {
    // Pages de l'action du site, plus l'accueil, le tableau de bord et la
    // fiche publique (« layout » couvre déjà /photographes/[slug]).
    try {
      revalidate("/");
      revalidate("/photographes", "layout");
      if (typeof slug === "string" && slug) revalidate(`/photographes/${slug}`);
      revalidate("/admin");
      revalidate("/admin/photographes");
      revalidate(`/admin/photographes/${photographerId}`);
    } catch {
      // Hors contexte Next (tests) : sans effet sur le changement.
    }
  }

  return {
    ok: true,
    outcome: outcome as (typeof OUTCOMES)[number],
    state: current,
    version,
  };
}
