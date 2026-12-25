import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  decidePendingReview,
  REVIEW_DECISIONS,
  type ReviewDecisionFailure,
} from "@/features/photographers/server/review-decision";

export const runtime = "nodejs";

/** Corps strict : seule la décision est acceptée (publier ou refuser). */
const bodySchema = z.object({ decision: z.enum(REVIEW_DECISIONS) }).strict();

const FAILURES: Record<ReviewDecisionFailure, { status: number; message: string }> = {
  invalid_request: { status: 400, message: "Requête invalide." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Avis introuvable." },
  decision_failed: { status: 503, message: "La décision n’a pas pu être enregistrée. Réessaie." },
};

function failure(reason: ReviewDecisionFailure) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

/**
 * Publication ou refus d'un avis en attente, avec la session du modérateur
 * (rôle et MFA vérifiés à chaque requête). Avis déjà traité : 409 avec le
 * statut à jour ; même décision rejouée : succès sans nouvelle trace.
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

  const result = await decidePendingReview(access.supabase, id.data, body.data.decision);
  if (!result.ok) return failure(result.reason);
  if (result.outcome === "already_reviewed") {
    return mobileAdminJson(
      {
        ok: false,
        error: "already_reviewed",
        message: "Cet avis a déjà été traité.",
        state: result.state,
      },
      409,
    );
  }
  return mobileAdminJson({
    ok: true,
    reviewId: id.data,
    outcome: result.outcome,
    state: result.state,
  });
}
