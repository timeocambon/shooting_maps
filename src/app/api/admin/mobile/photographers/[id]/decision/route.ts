import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  decidePendingPhotographer,
  MAX_PHOTOGRAPHER_NOTE_LENGTH,
  PHOTOGRAPHER_DECISIONS,
  type PhotographerDecisionFailure,
} from "@/features/photographers/server/photographer-decision";

export const runtime = "nodejs";

/** Corps strict : décision et note interne facultative (2 000 caractères au plus, comme le site). */
const bodySchema = z
  .object({
    decision: z.enum(PHOTOGRAPHER_DECISIONS),
    internalNote: z.string().max(MAX_PHOTOGRAPHER_NOTE_LENGTH * 2).optional(),
  })
  .strict();

const FAILURES: Record<PhotographerDecisionFailure, { status: number; message: string }> = {
  invalid_request: { status: 400, message: "Requête invalide." },
  invalid_note: { status: 400, message: "La note interne dépasse 2 000 caractères." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Fiche introuvable." },
  decision_failed: { status: 503, message: "La décision n’a pas pu être enregistrée. Réessaie." },
};

function failure(reason: PhotographerDecisionFailure) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

/**
 * Publication ou refus d'une fiche en attente, avec la session du
 * modérateur (rôle et MFA vérifiés à chaque requête). Fiche déjà traitée :
 * 409 avec l'état réel ; même décision rejouée : succès sans nouvelle trace.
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

  const result = await decidePendingPhotographer(
    access.supabase,
    id.data,
    body.data.decision,
    body.data.internalNote ?? "",
  );
  if (!result.ok) return failure(result.reason);
  if (result.outcome === "already_reviewed") {
    return mobileAdminJson(
      {
        ok: false,
        error: "already_reviewed",
        message: "Cette fiche a déjà été traitée.",
        state: result.state,
      },
      409,
    );
  }
  return mobileAdminJson({
    ok: true,
    photographerId: id.data,
    outcome: result.outcome,
    state: result.state,
  });
}
