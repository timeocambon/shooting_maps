import { revalidatePath } from "next/cache";
import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";

export const runtime = "nodejs";

/** Corps strict : état visé, note obligatoire (règle du site) et version lue. */
const bodySchema = z
  .object({
    state: z.enum(["published", "hidden"]),
    note: z.string().trim().min(3).max(1000),
    expectedVersion: z.iso.datetime({ offset: true }),
  })
  .strict();

const FAILURES = {
  invalid_request: { status: 400, message: "Requête invalide." },
  note_required: { status: 400, message: "Indique un motif de 3 à 1 000 caractères." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Spot introuvable." },
  change_failed: { status: 503, message: "Le changement n’a pas pu être enregistré. Réessaie." },
} as const;

function failure(reason: keyof typeof FAILURES) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

function mapError(message: string): keyof typeof FAILURES {
  if (message.toLowerCase().includes("forbidden")) return "forbidden";
  if (message.includes("spot_not_found")) return "not_found";
  if (message.includes("note_required")) return "note_required";
  if (message.includes("invalid_state") || message.includes("invalid_version")) return "invalid_request";
  return "change_failed";
}

/**
 * Masquer ou republier un spot (règles et journal du site), avec la session
 * du modérateur (rôle et MFA vérifiés à chaque requête). Version comparée
 * sous verrou : écran périmé → 409 avec l'état réel ; relance identique →
 * succès sans seconde trace. Après un changement, l'accueil, la carte et la
 * fiche publique sont actualisés comme sur le site.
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
  if (!body.success) {
    const noteIssue = body.error.issues.some((issue) => issue.path[0] === "note");
    return failure(noteIssue ? "note_required" : "invalid_request");
  }

  let row: Record<string, unknown> | null = null;
  try {
    const { data, error } = await access.supabase.rpc("admin_set_spot_visibility", {
      p_spot_id: id.data,
      p_state: body.data.state,
      p_note: body.data.note,
      p_expected_updated_at: body.data.expectedVersion,
    });
    if (error) return failure(mapError(error.message));
    row = Array.isArray(data) ? ((data[0] as Record<string, unknown> | undefined) ?? null) : null;
  } catch {
    return failure("change_failed");
  }

  const outcome = row?.outcome;
  const state = row?.current_state;
  const version = row?.current_version;
  if (typeof outcome !== "string" || typeof state !== "string" || typeof version !== "string") {
    return failure("change_failed");
  }
  if (outcome === "conflict" || outcome === "invalid_transition") {
    return mobileAdminJson(
      { ok: false, error: "already_reviewed", reason: outcome, message: "Ce spot a été modifié depuis son affichage.", state },
      409,
    );
  }
  if (outcome !== "changed" && outcome !== "already_applied") return failure("change_failed");

  if (outcome === "changed") {
    try {
      revalidatePath("/");
      if (typeof row?.spot_slug === "string" && row.spot_slug) revalidatePath(`/spots/${row.spot_slug}`);
      revalidatePath("/admin");
      revalidatePath("/admin/spots");
      revalidatePath(`/admin/spots/${id.data}`);
    } catch {
      // Hors contexte Next (tests).
    }
  }
  return mobileAdminJson({ ok: true, spotId: id.data, outcome, state, version });
}
