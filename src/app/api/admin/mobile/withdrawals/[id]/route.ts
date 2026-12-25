import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import { getMobileWithdrawal } from "@/features/admin/mobile/mobile-withdrawal-dto";

export const runtime = "nodejs";

/** Détail d'une demande de retrait (état à jour, photos du spot concerné). */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return notFound();
  try {
    const withdrawal = await getMobileWithdrawal(access.supabase, id.data);
    if (!withdrawal) return notFound();
    return mobileAdminJson({ ok: true, withdrawal });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}

function notFound() {
  return mobileAdminJson({ ok: false, error: "not_found", message: "Demande introuvable." }, 404);
}
