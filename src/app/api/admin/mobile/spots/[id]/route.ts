import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import { getMobileSpot } from "@/features/admin/mobile/mobile-spot-dto";

export const runtime = "nodejs";

/** Détail d'un spot (état à jour, version), sans coordonnées. */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return notFound();
  try {
    const spot = await getMobileSpot(access.supabase, id.data);
    if (!spot) return notFound();
    return mobileAdminJson({ ok: true, spot });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}

function notFound() {
  return mobileAdminJson({ ok: false, error: "not_found", message: "Spot introuvable." }, 404);
}
