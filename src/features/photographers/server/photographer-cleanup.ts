import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Nettoyage du stockage après la suppression d'une fiche photographe,
 * commun aux routes mobiles (équipe, propriétaire) et à la tâche planifiée.
 *
 * - Une tentative prend d'abord un bail sur la demande
 *   (`claim_photographer_cleanup` / `service_claim_photographer_cleanups`) :
 *   la base vérifie que la fiche n'existe plus et qu'aucune autre tentative
 *   n'est en cours. Un bail interrompu expire de lui-même.
 * - Les fichiers retirés sont limités au bucket `photographer-photos` et au
 *   dossier exact `photographers/<id>/` de la demande ; les chemins viennent
 *   de la base ou de la lecture du dossier, jamais d'un client.
 * - Le dossier est relu page par page (toujours depuis le début, puisque
 *   chaque page lue est supprimée : aucun objet n'est sauté). Un fichier
 *   déjà absent compte comme nettoyé.
 * - `done` n'est enregistré que si le dossier a été relu vide. Toute erreur
 *   de lecture ou de suppression laisse la demande à reprendre.
 * - La reprise ne supprime jamais de fiche et n'écrit jamais dans le journal
 *   de modération. Aucun chemin n'est journalisé ni renvoyé.
 */
export const PHOTOGRAPHER_BUCKET = "photographer-photos";
const PAGE_SIZE = 100;
/** Garde-fou : au plus 50 pages (5 000 objets) par tentative. */
const MAX_PAGES = 50;

type Client = SupabaseClient<Database>;

export type CleanupState = "done" | "incomplete";

/** Chemin validé : un fichier directement dans le dossier de cette fiche. */
export function isPhotographerObjectPath(photographerId: string, path: unknown): path is string {
  if (typeof path !== "string" || path.length > 300) return false;
  const prefix = `photographers/${photographerId}/`;
  if (!path.startsWith(prefix)) return false;
  const name = path.slice(prefix.length);
  return name.length > 0 && !name.includes("/") && name !== "." && name !== "..";
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type FolderPage =
  | { ok: true; files: string[]; hasSubfolders: boolean }
  | { ok: false };

async function readFirstPage(storage: Client, photographerId: string): Promise<FolderPage> {
  const folder = `photographers/${photographerId}`;
  try {
    const { data, error } = await storage.storage.from(PHOTOGRAPHER_BUCKET).list(folder, {
      limit: PAGE_SIZE,
      offset: 0,
      sortBy: { column: "name", order: "asc" },
    });
    if (error || !Array.isArray(data)) return { ok: false };
    const files: string[] = [];
    let hasSubfolders = false;
    for (const item of data) {
      // Un sous-dossier n'a pas d'identifiant : jamais parcouru ni supprimé.
      if (item.id === null) {
        hasSubfolders = true;
        continue;
      }
      const path = `${folder}/${item.name}`;
      if (isPhotographerObjectPath(photographerId, path)) files.push(path);
      else hasSubfolders = true;
    }
    return { ok: true, files, hasSubfolders };
  } catch {
    return { ok: false };
  }
}

async function removePaths(storage: Client, paths: string[]): Promise<boolean> {
  if (paths.length === 0) return true;
  try {
    // Un fichier déjà absent n'est pas une erreur : il est simplement ignoré.
    const { error } = await storage.storage.from(PHOTOGRAPHER_BUCKET).remove(paths);
    return !error;
  } catch {
    return false;
  }
}

export type PurgeResult = {
  /** Dossier relu vide après suppression (seule condition de `done`). */
  folderEmpty: boolean;
  /** Chemins encore présents ou dont la suppression n'est pas confirmée. */
  remaining: string[];
};

/**
 * Vide le dossier de la fiche. À n'appeler qu'avec un bail obtenu (fiche
 * confirmée absente par la base).
 */
export async function purgePhotographerFolder(
  storage: Client,
  photographerId: string,
  recordedPaths: readonly unknown[],
): Promise<PurgeResult> {
  const recorded = [
    ...new Set(
      recordedPaths.filter((path): path is string => isPhotographerObjectPath(photographerId, path)),
    ),
  ];

  // 1. Chemins enregistrés en base (couvre aussi un dossier illisible).
  const recordedRemoved = await removePaths(storage, recorded);

  // 2. Dossier relu depuis le début jusqu'à ce qu'il soit vide.
  let lastSeen: string[] = [];
  for (let page = 0; page < MAX_PAGES; page += 1) {
    const listing = await readFirstPage(storage, photographerId);
    if (!listing.ok) {
      // Lecture impossible : jamais « done », même sans chemin enregistré.
      return { folderEmpty: false, remaining: recordedRemoved ? lastSeen : [...recorded, ...lastSeen] };
    }
    if (listing.files.length === 0) {
      // Dossier vide : les chemins enregistrés sont absents, donc nettoyés.
      return { folderEmpty: !listing.hasSubfolders, remaining: [] };
    }
    const sameAsBefore =
      listing.files.length === lastSeen.length &&
      listing.files.every((path, index) => path === lastSeen[index]);
    if (sameAsBefore) {
      // Aucune progression (suppression sans effet) : à reprendre plus tard.
      return { folderEmpty: false, remaining: listing.files };
    }
    lastSeen = listing.files;
    if (!(await removePaths(storage, listing.files))) {
      return { folderEmpty: false, remaining: listing.files };
    }
  }
  return { folderEmpty: false, remaining: lastSeen };
}

type ClaimedRow = { lease_token?: unknown; photographer_id?: unknown; object_paths?: unknown };

/** Une tentative complète sur une demande déjà prise ; jamais d'exception. */
async function runClaimed(
  coordinator: Client,
  storage: Client,
  requestKey: string,
  row: ClaimedRow,
): Promise<"done" | "incomplete" | "stale" | "failed"> {
  const token = row.lease_token;
  const photographerId = row.photographer_id;
  if (typeof token !== "string" || typeof photographerId !== "string" || !UUID.test(photographerId)) {
    return "failed";
  }
  let purge: PurgeResult;
  try {
    purge = await purgePhotographerFolder(
      storage,
      photographerId,
      Array.isArray(row.object_paths) ? row.object_paths : [],
    );
  } catch {
    purge = { folderEmpty: false, remaining: [] };
  }
  try {
    const { data, error } = await coordinator.rpc("complete_photographer_cleanup", {
      p_request_key: requestKey,
      p_lease_token: token,
      p_folder_empty: purge.folderEmpty,
      p_remaining_paths: purge.remaining,
    });
    if (error) return "failed"; // bail expiré : la demande redeviendra disponible
    return data === "done" || data === "incomplete" || data === "stale" ? data : "failed";
  } catch {
    return "failed";
  }
}

/**
 * Nettoyage d'une demande précise, juste après la suppression (routes
 * mobiles). `coordinator` : session du modérateur ou client de service ;
 * `storage` : client autorisé sur le bucket. Renvoie `done` seulement si le
 * dossier a été confirmé vide (ou l'était déjà) ; sinon la demande reste
 * dans la file de reprise.
 */
export async function runLeasedCleanup(
  coordinator: Client,
  storage: Client,
  requestKey: string,
): Promise<CleanupState> {
  try {
    const { data, error } = await coordinator.rpc("claim_photographer_cleanup", {
      p_request_key: requestKey,
      p_lease_seconds: 120,
    });
    if (error || !Array.isArray(data) || !data[0]) return "incomplete";
    const row = data[0] as ClaimedRow & { status?: unknown };
    if (row.status === "done") return "done";
    // busy : une autre tentative est en cours ; elle enregistrera le résultat.
    if (row.status !== "claimed") return "incomplete";
    const result = await runClaimed(coordinator, storage, requestKey, row);
    return result === "done" ? "done" : "incomplete";
  } catch {
    return "incomplete";
  }
}

export type CleanupBatchReport = {
  claimed: number;
  done: number;
  incomplete: number;
  stale: number;
  failed: number;
};

/**
 * Passage de la tâche planifiée : prend au plus `limit` demandes échues et
 * les traite une par une. Une erreur sur une fiche n'arrête pas les autres.
 * Renvoie uniquement des compteurs globaux.
 */
export async function runCleanupBatch(
  serviceClient: Client,
  limit = 10,
): Promise<{ ok: true; report: CleanupBatchReport } | { ok: false }> {
  let rows: unknown[];
  try {
    const { data, error } = await serviceClient.rpc("service_claim_photographer_cleanups", {
      p_limit: limit,
      p_lease_seconds: 300,
    });
    if (error || !Array.isArray(data)) return { ok: false };
    rows = data;
  } catch {
    return { ok: false };
  }

  const report: CleanupBatchReport = {
    claimed: rows.length,
    done: 0,
    incomplete: 0,
    stale: 0,
    failed: 0,
  };
  for (const raw of rows) {
    const row = (raw ?? {}) as ClaimedRow & { request_key?: unknown };
    if (typeof row.request_key !== "string" || !UUID.test(row.request_key)) {
      report.failed += 1;
      continue;
    }
    const result = await runClaimed(serviceClient, serviceClient, row.request_key, row);
    report[result] += 1;
  }
  return { ok: true, report };
}
