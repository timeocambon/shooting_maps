import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import { revalidatePath } from "next/cache";
import {
  runLeasedCleanup,
  type CleanupState,
} from "@/features/photographers/server/photographer-cleanup";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Suppression de sa propre fiche photographe depuis l'application (le
 * compte Spotride est conservé).
 *
 * - `delete_my_photographer_profile_checked`, appelée avec le jeton du
 *   propriétaire : session normale exigée (jamais de récupération), compte
 *   déterminé par le serveur, propriété et version vérifiées sous verrou,
 *   clé de demande (rejeu sans seconde trace), trace et suppression dans la
 *   même transaction.
 * - Nettoyage du stockage ensuite avec le client de service (le propriétaire
 *   n'a plus de droit sur le dossier une fois la fiche supprimée), limité au
 *   bucket `photographer-photos` et au dossier `photographers/<id>/` ; état
 *   conservé côté serveur pour une reprise sans nouvelle suppression.
 * Les chemins de fichiers ne sont jamais renvoyés à l'application.
 */
export type OwnDeletionFailure =
  | "session_expired"
  | "invalid_request"
  | "deletion_failed";

export type OwnDeletionResult =
  | "deleted"
  | "deleted_elsewhere"
  | "not_owner"
  | "modified"
  | "not_applied"
  | "unknown";

export type OwnDeletionOutcome =
  | { ok: true; result: OwnDeletionResult; replayed: boolean; cleanup: CleanupState | null }
  | { ok: false; reason: OwnDeletionFailure };

type Revalidate = (path: string, type?: "layout" | "page") => void;

type Clients = {
  /** Client lié au jeton vérifié du propriétaire (RLS, auth.uid()). */
  userClient: SupabaseClient<Database>;
  /** Client de service, côté serveur uniquement ; null si non configuré. */
  serviceClient: SupabaseClient<Database> | null;
  revalidate?: Revalidate;
};

function mapError(message: string): OwnDeletionFailure {
  if (message.includes("not_authenticated")) return "session_expired";
  if (message.includes("invalid_request") || message.includes("request_key_conflict")) {
    return "invalid_request";
  }
  return "deletion_failed";
}

const firstRow = (data: unknown): Record<string, unknown> | null =>
  Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;

async function cleanup(
  serviceClient: SupabaseClient<Database> | null,
  requestKey: string,
  storedState: unknown,
): Promise<CleanupState> {
  if (storedState === "done") return "done";
  // Sans clé de service, rien n'est retiré : la demande reste dans la file
  // de reprise de la tâche planifiée.
  if (!serviceClient) return "incomplete";
  return runLeasedCleanup(serviceClient, serviceClient, requestKey);
}

function revalidateAfter(revalidate: Revalidate, slug: unknown) {
  try {
    revalidate("/");
    revalidate("/photographes", "layout");
    if (typeof slug === "string" && slug) revalidate(`/photographes/${slug}`);
    revalidate("/mon-espace");
    revalidate("/admin");
    revalidate("/admin/photographes");
  } catch {
    // Hors contexte Next (tests).
  }
}

const KNOWN: readonly string[] = [
  "deleted",
  "deleted_elsewhere",
  "not_owner",
  "modified",
  "not_applied",
  "unknown",
];

export async function deleteMyPhotographer(
  { userClient, serviceClient, revalidate: revalidateDep }: Clients,
  photographerId: string,
  expectedVersion: string,
  requestKey: string,
): Promise<OwnDeletionOutcome> {
  const revalidate: Revalidate = revalidateDep ?? ((path, type) => revalidatePath(path, type));
  let row: Record<string, unknown> | null;
  try {
    const { data, error } = await userClient.rpc("delete_my_photographer_profile_checked", {
      p_photographer_id: photographerId,
      p_expected_version: expectedVersion,
      p_request_key: requestKey,
    });
    if (error) return { ok: false, reason: mapError(error.message) };
    row = firstRow(data);
  } catch {
    return { ok: false, reason: "deletion_failed" };
  }

  const outcome = row?.outcome === "not_found" ? "unknown" : row?.outcome;
  if (typeof outcome !== "string" || !KNOWN.includes(outcome)) {
    return { ok: false, reason: "deletion_failed" };
  }
  if (outcome === "deleted") {
    const state = await cleanup(serviceClient, requestKey, row?.cleanup_state);
    revalidateAfter(revalidate, row?.photographer_slug);
    return { ok: true, result: "deleted", replayed: row?.replayed === true, cleanup: state };
  }
  return { ok: true, result: outcome as OwnDeletionResult, replayed: false, cleanup: null };
}

/** Résultat d'une demande après une coupure : ne supprime jamais. */
export async function getMyPhotographerDeletionStatus(
  { userClient, serviceClient, revalidate: revalidateDep }: Clients,
  photographerId: string,
  expectedVersion: string,
  requestKey: string,
): Promise<OwnDeletionOutcome> {
  const revalidate: Revalidate = revalidateDep ?? ((path, type) => revalidatePath(path, type));
  let row: Record<string, unknown> | null;
  try {
    const { data, error } = await userClient.rpc("my_photographer_deletion_status", {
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
  if (typeof result !== "string" || !KNOWN.includes(result)) {
    return { ok: false, reason: "deletion_failed" };
  }
  if (result === "deleted") {
    // Reprise du nettoyage si nécessaire, sans nouvelle suppression.
    const state = await cleanup(serviceClient, requestKey, row?.cleanup_state);
    revalidateAfter(revalidate, row?.photographer_slug);
    return { ok: true, result: "deleted", replayed: true, cleanup: state };
  }
  return { ok: true, result: result as OwnDeletionResult, replayed: false, cleanup: null };
}
