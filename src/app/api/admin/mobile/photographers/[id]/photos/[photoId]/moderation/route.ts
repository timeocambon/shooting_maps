import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  moderatePhotographerPhoto,
  PHOTO_MODERATION_STATES,
  type PhotoModerationFailure,
} from "@/features/photographers/server/photo-moderation";

export const runtime = "nodejs";

/**
 * Corps strict : statut visé (approved ou hidden) et version de modération
 * lue dans le détail, comparée à l'état réel au moment de l'écriture.
 */
const bodySchema = z
  .object({
    state: z.enum(PHOTO_MODERATION_STATES),
    expectedVersion: z.number().int().min(0).max(Number.MAX_SAFE_INTEGER),
  })
  .strict();

const FAILURES: Record<PhotoModerationFailure, { status: number; message: string }> = {
  invalid_request: { status: 400, message: "Requête invalide." },
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Photo introuvable dans cette fiche." },
  change_failed: { status: 503, message: "Le changement n’a pas pu être enregistré. Réessaie." },
};

function failure(reason: PhotoModerationFailure) {
  const { status, message } = FAILURES[reason];
  return mobileAdminJson({ ok: false, error: reason, message }, status);
}

/**
 * Approbation, masquage ou réaffichage d'une photo du portfolio, avec la
 * session du modérateur (rôle et MFA vérifiés à chaque requête). La photo
 * doit appartenir à la fiche de la route. Relance identique : succès sans
 * nouvelle trace. Photo modifiée depuis la lecture : 409 avec l'état réel.
 */
export async function POST(
  request: Request,
  { params }: { params: Promise<{ id: string; photoId: string }> },
) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);

  const { id: rawId, photoId: rawPhotoId } = await params;
  const id = z.uuid().safeParse(rawId);
  const photoId = z.uuid().safeParse(rawPhotoId);
  if (!id.success || !photoId.success) return failure("not_found");

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return failure("invalid_request");
  }
  const body = bodySchema.safeParse(raw);
  if (!body.success) return failure("invalid_request");

  const result = await moderatePhotographerPhoto(
    access.supabase,
    id.data,
    photoId.data,
    body.data.state,
    body.data.expectedVersion,
  );
  if (!result.ok) return failure(result.reason);

  if (result.outcome === "conflict") {
    return mobileAdminJson(
      {
        ok: false,
        error: "already_reviewed",
        message: "Cette photo a été modifiée depuis son affichage.",
        state: result.state,
      },
      409,
    );
  }
  return mobileAdminJson({
    ok: true,
    photographerId: id.data,
    photoId: photoId.data,
    outcome: result.outcome,
    state: result.state,
    version: result.version,
  });
}
