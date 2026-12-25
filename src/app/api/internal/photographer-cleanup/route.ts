import { createHash, timingSafeEqual } from "node:crypto";
import { runCleanupBatch } from "@/features/photographers/server/photographer-cleanup";
import { getServerEnv } from "@/lib/server-env";
import {
  createSupabaseServiceRoleClient,
  isServiceRoleConfigured,
} from "@/lib/supabase/service-role-server";

export const runtime = "nodejs";
/** Un passage traite au plus BATCH_SIZE demandes ; marge pour le stockage. */
export const maxDuration = 60;

const BATCH_SIZE = 10;
const HEADERS = { "Cache-Control": "no-store, private" } as const;

/** Comparaison à durée constante (empreintes de même longueur). */
function sameSecret(received: string, expected: string): boolean {
  const left = createHash("sha256").update(received).digest();
  const right = createHash("sha256").update(expected).digest();
  return timingSafeEqual(left, right);
}

function authorized(request: Request): boolean {
  let secret: string | undefined;
  try {
    secret = getServerEnv().CRON_SECRET;
  } catch {
    return false;
  }
  // Secret absent : la route reste fermée.
  if (!secret) return false;
  const header = request.headers.get("authorization") ?? "";
  if (!header.startsWith("Bearer ")) return false;
  return sameSecret(header.slice("Bearer ".length), secret);
}

/**
 * Tâche planifiée (Vercel Cron, `vercel.json`) : reprise du nettoyage du
 * stockage des fiches photographes supprimées depuis l'application.
 * Protégée par `Authorization: Bearer <CRON_SECRET>`. Ne supprime jamais de
 * fiche, n'écrit jamais dans le journal de modération. Réponse et journaux :
 * compteurs globaux uniquement (aucun chemin, aucune donnée personnelle).
 */
export async function GET(request: Request) {
  if (!authorized(request)) {
    return Response.json({ ok: false }, { status: 401, headers: HEADERS });
  }
  if (!isServiceRoleConfigured()) {
    return Response.json({ ok: false, error: "not_configured" }, { status: 503, headers: HEADERS });
  }

  let client;
  try {
    client = createSupabaseServiceRoleClient();
  } catch {
    return Response.json({ ok: false, error: "not_configured" }, { status: 503, headers: HEADERS });
  }

  const result = await runCleanupBatch(client, BATCH_SIZE);
  if (!result.ok) {
    console.error("photographer-cleanup: lot indisponible");
    return Response.json({ ok: false, error: "unavailable" }, { status: 503, headers: HEADERS });
  }
  const { report } = result;
  if (report.claimed > 0) {
    console.info(
      `photographer-cleanup: ${report.claimed} pris, ${report.done} terminés, ${report.incomplete} à reprendre, ${report.stale} périmés, ${report.failed} en échec`,
    );
  }
  return Response.json({ ok: true, ...report }, { status: 200, headers: HEADERS });
}
