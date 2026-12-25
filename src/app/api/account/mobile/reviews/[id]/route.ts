import { revalidatePath } from "next/cache";
import { z } from "zod";
import { verifyBearer } from "@/lib/supabase/bearer-auth";

export const runtime = "nodejs";

const HEADERS = { "Cache-Control": "no-store, private", Vary: "Authorization" } as const;

const ERRORS = {
  unauthenticated: { status: 401, message: "Connexion requise." },
  session_expired: { status: 401, message: "Session expirée. Reconnecte-toi." },
  not_configured: { status: 503, message: "Service momentanément indisponible." },
  service: { status: 503, message: "Le retrait n’a pas pu être traité. Vérifie l’état de l’avis." },
} as const;

function fail(error: keyof typeof ERRORS) {
  const { status, message } = ERRORS[error];
  return Response.json({ ok: false, error, message }, { status, headers: HEADERS });
}

/** Réponse neutre : avis introuvable, d'un autre compte ou déjà retiré. */
function unavailable() {
  return Response.json({ ok: true, result: "unavailable" }, { status: 200, headers: HEADERS });
}

/**
 * Retrait définitif d'un de ses avis (« Mes avis » de l'application).
 * Compte déterminé par le jeton vérifié ; session normale et propriété
 * vérifiées par `delete_my_photographer_review`, sous le même verrou de
 * ligne que la modération. Les pages publiques du photographe (liste, note
 * moyenne, nombre d'avis) sont actualisées après un retrait.
 */
export async function DELETE(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const verified = await verifyBearer(request);
  if (!verified.ok) {
    return fail(verified.error === "unavailable" ? "not_configured" : verified.error);
  }

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return unavailable();

  let row: Record<string, unknown> | null = null;
  try {
    const { data, error } = await verified.supabase.rpc("delete_my_photographer_review", {
      p_review_id: id.data,
    });
    if (error) {
      return fail(/not_authenticated/.test(error.message ?? "") ? "session_expired" : "service");
    }
    row = Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;
  } catch {
    return fail("service");
  }

  if (row?.outcome !== "deleted") return unavailable();

  // Liste, moyenne et nombre d'avis recalculés au prochain chargement.
  try {
    revalidatePath("/photographes", "layout");
    if (typeof row.photographer_slug === "string" && row.photographer_slug) {
      revalidatePath(`/photographes/${row.photographer_slug}`);
    }
    revalidatePath("/");
    revalidatePath("/admin/avis");
  } catch {
    // Hors contexte Next (tests).
  }

  return Response.json(
    { ok: true, result: "deleted", wasPublic: row.was_public === true },
    { status: 200, headers: HEADERS },
  );
}
