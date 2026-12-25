import { revalidatePath } from "next/cache";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  fieldErrors,
  revalidateSpotPages,
  slugifySpotName,
  spotCreateSchema,
  splitWarnings,
} from "@/features/admin/mobile/mobile-spot-form";

export const runtime = "nodejs";

/**
 * Créer un spot directement (équivalent de « Nouveau spot » du site : mêmes
 * champs, mêmes contrôles, publié dès sa création). La clé de demande,
 * générée une fois par formulaire dans l'application, rend la création
 * rejouable : après une coupure, le même envoi renvoie le spot déjà créé.
 */
export async function POST(request: Request) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return mobileAdminJson({ ok: false, error: "invalid_request" }, 400);
  }
  const body = spotCreateSchema.safeParse(raw);
  if (!body.success) {
    return mobileAdminJson({ ok: false, error: "validation", fields: fieldErrors(body.error) }, 400);
  }
  const value = body.data;
  const slug = slugifySpotName(value.name);
  if (!slug) {
    return mobileAdminJson({ ok: false, error: "validation", fields: { name: "Nom invalide." } }, 400);
  }

  let row: { outcome: string; spot_id: string; spot_slug: string } | undefined;
  try {
    const { data, error } = await access.supabase.rpc("admin_create_spot_once", {
      p_request_key: value.requestKey,
      p_name: value.name,
      p_slug: slug,
      p_address: value.address,
      p_latitude: value.latitude,
      p_longitude: value.longitude,
      p_municipality: value.municipality,
      p_postal_code: value.postalCode,
      p_short_description: value.shortDescription,
      p_category_slug: value.category,
      p_best_time: value.bestTime,
      p_access_level: value.accessLevel,
      p_parking: value.parking,
      p_walking_approach: value.walkingApproach,
      p_surface_type: value.surfaceType,
      p_attendance: value.attendance,
      p_location_status: value.locationStatus,
      p_display_precision: value.displayPrecision,
      p_warnings: splitWarnings(value.warnings),
    });
    if (error) {
      const message = error.message;
      if (message.toLowerCase().includes("forbidden")) {
        return mobileAdminJson({ ok: false, error: "forbidden" }, 403);
      }
      if (message.includes("spots_slug_key")) {
        return mobileAdminJson(
          { ok: false, error: "validation", fields: { name: "Un spot porte déjà ce nom (même adresse web). Choisis un autre nom." } },
          400,
        );
      }
      if (message.includes("sensitive_precision")) {
        return mobileAdminJson(
          { ok: false, error: "validation", fields: { displayPrecision: "Un emplacement sensible ne peut pas être affiché en position exacte." } },
          400,
        );
      }
      if (message.includes("invalid_address")) {
        return mobileAdminJson({ ok: false, error: "validation", fields: { address: "Adresse refusée." } }, 400);
      }
      if (message.includes("request_key_conflict")) {
        return mobileAdminJson({ ok: false, error: "invalid_request" }, 400);
      }
      return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
    }
    row = data?.[0];
  } catch {
    return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  }
  if (!row) return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  if (row.outcome === "created") revalidateSpotPages(revalidatePath, row.spot_slug, row.spot_id);
  return mobileAdminJson({
    ok: true,
    outcome: row.outcome,
    spotId: row.spot_id,
    slug: row.spot_slug,
  });
}
