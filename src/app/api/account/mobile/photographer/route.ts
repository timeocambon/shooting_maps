import { z } from "zod";
import {
  deleteMyPhotographer,
  getMyPhotographerDeletionStatus,
  type OwnDeletionFailure,
} from "@/features/account/server/delete-my-photographer";
import { verifyBearer } from "@/lib/supabase/bearer-auth";
import {
  createSupabaseServiceRoleClient,
  isServiceRoleConfigured,
} from "@/lib/supabase/service-role-server";

export const runtime = "nodejs";

const HEADERS = { "Cache-Control": "no-store, private", Vary: "Authorization" } as const;

/**
 * L'application transmet l'identifiant de la fiche confirmée, sa version et
 * une clé de demande stable. Le compte vient du jeton vérifié : l'identifiant
 * ne sert qu'à confirmer la fiche visée. Jamais de chemin de fichier.
 */
const requestSchema = z
  .object({
    photographerId: z.uuid(),
    expectedVersion: z.string().min(1).max(200),
    requestKey: z.uuid(),
  })
  .strict();

const ERRORS = {
  unauthenticated: { status: 401, message: "Connexion requise." },
  session_expired: { status: 401, message: "Session expirée. Reconnecte-toi." },
  invalid_request: { status: 400, message: "Requête invalide." },
  not_configured: { status: 503, message: "Service momentanément indisponible." },
  deletion_failed: {
    status: 503,
    message: "La suppression n’a pas pu être traitée. Vérifie le résultat avant de réessayer.",
  },
} as const;

type ErrorCode = keyof typeof ERRORS;

function fail(error: ErrorCode | OwnDeletionFailure) {
  const { status, message } = ERRORS[error];
  return Response.json({ ok: false, error, message }, { status, headers: HEADERS });
}

/** Client de service pour le seul nettoyage du stockage (null si absent). */
function serviceClientOrNull() {
  if (!isServiceRoleConfigured()) return null;
  try {
    return createSupabaseServiceRoleClient();
  } catch {
    return null;
  }
}

function respond(result: Awaited<ReturnType<typeof deleteMyPhotographer>>, photographerId: string) {
  if (!result.ok) return fail(result.reason);
  return Response.json(
    {
      ok: true,
      photographerId,
      result: result.result,
      replayed: result.replayed,
      cleanup: result.cleanup,
    },
    { status: 200, headers: HEADERS },
  );
}

/**
 * Suppression de la fiche du compte (le compte est conservé). Résultats
 * connus avec `ok: true` et `result` : deleted, deleted_elsewhere,
 * not_owner, modified ou unknown.
 */
export async function POST(request: Request) {
  const verified = await verifyBearer(request);
  if (!verified.ok) return fail(verified.error === "unavailable" ? "not_configured" : verified.error);

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return fail("invalid_request");
  }
  const body = requestSchema.safeParse(raw);
  if (!body.success) return fail("invalid_request");

  const result = await deleteMyPhotographer(
    { userClient: verified.supabase, serviceClient: serviceClientOrNull() },
    body.data.photographerId,
    body.data.expectedVersion,
    body.data.requestKey,
  );
  return respond(result, body.data.photographerId);
}

/**
 * Résultat d'une demande après une coupure (`photographerId`, `version`,
 * `key`). Ne supprime jamais ; reprend le nettoyage d'une suppression
 * confirmée. `result` : deleted, deleted_elsewhere, not_owner, modified,
 * not_applied ou unknown.
 */
export async function GET(request: Request) {
  const verified = await verifyBearer(request);
  if (!verified.ok) return fail(verified.error === "unavailable" ? "not_configured" : verified.error);

  const search = new URL(request.url).searchParams;
  const query = requestSchema.safeParse({
    photographerId: search.get("photographerId"),
    expectedVersion: search.get("version"),
    requestKey: search.get("key"),
  });
  if (!query.success) return fail("invalid_request");

  const result = await getMyPhotographerDeletionStatus(
    { userClient: verified.supabase, serviceClient: serviceClientOrNull() },
    query.data.photographerId,
    query.data.expectedVersion,
    query.data.requestKey,
  );
  return respond(result, query.data.photographerId);
}
