import { revalidatePath } from "next/cache";
import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";

export const runtime = "nodejs";

/** Mêmes règles que l'action du site (`reviewWithdrawalRequestAction`). */
const bodySchema = z
  .object({
    nextState: z.enum(["in_review", "resolved", "dismissed"]),
    decision: z.string().trim().max(1000).default(""),
    internalNote: z.string().trim().max(2000).default(""),
    hideSpot: z.boolean().default(false),
    hidePhotoId: z.uuid().nullable().default(null),
  })
  .strict()
  .superRefine((value, context) => {
    if (value.nextState !== "in_review" && value.decision.length < 3) {
      context.addIssue({ code: "custom", path: ["decision"], message: "decision_required" });
    }
  });

const FAILURES = {
  invalid_request: { status: 400, message: "Requête invalide." },
  decision_required: { status: 400, message: "Indique la décision (3 caractères au moins)." },
  invalid_note: { status: 400, message: "La note interne est limitée à 2 000 caractères." },
  photo_not_found: { status: 400, message: "Cette photo n’appartient plus au spot." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Demande introuvable." },
  decision_failed: { status: 503, message: "La décision n’a pas pu être enregistrée. Réessaie." },
} as const;

function failure(reason: keyof typeof FAILURES) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

/**
 * Prise en charge, résolution ou classement d'une demande de retrait
 * (`admin_review_withdrawal_request` : verrou, motif, masquage éventuel du
 * spot ou d'une photo, journal), avec la session du modérateur. Relance
 * identique (demande déjà dans l'état visé) : succès sans nouvelle trace.
 * Demande déjà close autrement : 409 avec l'état réel, rien n'est écrasé.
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
    const decisionIssue = body.error.issues.some((issue) => issue.path[0] === "decision");
    return failure(decisionIssue ? "decision_required" : "invalid_request");
  }

  const supabase = access.supabase;
  const read = async () => {
    const { data, error } = await supabase
      .from("withdrawal_requests")
      .select("state, spots(slug)")
      .eq("id", id.data)
      .maybeSingle();
    if (error) throw error;
    if (!data) return null;
    const spot = Array.isArray(data.spots) ? data.spots[0] : data.spots;
    return { state: data.state as string, spotSlug: (spot as { slug?: string } | null)?.slug ?? null };
  };
  const settled = (state: string) =>
    state === body.data.nextState
      ? mobileAdminJson({ ok: true, requestId: id.data, outcome: "already_applied", state })
      : mobileAdminJson(
          { ok: false, error: "already_reviewed", message: "Cette demande a déjà été traitée.", state },
          409,
        );

  let before;
  try {
    before = await read();
  } catch {
    return failure("decision_failed");
  }
  if (!before) return failure("not_found");
  // Relance d'une prise en charge, ou demande déjà close : aucune écriture.
  if (before.state === "resolved" || before.state === "dismissed") return settled(before.state);
  if (before.state === "in_review" && body.data.nextState === "in_review") return settled("in_review");

  const { error } = await supabase.rpc("admin_review_withdrawal_request", {
    p_request_id: id.data,
    p_next_state: body.data.nextState,
    p_decision: body.data.decision,
    p_internal_note: body.data.internalNote,
    p_hide_spot: body.data.hideSpot,
    p_hide_photo_id: body.data.hidePhotoId ?? undefined,
  });
  if (error) {
    const message = error.message ?? "";
    if (message.includes("request_already_reviewed")) {
      try {
        const after = await read();
        return after ? settled(after.state) : failure("not_found");
      } catch {
        return failure("decision_failed");
      }
    }
    if (message.toLowerCase().includes("forbidden")) return failure("forbidden");
    if (message.includes("request_not_found")) return failure("not_found");
    if (message.includes("decision_required")) return failure("decision_required");
    if (message.includes("invalid_note")) return failure("invalid_note");
    if (message.includes("photo_not_found")) return failure("photo_not_found");
    return failure("decision_failed");
  }

  // Mêmes pages que l'action du site, plus la fiche publique du spot.
  try {
    revalidatePath("/");
    revalidatePath("/admin");
    revalidatePath("/admin/retraits");
    revalidatePath("/admin/spots");
    if (before.spotSlug) revalidatePath(`/spots/${before.spotSlug}`);
  } catch {
    // Hors contexte Next (tests).
  }
  return mobileAdminJson({
    ok: true,
    requestId: id.data,
    outcome: "decided",
    state: body.data.nextState,
    spotHidden: body.data.hideSpot,
    photoHidden: body.data.hidePhotoId !== null,
  });
}
