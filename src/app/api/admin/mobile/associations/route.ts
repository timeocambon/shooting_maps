import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  AssociationAdminError,
  associationFailure,
  getAssociationQueueCounts,
  listAssociationRequests,
  REQUEST_FILTERS,
} from "@/features/admin/mobile/mobile-association-dto";

export const runtime = "nodejs";

/**
 * Demandes d'accès association : « pending » (par défaut, plus anciennes
 * d'abord) ou « decided ». Renvoie aussi les compteurs des deux files
 * (demandes et événements à valider) pour l'onglet Compte.
 */
export async function GET(request: Request) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const params = new URL(request.url).searchParams;
  const filter = z.enum(REQUEST_FILTERS).safeParse(params.get("state") ?? "pending");
  if (!filter.success) {
    const failure = associationFailure("invalid_request");
    return mobileAdminJson(failure.body, failure.status);
  }

  try {
    const [items, counts] = await Promise.all([
      listAssociationRequests(access.supabase, filter.data),
      getAssociationQueueCounts(access.supabase),
    ]);
    return mobileAdminJson({ ok: true, items, ...counts });
  } catch (error) {
    if (error instanceof AssociationAdminError && error.reason === "forbidden") {
      return mobileAdminDenied("forbidden");
    }
    return mobileAdminDenied("unavailable");
  }
}
