import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import { getMobileSpotForm } from "@/features/admin/mobile/mobile-spot-form";

export const runtime = "nodejs";

/**
 * Valeurs actuelles d'un spot pour le formulaire de modification (équipe de
 * modération, rôle et MFA vérifiés). Contient l'adresse et les coordonnées
 * exactes : réservé à l'administration, jamais mis en cache.
 */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return mobileAdminJson({ ok: false, error: "not_found" }, 404);
  try {
    const spot = await getMobileSpotForm(access.supabase, id.data);
    if (!spot) return mobileAdminJson({ ok: false, error: "not_found" }, 404);
    return mobileAdminJson({ ok: true, spot, canDelete: access.role === "administrator" });
  } catch {
    return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  }
}
