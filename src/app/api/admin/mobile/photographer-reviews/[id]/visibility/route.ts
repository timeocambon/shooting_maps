import { revalidatePath } from "next/cache";
import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";

export const runtime = "nodejs";

/** Corps strict : état visé (approved = réaffiché, hidden = masqué) et version lue. */
const bodySchema = z
  .object({
    state: z.enum(["approved", "hidden"]),
    expectedVersion: z.number().int().min(0).max(Number.MAX_SAFE_INTEGER),
  })
  .strict();

const FAILURES = {
  invalid_request: { status: 400, message: "Requête invalide." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Avis introuvable." },
  change_failed: { status: 503, message: "Le changement n’a pas pu être enregistré. Réessaie." },
} as const;

function failure(reason: keyof typeof FAILURES) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

function mapError(message: string): keyof typeof FAILURES {
  if (message.toLowerCase().includes("forbidden")) return "forbidden";
  if (message.includes("review_not_found")) return "not_found";
  if (message.includes("invalid_state") || message.includes("invalid_version")) return "invalid_request";
  return "change_failed";
}

/**
 * Masquage ou réaffichage d'un avis déjà publié (action réversible prévue par
 * le site), avec la session du modérateur (rôle et MFA vérifiés à chaque
 * requête). Version lue comparée sous verrou : écran périmé → 409 avec l'état
 * réel ; relance identique → succès sans seconde trace. Après un changement,
 * la fiche publique (liste, moyenne, nombre d'avis) est actualisée.
 */
export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return failure("not_found");

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return failure("invalid_request");
  }
  const body = bodySchema.safeParse(raw);
  if (!body.success) return failure("invalid_request");

  let row: Record<string, unknown> | null = null;
  try {
    const { data, error } = await access.supabase.rpc("admin_set_photographer_review_visibility", {
      p_review_id: id.data,
      p_state: body.data.state,
      p_expected_version: body.data.expectedVersion,
    });
    if (error) return failure(mapError(error.message));
    row = Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;
  } catch {
    return failure("change_failed");
  }

  const outcome = row?.outcome;
  const state = row?.current_state;
  const version = Number(row?.current_version);
  if (typeof outcome !== "string" || typeof state !== "string" || !Number.isSafeInteger(version)) {
    return failure("change_failed");
  }
  if (outcome === "conflict" || outcome === "invalid_transition") {
    return mobileAdminJson(
      { ok: false, error: "already_reviewed", reason: outcome, message: "Cet avis a été modifié depuis son affichage.", state },
      409,
    );
  }
  if (outcome !== "changed" && outcome !== "already_applied") return failure("change_failed");

  if (outcome === "changed") {
    try {
      revalidatePath("/photographes", "layout");
      if (typeof row?.photographer_slug === "string" && row.photographer_slug) {
        revalidatePath(`/photographes/${row.photographer_slug}`);
      }
      revalidatePath("/");
      revalidatePath("/admin/avis");
    } catch {
      // Hors contexte Next (tests).
    }
  }

  return mobileAdminJson({ ok: true, reviewId: id.data, outcome, state, version });
}
