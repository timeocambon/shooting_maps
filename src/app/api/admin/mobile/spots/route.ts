import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  getMobileSpots,
  MOBILE_SPOT_FILTERS,
  type MobileSpotFilter,
} from "@/features/admin/mobile/mobile-spot-dto";

export const runtime = "nodejs";

const querySchema = z.object({
  state: z.enum(MOBILE_SPOT_FILTERS).default("published"),
  afterName: z.string().min(1).max(120).optional(),
  afterId: z.uuid().optional(),
});

/** Spots d'un statut (publiés par défaut), paginés par nom. Lecture seule. */
export async function GET(request: Request) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const params = new URL(request.url).searchParams;
  const parsed = querySchema.safeParse({
    state: params.get("state") ?? undefined,
    afterName: params.get("afterName") ?? undefined,
    afterId: params.get("afterId") ?? undefined,
  });
  if (!parsed.success || (parsed.data.afterName === undefined) !== (parsed.data.afterId === undefined)) {
    return mobileAdminJson({ ok: false, error: "invalid_request", message: "Requête invalide." }, 400);
  }
  const filter: MobileSpotFilter = parsed.data.state;
  const cursor =
    parsed.data.afterName && parsed.data.afterId
      ? { name: parsed.data.afterName, id: parsed.data.afterId }
      : null;

  try {
    const page = await getMobileSpots(access.supabase, filter, cursor);
    return mobileAdminJson({ ok: true, filter, ...page });
  } catch {
    return mobileAdminDenied("unavailable");
  }
}
