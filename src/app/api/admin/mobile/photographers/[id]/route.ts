import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import { getMobilePhotographer } from "@/features/admin/mobile/mobile-photographer-dto";

export const runtime = "nodejs";

/** Détail d'une fiche (état à jour, portfolio dans l'ordre), sans donnée privée. */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return photographerNotFound();

  try {
    const photographer = await getMobilePhotographer(access.supabase, id.data);
    if (!photographer) return photographerNotFound();
    return mobileAdminJson({ ok: true, photographer });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}

function photographerNotFound() {
  return mobileAdminJson(
    { ok: false, error: "not_found", message: "Fiche introuvable." },
    404,
  );
}
