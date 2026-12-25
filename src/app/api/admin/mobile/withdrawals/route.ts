import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import { getMobileWithdrawalQueue } from "@/features/admin/mobile/mobile-withdrawal-dto";

export const runtime = "nodejs";

/** Demandes de retrait ouvertes ou en cours, les plus anciennes d'abord. Lecture seule. */
export async function GET(request: Request) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);
  try {
    return mobileAdminJson({ ok: true, ...(await getMobileWithdrawalQueue(access.supabase)) });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}
