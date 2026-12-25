import "server-only";

import { z } from "zod";
import type { MobileAdminClient } from "@/features/admin/mobile/mobile-admin-auth";
import { spotCategories } from "@/features/spots/domain/spot";

/**
 * Formulaires de spot de l'administration mobile : mêmes champs et mêmes
 * limites que les actions du site (`updateSpotAction`, `createSpotAction`),
 * plus une règle commune : un emplacement sensible n'est jamais affiché en
 * position exacte. Les erreurs sont renvoyées champ par champ pour que
 * l'application garde la saisie et indique quoi corriger.
 */
export const SPOT_BEST_TIMES = ["morning", "day", "golden_hour", "sunset", "night"] as const;

const addressSchema = z
  .string()
  .trim()
  .max(240)
  .refine((value) => value.length === 0 || value.length >= 5, "Adresse trop courte");

const common = {
  name: z.string().trim().min(3).max(120),
  address: addressSchema,
  municipality: z.string().trim().min(2).max(120),
  postalCode: z.string().trim().regex(/^\d{5}$/),
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
  shortDescription: z.string().trim().min(20).max(500),
  accessLevel: z.enum(["easy", "intermediate", "difficult"]),
  surfaceType: z.enum(["asphalt", "gravel", "earth", "mixed"]),
  attendance: z.enum(["quiet", "variable", "busy"]),
  locationStatus: z.enum(["public", "private_with_permission", "to_confirm", "sensitive"]),
  parking: z.string().trim().min(3).max(500),
  walkingApproach: z.string().trim().min(3).max(500),
};

const noExactWhenSensitive = (value: { locationStatus: string; displayPrecision: string }) =>
  !(value.locationStatus === "sensitive" && value.displayPrecision === "exact");
const SENSITIVE_ISSUE = {
  message: "Un emplacement sensible ne peut pas être affiché en position exacte.",
  path: ["displayPrecision"],
};

export const spotEditSchema = z
  .object({
    ...common,
    categories: z.array(z.enum(spotCategories)).min(1).max(3),
    bestTimes: z.array(z.enum(SPOT_BEST_TIMES)).min(1).max(3),
    lightOrientation: z.string().trim().max(500),
    displayPrecision: z.enum(["exact", "approximate", "hidden"]),
    warnings: z.string().max(4000),
    markVerified: z.boolean(),
    expectedVersion: z.iso.datetime({ offset: true }),
  })
  .strict()
  .refine(noExactWhenSensitive, SENSITIVE_ISSUE);

export const spotCreateSchema = z
  .object({
    ...common,
    category: z.enum(spotCategories),
    bestTime: z.enum(SPOT_BEST_TIMES),
    displayPrecision: z.enum(["exact", "approximate"]),
    warnings: z.string().max(2000),
    requestKey: z.uuid(),
  })
  .strict()
  .refine(noExactWhenSensitive, SENSITIVE_ISSUE);

/** Erreurs par champ (premier message de chaque champ). */
export function fieldErrors(error: z.ZodError): Record<string, string> {
  const fields: Record<string, string> = {};
  for (const issue of error.issues) {
    const key = String(issue.path[0] ?? "form");
    if (!fields[key]) fields[key] = issue.message;
  }
  return fields;
}

/** Avertissements : une ligne par avertissement, comme sur le site. */
export function splitWarnings(value: string): string[] {
  return value
    .split("\n")
    .map((warning) => warning.trim())
    .filter(Boolean);
}

/** Slug identique à celui du site. */
export function slugifySpotName(value: string): string {
  return value
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/(^-|-$)/g, "")
    .slice(0, 90);
}

export type MobileSpotForm = {
  id: string;
  slug: string;
  name: string;
  address: string;
  latitude: number;
  longitude: number;
  municipality: string;
  postalCode: string;
  shortDescription: string;
  categories: string[];
  bestTimes: string[];
  lightOrientation: string;
  accessLevel: string;
  surfaceType: string;
  attendance: string;
  locationStatus: string;
  displayPrecision: string;
  parking: string;
  walkingApproach: string;
  warnings: string;
  state: string;
  version: string;
  lastVerifiedAt: string;
};

/** Valeurs à préremplir (fonction du site `admin_get_spot` + adresse). */
export async function getMobileSpotForm(
  supabase: MobileAdminClient,
  id: string,
): Promise<MobileSpotForm | null> {
  const [{ data, error }, { data: addressRow, error: addressError }] = await Promise.all([
    supabase.rpc("admin_get_spot", { p_spot_id: id }),
    supabase.from("spots").select("address").eq("id", id).maybeSingle(),
  ]);
  if (error) throw error;
  if (addressError) throw addressError;
  const row = data?.[0];
  if (!row) return null;
  return {
    id: row.id,
    slug: row.slug,
    name: row.name,
    address: addressRow?.address ?? "",
    latitude: Number(row.latitude),
    longitude: Number(row.longitude),
    municipality: row.municipality,
    postalCode: row.postal_code,
    shortDescription: row.short_description,
    categories: row.categories,
    bestTimes: row.best_times,
    lightOrientation: row.light_orientation ?? "",
    accessLevel: row.access_level,
    surfaceType: row.surface_type,
    attendance: row.attendance,
    locationStatus: row.location_status,
    displayPrecision: row.display_precision,
    parking: row.parking,
    walkingApproach: row.walking_approach,
    warnings: (row.warnings ?? []).join("\n"),
    state: row.publication_state,
    version: row.updated_at,
    lastVerifiedAt: row.last_verified_at,
  };
}

export function revalidateSpotPages(revalidate: (path: string) => void, slug: string | null, id?: string) {
  try {
    revalidate("/");
    if (slug) revalidate(`/spots/${slug}`);
    revalidate("/admin");
    revalidate("/admin/spots");
    if (id) revalidate(`/admin/spots/${id}`);
  } catch {
    // Hors contexte Next (tests).
  }
}
