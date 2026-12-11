import "server-only";

import {
  createUserTokenClient,
  expiredUnverified,
  isJwtRejection,
  readBearerToken,
  verifyBearer,
  type UserTokenClient,
} from "@/lib/supabase/bearer-auth";

/**
 * Contrôle d'accès des endpoints /api/admin/mobile/*.
 *
 * Chaque requête doit porter le jeton de la session Supabase de l'application
 * (`Authorization: Bearer …`). Aucun rôle envoyé par l'application n'est lu :
 *
 * 1. le JWT est vérifié par Supabase Auth (`getClaims`) ;
 * 2. `public.admin_mobile_access` est appelée **avec ce jeton** : la base
 *    vérifie de nouveau le JWT, l'appartenance à l'équipe (`admin_users`),
 *    le niveau AAL2 et la limitation de fréquence ;
 * 3. les données sont lues avec ce même client, donc sous les politiques RLS
 *    existantes (`private.is_staff()`) — jamais avec la clé de service.
 */

export type MobileAdminClient = UserTokenClient;
export type MobileAdminRole = "moderator" | "administrator";
export type MobileAdminAction = "read" | "write";

export type MobileAdminDenial =
  | "unauthenticated"
  | "session_expired"
  | "forbidden"
  | "mfa_required"
  | "rate_limit"
  | "unavailable";

export type MobileAdminAccess =
  | { ok: true; supabase: MobileAdminClient; role: MobileAdminRole }
  | { ok: false; error: MobileAdminDenial };

/** Jeton du header `Authorization: Bearer …` (logique partagée, voir `bearer-auth`). */
export { readBearerToken };

/** Client Supabase lié au jeton de l'appelant (clé publique, aucune session conservée). */
export const createMobileAdminClient = createUserTokenClient;

export async function authorizeMobileAdmin(
  request: Request,
  action: MobileAdminAction,
  {
    createClientForToken = createMobileAdminClient,
    now = Date.now,
  }: {
    createClientForToken?: (token: string) => MobileAdminClient | null;
    now?: () => number;
  } = {},
): Promise<MobileAdminAccess> {
  // Jeton vérifié par Supabase Auth (logique partagée avec les autres endpoints mobiles).
  const verified = await verifyBearer(request, { createClientForToken, now });
  if (!verified.ok) return verified;
  const { token, supabase, claims } = verified;
  const rejected = (): MobileAdminAccess => ({
    ok: false,
    error: expiredUnverified(token, now()) ? "session_expired" : "unauthenticated",
  });

  const { data: access, error } = await supabase.rpc("admin_mobile_access", { p_action: action });
  if (error) {
    // JWT refusé par PostgREST (expiré entre-temps, révoqué…) : 401.
    if (isJwtRejection(error as { code?: string; message?: string })) return rejected();
    return { ok: false, error: "unavailable" };
  }

  if (access === "moderator" || access === "administrator") {
    // Double contrôle : le jeton vérifié doit lui aussi être en AAL2.
    if (claims.aal !== "aal2") return { ok: false, error: "mfa_required" };
    return { ok: true, supabase, role: access };
  }
  if (access === "mfa_required" || access === "rate_limit" || access === "forbidden") {
    return { ok: false, error: access };
  }
  return { ok: false, error: "forbidden" };
}

const DENIAL_RESPONSES: Record<MobileAdminDenial, { status: number; message: string }> = {
  unauthenticated: { status: 401, message: "Connexion requise." },
  session_expired: { status: 401, message: "Session expirée. Reconnecte-toi." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  mfa_required: { status: 403, message: "Vérification en deux étapes requise." },
  rate_limit: { status: 429, message: "Trop de requêtes. Réessaie dans quelques instants." },
  unavailable: { status: 503, message: "Service momentanément indisponible." },
};

export const NO_STORE_HEADERS = {
  "Cache-Control": "no-store, private",
  Vary: "Authorization",
} as const;

export function mobileAdminJson(body: unknown, status = 200): Response {
  return Response.json(body, { status, headers: NO_STORE_HEADERS });
}

export function mobileAdminDenied(error: MobileAdminDenial): Response {
  const { status, message } = DENIAL_RESPONSES[error];
  return mobileAdminJson({ ok: false, error, message }, status);
}
