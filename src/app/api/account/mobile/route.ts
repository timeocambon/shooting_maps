import { deleteAccount, isRecentAuthentication } from "@/features/account/server/delete-account";
import { verifyBearer } from "@/lib/supabase/bearer-auth";
import {
  createSupabaseServiceRoleClient,
  isServiceRoleConfigured,
} from "@/lib/supabase/service-role-server";

export const runtime = "nodejs";

const HEADERS = { "Cache-Control": "no-store, private", Vary: "Authorization" } as const;

const ERRORS = {
  unauthenticated: { status: 401, message: "Connexion requise." },
  session_expired: { status: 401, message: "Session expirée. Reconnecte-toi." },
  reauthentication_required: {
    status: 401,
    message: "Confirme de nouveau ton mot de passe avant de supprimer ton compte.",
  },
  staff_account: {
    status: 409,
    message: "Un compte de l’équipe ne peut pas être supprimé depuis l’application.",
  },
  not_configured: { status: 503, message: "La suppression de compte n’est pas disponible pour le moment." },
  cleanup_failed: {
    status: 503,
    message: "La suppression n’a pas pu aboutir. Ton compte est conservé : réessaie dans quelques instants.",
  },
  unavailable: { status: 503, message: "Service momentanément indisponible. Réessaie plus tard." },
} as const;

type ErrorCode = keyof typeof ERRORS;

function fail(error: ErrorCode) {
  const { status, message } = ERRORS[error];
  return Response.json({ ok: false, error, message }, { status, headers: HEADERS });
}

/**
 * Suppression définitive du compte de l'appelant (application mobile).
 * Le compte supprimé est celui du jeton vérifié, jamais un identifiant
 * envoyé par l'application ; le jeton doit avoir été émis il y a moins de
 * 5 minutes (mot de passe confirmé juste avant). Réponse sans donnée.
 */
export async function DELETE(request: Request) {
  const verified = await verifyBearer(request);
  if (!verified.ok) return fail(verified.error === "unavailable" ? "not_configured" : verified.error);
  if (!isRecentAuthentication(verified.claims.iat, Date.now())) return fail("reauthentication_required");
  if (!isServiceRoleConfigured()) return fail("not_configured");

  let adminClient;
  try {
    adminClient = createSupabaseServiceRoleClient();
  } catch {
    return fail("not_configured");
  }

  const result = await deleteAccount({
    userId: verified.claims.sub,
    userClient: verified.supabase,
    adminClient,
  });
  if (!result.ok) return fail(result.reason);
  return Response.json({ ok: true }, { status: 200, headers: HEADERS });
}
