import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import type { Database } from "@/lib/supabase/database.types";
import {
  isPhotographerObjectPath,
  runLeasedCleanup,
  type CleanupState,
} from "./photographer-cleanup";

export { isPhotographerObjectPath, type CleanupState };

/**
 * Suppression définitive d'une fiche photographe depuis l'administration
 * mobile, avec la session du modérateur.
 *
 * - `admin_delete_photographer_checked` : version affichée vérifiée sous
 *   verrou, clé de demande (rejeu = même résultat, sans seconde trace),
 *   trace du journal, enregistrement de la demande et suppression dans la
 *   même transaction. Les chemins des fichiers sont lus par la base, jamais
 *   reçus du client.
 * - Nettoyage du stockage ensuite (`photographer-cleanup.ts` : bail, dossier
 *   `photographers/<id>/` du bucket `photographer-photos` uniquement) ; en
 *   cas d'échec, la demande reste dans la file de reprise de la tâche
 *   planifiée, sans jamais rejouer la suppression.
 */
export type DeletionFailure = "forbidden" | "invalid_request" | "deletion_failed";

export type DeletionResult =
  | {
      ok: true;
      /**
       * deleted : supprimée par cette demande ; deleted_by_other : supprimée
       * ailleurs (journal) ; modified : modifiée depuis l'affichage, rien
       * supprimé ; not_found : introuvable sans trace (résultat inconnu).
       */
      result: "deleted" | "deleted_by_other" | "modified" | "not_found";
      replayed: boolean;
      cleanup: CleanupState | null;
    }
  | { ok: false; reason: DeletionFailure };

export type DeletionStatus =
  | {
      ok: true;
      /** not_applied : la fiche existe, inchangée ; unknown : introuvable sans trace. */
      result: "deleted" | "deleted_by_other" | "modified" | "not_applied" | "unknown";
      cleanup: CleanupState | null;
    }
  | { ok: false; reason: DeletionFailure };

type Revalidate = (path: string, type?: "layout" | "page") => void;
type Deps = { revalidate?: Revalidate };

function mapError(message: string): DeletionFailure {
  if (message.toLowerCase().includes("forbidden")) return "forbidden";
  if (message.includes("invalid_request") || message.includes("request_key_conflict")) {
    return "invalid_request";
  }
  return "deletion_failed";
}

/** Nettoyage d'une suppression par l'équipe : session du modérateur (bail, puis bucket). */
async function cleanupStorage(
  supabase: SupabaseClient<Database>,
  requestKey: string,
): Promise<CleanupState> {
  return runLeasedCleanup(supabase, supabase, requestKey);
}

function revalidateAfterDeletion(revalidate: Revalidate, photographerId: string, slug: unknown) {
  try {
    revalidate("/");
    revalidate("/photographes", "layout");
    if (typeof slug === "string" && slug) revalidate(`/photographes/${slug}`);
    revalidate("/admin");
    revalidate("/admin/photographes");
    revalidate(`/admin/photographes/${photographerId}`);
  } catch {
    // Hors contexte Next (tests).
  }
}

const firstRow = (data: unknown): Record<string, unknown> | null =>
  Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;

export async function deletePhotographerChecked(
  supabase: SupabaseClient<Database>,
  photographerId: string,
  expectedVersion: string,
  requestKey: string,
  deps: Deps = {},
): Promise<DeletionResult> {
  const revalidate: Revalidate = deps.revalidate ?? ((path, type) => revalidatePath(path, type));

  let row: Record<string, unknown> | null;
  try {
    const { data, error } = await supabase.rpc("admin_delete_photographer_checked", {
      p_photographer_id: photographerId,
      p_expected_version: expectedVersion,
      p_request_key: requestKey,
    });
    if (error) return { ok: false, reason: mapError(error.message) };
    row = firstRow(data);
  } catch {
    return { ok: false, reason: "deletion_failed" };
  }

  const outcome = row?.outcome;
  if (outcome === "deleted") {
    const replayed = row?.replayed === true;
    const stored = row?.cleanup_state;
    // Suppression confirmée en base : nettoyage (ou reprise) du stockage.
    const cleanup: CleanupState =
      stored === "done"
        ? "done"
        : await cleanupStorage(supabase, requestKey);
    revalidateAfterDeletion(revalidate, photographerId, row?.photographer_slug);
    return { ok: true, result: "deleted", replayed, cleanup };
  }
  if (outcome === "deleted_by_other" || outcome === "modified" || outcome === "not_found") {
    if (outcome === "deleted_by_other") revalidateAfterDeletion(revalidate, photographerId, null);
    return { ok: true, result: outcome, replayed: false, cleanup: null };
  }
  return { ok: false, reason: "deletion_failed" };
}

/**
 * Résultat d'une demande après une coupure. Ne supprime jamais ; reprend le
 * nettoyage du stockage si la suppression de cette demande est confirmée et
 * que le nettoyage n'est pas terminé.
 */
export async function getPhotographerDeletionStatus(
  supabase: SupabaseClient<Database>,
  photographerId: string,
  expectedVersion: string,
  requestKey: string,
  deps: Deps = {},
): Promise<DeletionStatus> {
  const revalidate: Revalidate = deps.revalidate ?? ((path, type) => revalidatePath(path, type));

  let row: Record<string, unknown> | null;
  try {
    const { data, error } = await supabase.rpc("admin_photographer_deletion_status", {
      p_photographer_id: photographerId,
      p_expected_version: expectedVersion,
      p_request_key: requestKey,
    });
    if (error) return { ok: false, reason: mapError(error.message) };
    row = firstRow(data);
  } catch {
    return { ok: false, reason: "deletion_failed" };
  }

  const result = row?.result;
  if (result === "deleted") {
    const cleanup: CleanupState =
      row?.cleanup_state === "done"
        ? "done"
        : await cleanupStorage(supabase, requestKey);
    revalidateAfterDeletion(revalidate, photographerId, row?.photographer_slug);
    return { ok: true, result, cleanup };
  }
  if (
    result === "deleted_by_other" ||
    result === "modified" ||
    result === "not_applied" ||
    result === "unknown"
  ) {
    return { ok: true, result, cleanup: null };
  }
  return { ok: false, reason: "deletion_failed" };
}
