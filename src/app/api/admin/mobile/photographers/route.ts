import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  getMobilePhotographerQueue,
  MOBILE_PHOTOGRAPHER_FILTERS,
  type MobilePhotographerFilter,
} from "@/features/admin/mobile/mobile-photographer-dto";

export const runtime = "nodejs";

/** Curseur strict (date ISO et UUID) : jamais de valeur libre dans le filtre. */
const cursorSchema = z.object({
  after: z.iso.datetime({ offset: true }),
  afterId: z.uuid(),
});

const filterSchema = z.enum(MOBILE_PHOTOGRAPHER_FILTERS);

/**
 * Fiches photographes d'un statut (`state` : pending par défaut, published
 * ou hidden), lecture seule, paginée, par ordre d'arrivée. Ni e-mail de
 * contact, ni propriétaire, ni note interne.
 */
export async function GET(request: Request) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const params = new URL(request.url).searchParams;
  let filter: MobilePhotographerFilter = "pending";
  if (params.has("state")) {
    const parsed = filterSchema.safeParse(params.get("state"));
    if (!parsed.success) {
      return mobileAdminJson(
        { ok: false, error: "invalid_request", message: "Requête invalide." },
        400,
      );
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
      return mobileAdminJson(
        { ok: false, error: "invalid_request", message: "Requête invalide." },
        400,
      );
    }
    cursor = { createdAt: parsed.data.after, id: parsed.data.afterId };
  }

  try {
    const page = await getMobilePhotographerQueue(access.supabase, cursor, filter);
    return mobileAdminJson({ ok: true, ...page });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}
