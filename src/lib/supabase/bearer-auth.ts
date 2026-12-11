import "server-only";

import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import { getPublicEnv } from "@/lib/env";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Authentification `Authorization: Bearer <jeton Supabase>` des endpoints
 * appelés par l'application mobile.
 *
 * Le jeton est vérifié par Supabase Auth (`getClaims`) ; aucun identifiant
 * envoyé par l'application n'est lu. Le client renvoyé est lié à ce jeton
 * (clé publique) : les lectures et RPC passent par les politiques RLS.
 * Aucun jeton n'est journalisé.
 */

export type UserTokenClient = SupabaseClient<Database>;

/** Revendications vérifiées utiles aux contrôles serveur. */
export type VerifiedClaims = {
  sub: string;
  aal: string | null;
  /** Date d'émission (secondes), `null` si absente. */
  iat: number | null;
  exp: number | null;
};

export type BearerDenial = "unauthenticated" | "session_expired" | "unavailable";

export type BearerVerification =
  | { ok: true; token: string; supabase: UserTokenClient; claims: VerifiedClaims }
  | { ok: false; error: BearerDenial };

const JWT_PATTERN = /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/;
const MAX_TOKEN_LENGTH = 8192;

/** Jeton du header `Authorization: Bearer …`, ou `null` s'il est absent ou mal formé. */
export function readBearerToken(request: Request): string | null {
  const header = request.headers.get("authorization");
  if (!header || header.length > MAX_TOKEN_LENGTH + 7) return null;
  const match = /^Bearer ([^\s]+)$/.exec(header);
  if (!match || !JWT_PATTERN.test(match[1])) return null;
  return match[1];
}

/**
 * Date d'expiration lue sans vérification, uniquement pour choisir le
 * message (« session expirée ») d'un jeton déjà refusé.
 */
export function expiredUnverified(token: string, now: number): boolean {
  try {
    const payload = JSON.parse(Buffer.from(token.split(".")[1], "base64url").toString("utf8")) as {
      exp?: unknown;
    };
    return typeof payload.exp === "number" && payload.exp * 1000 <= now;
  } catch {
    return false;
  }
}

/** Client Supabase lié au jeton de l'appelant (clé publique, aucune session conservée). */
export function createUserTokenClient(token: string): UserTokenClient | null {
  const env = getPublicEnv();
  if (!env.NEXT_PUBLIC_SUPABASE_URL || !env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY) return null;
  return createClient<Database>(env.NEXT_PUBLIC_SUPABASE_URL, env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
}

/** Erreur PostgREST indiquant un JWT refusé (expiré, révoqué, invalide). */
export function isJwtRejection(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false;
  const code = error.code ?? "";
  return code === "PGRST301" || code === "PGRST303" || /jwt/i.test(error.message ?? "");
}

export async function verifyBearer(
  request: Request,
  {
    createClientForToken = createUserTokenClient,
    now = Date.now,
  }: {
    createClientForToken?: (token: string) => UserTokenClient | null;
    now?: () => number;
  } = {},
): Promise<BearerVerification> {
  const token = readBearerToken(request);
  if (!token) return { ok: false, error: "unauthenticated" };
  const rejected = (): BearerVerification => ({
    ok: false,
    error: expiredUnverified(token, now()) ? "session_expired" : "unauthenticated",
  });

  const supabase = createClientForToken(token);
  if (!supabase) return { ok: false, error: "unavailable" };

  let claims: Record<string, unknown>;
  try {
    const { data, error } = await supabase.auth.getClaims(token);
    if (error || !data?.claims) return rejected();
    claims = data.claims as Record<string, unknown>;
  } catch {
    return rejected();
  }
  if (typeof claims.sub !== "string" || claims.role !== "authenticated") return rejected();
  const exp = typeof claims.exp === "number" ? claims.exp : null;
  if (exp !== null && exp * 1000 <= now()) return { ok: false, error: "session_expired" };

  return {
    ok: true,
    token,
    supabase,
    claims: {
      sub: claims.sub,
      aal: typeof claims.aal === "string" ? claims.aal : null,
      iat: typeof claims.iat === "number" ? claims.iat : null,
      exp,
    },
  };
}
