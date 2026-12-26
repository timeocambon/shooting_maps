import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  AssociationAdminError,
  associationFailure,
  EVENT_FILTERS,
  getAssociationQueueCounts,
  listAdminEvents,
} from "@/features/admin/mobile/mobile-association-dto";

export const runtime = "nodejs";

/**
 * Événements des associations : « pending » (à valider, par défaut),
 * « published » (en ligne et non terminés) ou « archive » (refusés,
 * annulés, retirés, terminés).
 */
export async function GET(request: Request) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const params = new URL(request.url).searchParams;
  const filter = z.enum(EVENT_FILTERS).safeParse(params.get("state") ?? "pending");
  if (!filter.success) {
    const failure = associationFailure("invalid_request");
    return mobileAdminJson(failure.body, failure.status);
  }

  try {
    const [items, counts] = await Promise.all([
      listAdminEvents(access.supabase, filter.data),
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
