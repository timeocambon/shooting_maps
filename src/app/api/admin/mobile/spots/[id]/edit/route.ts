import { revalidatePath } from "next/cache";
import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  fieldErrors,
  revalidateSpotPages,
  spotEditSchema,
  splitWarnings,
} from "@/features/admin/mobile/mobile-spot-form";

export const runtime = "nodejs";

const SQL_FIELDS: Record<string, string> = {
  invalid_coordinates: "latitude",
  invalid_categories: "categories",
  invalid_best_times: "bestTimes",
  invalid_warnings: "warnings",
  invalid_address: "address",
  sensitive_precision: "displayPrecision",
  invalid_content: "form",
};

/**
 * Modifier un spot (champs et contrôles du site). Version comparée sous
 * verrou : si le spot a changé ailleurs, rien n'est écrit (409) et
 * l'application demande de relire avant d'écraser. Un emplacement sensible
 * ne passe jamais en position exacte (contrôle ici et en base).
 */
export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return mobileAdminJson({ ok: false, error: "not_found" }, 404);

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return mobileAdminJson({ ok: false, error: "invalid_request" }, 400);
  }
  const body = spotEditSchema.safeParse(raw);
  if (!body.success) {
    return mobileAdminJson({ ok: false, error: "validation", fields: fieldErrors(body.error) }, 400);
  }
  const value = body.data;

  let row: { outcome: string; current_version: string; spot_slug: string } | undefined;
  try {
    const { data, error } = await access.supabase.rpc("admin_update_spot_checked", {
      p_spot_id: id.data,
      p_expected_updated_at: value.expectedVersion,
      p_name: value.name,
      p_address: value.address,
      p_latitude: value.latitude,
      p_longitude: value.longitude,
      p_municipality: value.municipality,
      p_postal_code: value.postalCode,
      p_short_description: value.shortDescription,
      p_category_slugs: value.categories,
      p_best_times: value.bestTimes,
      p_light_orientation: value.lightOrientation,
      p_access_level: value.accessLevel,
      p_parking: value.parking,
      p_walking_approach: value.walkingApproach,
      p_surface_type: value.surfaceType,
      p_attendance: value.attendance,
      p_location_status: value.locationStatus,
      p_display_precision: value.displayPrecision,
      p_warnings: splitWarnings(value.warnings),
      p_mark_verified: value.markVerified,
    });
    if (error) {
      const message = error.message;
      if (message.toLowerCase().includes("forbidden")) {
        return mobileAdminJson({ ok: false, error: "forbidden" }, 403);
      }
      if (message.includes("spot_not_found")) return mobileAdminJson({ ok: false, error: "not_found" }, 404);
      const code = Object.keys(SQL_FIELDS).find((key) => message.includes(key));
      if (code) {
        const field = SQL_FIELDS[code];
        const text =
          code === "sensitive_precision"
            ? "Un spot sensible ne peut pas être affiché en position exacte."
            : "Valeur refusée par le serveur.";
        return mobileAdminJson({ ok: false, error: "validation", fields: { [field]: text } }, 400);
      }
      return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
    }
    row = data?.[0];
  } catch {
    return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  }
  if (!row) return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  if (row.outcome === "conflict") {
    return mobileAdminJson(
      { ok: false, error: "conflict", message: "Ce spot a été modifié ailleurs depuis son ouverture.", version: row.current_version },
      409,
    );
  }
  revalidateSpotPages(revalidatePath, row.spot_slug, id.data);
  return mobileAdminJson({ ok: true, spotId: id.data, slug: row.spot_slug, version: row.current_version });
}
