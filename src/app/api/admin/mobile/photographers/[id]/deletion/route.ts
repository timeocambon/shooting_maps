import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  deletePhotographerChecked,
  getPhotographerDeletionStatus,
  type DeletionFailure,
} from "@/features/photographers/server/photographer-deletion";

export const runtime = "nodejs";

/**
 * Le client ne transmet que la version affichée et une clé de demande
 * stable : jamais de chemin de fichier.
 */
const requestSchema = z
  .object({
    expectedVersion: z.string().min(1).max(200),
    requestKey: z.uuid(),
  })
  .strict();

const FAILURES: Record<DeletionFailure, { status: number; message: string }> = {
  invalid_request: { status: 400, message: "Requête invalide." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  deletion_failed: {
    status: 503,
    message: "La suppression n’a pas pu être traitée. Vérifie le résultat avant de réessayer.",
  },
};

function failure(reason: DeletionFailure) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

type Params = { params: Promise<{ id: string }> };

/**
 * Suppression définitive (rôle et MFA vérifiés à chaque requête, session du
 * modérateur). Les résultats connus sont renvoyés avec `ok: true` et
 * `result` : deleted, deleted_by_other, modified ou not_found.
 */
export async function POST(request: Request, { params }: Params) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return failure("invalid_request");

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return failure("invalid_request");
  }
  const body = requestSchema.safeParse(raw);
  if (!body.success) return failure("invalid_request");

  const result = await deletePhotographerChecked(
    access.supabase,
    id.data,
    body.data.expectedVersion,
    body.data.requestKey,
  );
  if (!result.ok) return failure(result.reason);
  return mobileAdminJson({
    ok: true,
    photographerId: id.data,
    result: result.result,
    replayed: result.replayed,
    cleanup: result.cleanup,
  });
}

/**
 * Résultat d'une demande après une coupure (`version` et `key` en
 * paramètres). Ne supprime jamais ; peut reprendre le nettoyage du
 * stockage d'une suppression confirmée, d'où le contrôle « écriture ».
 * `result` : deleted, deleted_by_other, modified, not_applied ou unknown.
 */
export async function GET(request: Request, { params }: Params) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return failure("invalid_request");

  const search = new URL(request.url).searchParams;
  const query = requestSchema.safeParse({
    expectedVersion: search.get("version"),
    requestKey: search.get("key"),
  });
  if (!query.success) return failure("invalid_request");

  const status = await getPhotographerDeletionStatus(
    access.supabase,
    id.data,
    query.data.expectedVersion,
    query.data.requestKey,
  );
  if (!status.ok) return failure(status.reason);
  return mobileAdminJson({
    ok: true,
    photographerId: id.data,
    result: status.result,
    cleanup: status.cleanup,
  });
}
