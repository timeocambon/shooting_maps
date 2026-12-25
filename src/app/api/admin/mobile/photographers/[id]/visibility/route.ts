import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  setPhotographerVisibility,
  VISIBILITY_STATES,
  type VisibilityFailure,
} from "@/features/photographers/server/photographer-visibility";

export const runtime = "nodejs";

/**
 * Corps strict : état visé (published ou hidden) et version lue par
 * l'application (updated_at du détail), comparée à l'état réel au moment de
 * l'écriture.
 */
const bodySchema = z
  .object({
    state: z.enum(VISIBILITY_STATES),
    expectedVersion: z.iso.datetime({ offset: true }),
  })
  .strict();

const FAILURES: Record<VisibilityFailure, { status: number; message: string }> = {
  invalid_request: { status: 400, message: "Requête invalide." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Fiche introuvable." },
  change_failed: { status: 503, message: "Le changement n’a pas pu être enregistré. Réessaie." },
};

function failure(reason: VisibilityFailure) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

/**
 * Masquage (published → hidden) ou remise en ligne (hidden → published)
 * d'une fiche, avec la session du modérateur (rôle et MFA vérifiés à chaque
 * requête). Relance identique : succès sans nouvelle trace. Fiche modifiée
 * depuis la lecture, ou plus publiée ni masquée : 409 avec l'état réel.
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

  const result = await setPhotographerVisibility(
    access.supabase,
    id.data,
    body.data.state,
    body.data.expectedVersion,
  );
  if (!result.ok) return failure(result.reason);

  if (result.outcome === "conflict" || result.outcome === "invalid_transition") {
    return mobileAdminJson(
      {
        ok: false,
        error: "already_reviewed",
        reason: result.outcome,
        message: "Cette fiche a été modifiée depuis son affichage.",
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
    version: result.version,
  });
}
