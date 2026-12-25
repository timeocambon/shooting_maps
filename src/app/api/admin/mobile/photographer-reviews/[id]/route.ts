import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import { getMobileReview } from "@/features/admin/mobile/mobile-review-dto";

export const runtime = "nodejs";

/** Détail d'un avis (commentaire complet et statut à jour), sans donnée de l'auteur. */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return reviewNotFound();

  try {
    const review = await getMobileReview(access.supabase, id.data);
    if (!review) return reviewNotFound();
    return mobileAdminJson({ ok: true, review });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}

function reviewNotFound() {
  return mobileAdminJson({ ok: false, error: "not_found", message: "Avis introuvable." }, 404);
}
