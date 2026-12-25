import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  getMobileReviewQueue,
  MOBILE_REVIEW_FILTERS,
  type MobileReviewFilter,
} from "@/features/admin/mobile/mobile-review-dto";

export const runtime = "nodejs";

/** Curseur strict (date ISO et UUID) : jamais de valeur libre dans le filtre. */
const cursorSchema = z.object({
  after: z.iso.datetime({ offset: true }),
  afterId: z.uuid(),
});

/**
 * Avis photographes en attente (lecture seule, paginée), les plus anciens
 * d'abord. Champs réduits : ni e-mail, ni compte, ni clé de soumission.
 */
export async function GET(request: Request) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const params = new URL(request.url).searchParams;
  let filter: MobileReviewFilter = "pending";
  if (params.has("state")) {
    const parsed = z.enum(MOBILE_REVIEW_FILTERS).safeParse(params.get("state"));
    if (!parsed.success) {
      return mobileAdminJson({ ok: false, error: "invalid_request", message: "Requête invalide." }, 400);
    }
    filter = parsed.data;
  }
  let cursor: { createdAt: string; id: string } | null = null;
  if (params.has("after") || params.has("afterId")) {
    const parsed = cursorSchema.safeParse({
      after: params.get("after"),
      afterId: params.get("afterId"),
    });
    if (!parsed.success) {
      return mobileAdminJson({ ok: false, error: "invalid_request", message: "Requête invalide." }, 400);
    }
    cursor = { createdAt: parsed.data.after, id: parsed.data.afterId };
  }

  try {
    const page = await getMobileReviewQueue(access.supabase, cursor, filter);
    return mobileAdminJson({ ok: true, ...page });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}
