import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Suppression définitive d'un compte Spotride, demandée par son titulaire.
 *
 * Ordre (aucune étape n'est sautée, le compte Auth est supprimé en dernier) :
 * 1. compte Auth retrouvé par l'identifiant du jeton vérifié (jamais par une
 *    donnée envoyée par l'application) ; déjà supprimé → succès idempotent ;
 * 2. comptes de l'équipe refusés (la suppression retirerait l'accès admin) ;
 * 3. fiches photographe du compte : fichiers Storage d'abord ;
 * 4. puis la fiche elle-même, par `delete_my_photographer_profile` appelée
 *    avec le jeton du titulaire (audit « owner_deleted » existant ; photos
 *    et avis supprimés par cascade) ;
 * 5. adresse e-mail retirée des journaux « profile_claimed » du compte (le
 *    journal est conservé, seule la donnée personnelle part) ;
 * 6. compte Auth supprimé par l'API d'administration ; `profiles` part par
 *    cascade, les autres références passent à `null` (clés étrangères).
 * Si une étape 3 à 5 échoue, le compte Auth n'est pas supprimé : l'appelant
 * peut réessayer. Aucun spot public ni journal de modération n'est supprimé.
 * Rien n'est journalisé.
 */

type Client = SupabaseClient<Database>;

export const PHOTOGRAPHER_BUCKET = "photographer-photos";
/** Jeton émis il y a moins de 5 minutes : réauthentification récente exigée. */
export const MAX_AUTH_AGE_SECONDS = 5 * 60;

export type DeleteAccountFailure = "staff_account" | "cleanup_failed" | "unavailable";
export type DeleteAccountResult =
  | { ok: true; alreadyDeleted: boolean }
  | { ok: false; reason: DeleteAccountFailure };

/** Âge du jeton : récent, non futur (une minute de tolérance d'horloge). */
export function isRecentAuthentication(iat: number | null, now: number): boolean {
  if (iat === null) return false;
  const age = now / 1000 - iat;
  return age >= -60 && age <= MAX_AUTH_AGE_SECONDS;
}

/** Chemin Storage d'une photo de cette fiche (jamais un autre dossier). */
export function isPhotographerObjectPath(path: unknown, photographerId: string): path is string {
  return (
    typeof path === "string" &&
    path.startsWith(`photographers/${photographerId}/`) &&
    !path.includes("..") &&
    path.split("/").length === 3
  );
}

const isNotFound = (error: { status?: number; code?: string } | null | undefined) =>
  !!error && (error.status === 404 || error.code === "user_not_found");

export async function deleteAccount(
  {
    userId,
    userClient,
    adminClient,
  }: {
    /** Identifiant issu du jeton vérifié. */
    userId: string;
    /** Client lié au jeton du titulaire (RPC d'audit existantes). */
    userClient: Client;
    /** Client service_role, côté serveur uniquement. */
    adminClient: Client;
  },
): Promise<DeleteAccountResult> {
  // 1. Compte encore présent ?
  try {
    const { data, error } = await adminClient.auth.admin.getUserById(userId);
    if (isNotFound(error) || (!error && !data?.user)) return { ok: true, alreadyDeleted: true };
    if (error) return { ok: false, reason: "unavailable" };
  } catch {
    return { ok: false, reason: "unavailable" };
  }

  // 2. Compte de l'équipe : refusé ici.
  try {
    const { data, error } = await adminClient
      .from("admin_users")
      .select("user_id")
      .eq("user_id", userId)
      .maybeSingle();
    if (error) return { ok: false, reason: "unavailable" };
    if (data) return { ok: false, reason: "staff_account" };
  } catch {
    return { ok: false, reason: "unavailable" };
  }

  // 3. Fiches photographe du compte et leurs fichiers.
  type Fiche = { id: string; photographer_photos: { object_path: string }[] | null };
  const readFiches = async (): Promise<Fiche[] | null> => {
    try {
      const { data, error } = await adminClient
        .from("photographers")
        .select("id, photographer_photos(object_path)")
        .eq("owner_user_id", userId);
      return error ? null : ((data ?? []) as Fiche[]);
    } catch {
      return null;
    }
  };
  const fiches = await readFiches();
  if (!fiches) return { ok: false, reason: "cleanup_failed" };

  const paths = fiches.flatMap((fiche) =>
    (fiche.photographer_photos ?? [])
      .map((photo) => photo.object_path)
      .filter((path) => isPhotographerObjectPath(path, fiche.id)),
  );
  for (let index = 0; index < paths.length; index += 100) {
    try {
      const { error } = await adminClient.storage
        .from(PHOTOGRAPHER_BUCKET)
        .remove(paths.slice(index, index + 100));
      if (error) return { ok: false, reason: "cleanup_failed" };
    } catch {
      return { ok: false, reason: "cleanup_failed" };
    }
  }

  // 4. Fiches supprimées par la fonction existante (audit, cascade).
  for (let attempt = 0; attempt < fiches.length; attempt += 1) {
    try {
      const { error } = await userClient.rpc("delete_my_photographer_profile");
      if (error) {
        // Plus aucune fiche (requête concurrente) : étape terminée.
        if ((error.message ?? "").includes("not_owner")) break;
        return { ok: false, reason: "cleanup_failed" };
      }
    } catch {
      return { ok: false, reason: "cleanup_failed" };
    }
  }
  const remaining = await readFiches();
  if (!remaining || remaining.length > 0) return { ok: false, reason: "cleanup_failed" };

  // 5. Adresse e-mail retirée des journaux de rattachement (journal conservé).
  try {
    const { data: logs, error } = await adminClient
      .from("moderation_actions")
      .select("id, details")
      .eq("actor_user_id", userId)
      .eq("action", "profile_claimed");
    if (error) return { ok: false, reason: "cleanup_failed" };
    for (const log of logs ?? []) {
      const details = (log.details ?? {}) as Record<string, unknown>;
      if (!("email" in details)) continue;
      const { email: _removed, ...rest } = details;
      void _removed;
      const { error: updateError } = await adminClient
        .from("moderation_actions")
        .update({ details: rest as Database["public"]["Tables"]["moderation_actions"]["Update"]["details"] })
        .eq("id", log.id);
      if (updateError) return { ok: false, reason: "cleanup_failed" };
    }
  } catch {
    return { ok: false, reason: "cleanup_failed" };
  }

  // 6. Compte Auth (profiles par cascade).
  try {
    const { error } = await adminClient.auth.admin.deleteUser(userId);
    if (isNotFound(error)) return { ok: true, alreadyDeleted: true };
    if (error) return { ok: false, reason: "unavailable" };
  } catch {
    return { ok: false, reason: "unavailable" };
  }
  return { ok: true, alreadyDeleted: false };
}
