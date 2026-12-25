import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Modération d'une photo de portfolio depuis l'administration mobile, avec
 * la session du modérateur. Passe par `admin_moderate_photographer_photo` :
 * appartenance à la fiche, verrou, comparaison de la version lue et de
 * l'état réel dans la même transaction ; seuls le statut de la photo et le
 * journal sont écrits.
 */
export const PHOTO_MODERATION_STATES = ["approved", "hidden"] as const;
export type PhotoModerationState = (typeof PHOTO_MODERATION_STATES)[number];

export type PhotoModerationFailure =
  | "forbidden"
  | "not_found"
  | "invalid_request"
  | "change_failed";

export type PhotoModerationResult =
  | {
      ok: true;
      /** changed ; already_applied : déjà dans cet état ; conflict : modifiée depuis la lecture. */
      outcome: "changed" | "already_applied" | "conflict";
      state: string;
      version: number;
    }
  | { ok: false; reason: PhotoModerationFailure };

type Revalidate = (path: string, type?: "layout" | "page") => void;

function mapError(message: string): PhotoModerationFailure {
  if (message.toLowerCase().includes("forbidden")) return "forbidden";
  if (message.includes("photo_not_found")) return "not_found";
  if (message.includes("invalid_state") || message.includes("invalid_version")) {
    return "invalid_request";
  }
  return "change_failed";
}

const OUTCOMES = ["changed", "already_applied", "conflict"] as const;

export async function moderatePhotographerPhoto(
  supabase: SupabaseClient<Database>,
  photographerId: string,
  photoId: string,
  state: PhotoModerationState,
  expectedVersion: number,
  deps: { revalidate?: Revalidate } = {},
): Promise<PhotoModerationResult> {
  const revalidate: Revalidate = deps.revalidate ?? ((path, type) => revalidatePath(path, type));

  let row: Record<string, unknown> | null = null;
  try {
    const { data, error } = await supabase.rpc("admin_moderate_photographer_photo", {
      p_photographer_id: photographerId,
      p_photo_id: photoId,
      p_state: state,
      p_expected_version: expectedVersion,
    });
    if (error) return { ok: false, reason: mapError(error.message) };
    row = Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;
  } catch {
    return { ok: false, reason: "change_failed" };
  }

  const outcome = row?.outcome;
  const current = row?.current_state;
  const version = Number(row?.current_version);
  if (
    !(OUTCOMES as readonly unknown[]).includes(outcome) ||
    typeof current !== "string" ||
    !Number.isSafeInteger(version)
  ) {
    return { ok: false, reason: "change_failed" };
  }

  if (outcome === "changed") {
    // Pages de l'action du site (annuaire en « layout », fiche
    // d'administration), plus la fiche publique, la liste d'administration
    // et l'accueil : galerie et couverture recalculées au prochain chargement.
    try {
      const { data } = await supabase
        .from("photographers")
        .select("slug")
        .eq("id", photographerId)
        .maybeSingle();
      revalidate("/");
      revalidate("/photographes", "layout");
      if (data?.slug) revalidate(`/photographes/${data.slug}`);
      revalidate("/admin/photographes");
      revalidate(`/admin/photographes/${photographerId}`);
    } catch {
      // Hors contexte Next (tests) : sans effet sur la décision.
    }
  }

  return {
    ok: true,
    outcome: outcome as (typeof OUTCOMES)[number],
    state: current,
    version,
  };
}
