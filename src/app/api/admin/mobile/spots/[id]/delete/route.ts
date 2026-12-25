import { revalidatePath } from "next/cache";
import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
  type MobileAdminClient,
} from "@/features/admin/mobile/mobile-admin-auth";
import { revalidateSpotPages } from "@/features/admin/mobile/mobile-spot-form";

export const runtime = "nodejs";

/** Mot à saisir dans l'application, contrôlé ici aussi. */
const CONFIRMATION = "SUPPRIMER";

const bodySchema = z
  .object({
    confirmation: z.literal(CONFIRMATION),
    expectedVersion: z.iso.datetime({ offset: true }),
    requestKey: z.uuid(),
  })
  .strict();

const statusSchema = z.object({
  expectedVersion: z.iso.datetime({ offset: true }),
  requestKey: z.uuid(),
});

type Cleanup = "done" | "incomplete" | "pending";

/**
 * Supprime les fichiers restants des deux espaces de stockage (session du
 * modérateur, comme le site) et enregistre ce qui reste : la suppression du
 * spot est acquise, le nettoyage peut être repris sans la rejouer.
 */
async function cleanStorage(
  supabase: MobileAdminClient,
  requestKey: string,
  originals: string[],
  published: string[],
): Promise<Cleanup> {
  const remove = async (bucket: string, paths: string[]) => {
    if (!paths.length) return [] as string[];
    try {
      const { error } = await supabase.storage.from(bucket).remove(paths);
      return error ? paths : [];
    } catch {
      return paths;
    }
  };
  const remainingOriginals = await remove("spot-originals", originals);
  const remainingPublished = await remove("spot-published", published);
  try {
    const { data, error } = await supabase.rpc("admin_record_spot_deletion_cleanup", {
      p_request_key: requestKey,
      p_remaining_original: remainingOriginals,
      p_remaining_published: remainingPublished,
    });
    if (error || (data !== "done" && data !== "incomplete")) return "pending";
    return data;
  } catch {
    return "pending";
  }
}

function denyRole(role: string) {
  return role !== "administrator"
    ? mobileAdminJson(
        { ok: false, error: "forbidden", message: "Suppression définitive réservée aux administrateurs." },
        403,
      )
    : null;
}

/**
 * Supprimer définitivement un spot (règle du site : administrateurs
 * seulement), distinct du masquage. Version comparée sous verrou ; la clé de
 * demande rend l'envoi rejouable sans double suppression ni double trace.
 */
export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);
  const denied = denyRole(access.role);
  if (denied) return denied;
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return mobileAdminJson({ ok: false, error: "not_found" }, 404);

  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    return mobileAdminJson({ ok: false, error: "invalid_request" }, 400);
  }
  const body = bodySchema.safeParse(raw);
  if (!body.success) {
    const confirmationIssue = body.error.issues.some((issue) => issue.path[0] === "confirmation");
    return mobileAdminJson({ ok: false, error: confirmationIssue ? "invalid_confirmation" : "invalid_request" }, 400);
  }

  let row:
    | { outcome: string; replayed: boolean; spot_slug: string | null; original_paths: string[]; published_paths: string[]; cleanup_state: string | null }
    | undefined;
  try {
    const { data, error } = await access.supabase.rpc("admin_delete_spot_checked", {
      p_spot_id: id.data,
      p_expected_updated_at: body.data.expectedVersion,
      p_request_key: body.data.requestKey,
    });
    if (error) {
      if (error.message.toLowerCase().includes("forbidden")) {
        return mobileAdminJson({ ok: false, error: "forbidden" }, 403);
      }
      return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
    }
    row = data?.[0];
  } catch {
    return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  }
  if (!row) return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);

  if (row.outcome === "modified") {
    return mobileAdminJson(
      { ok: false, error: "conflict", message: "Ce spot a été modifié depuis son affichage : relis-le avant de le supprimer." },
      409,
    );
  }
  if (row.outcome === "deleted_by_other") {
    return mobileAdminJson({ ok: true, outcome: "deleted_by_other", cleanup: "unknown" });
  }
  if (row.outcome === "not_found") return mobileAdminJson({ ok: false, error: "not_found" }, 404);

  let cleanup: Cleanup = row.cleanup_state === "done" ? "done" : "pending";
  if (row.cleanup_state !== "done" && (row.original_paths.length || row.published_paths.length)) {
    cleanup = await cleanStorage(access.supabase, body.data.requestKey, row.original_paths, row.published_paths);
  } else if (row.cleanup_state === "pending") {
    cleanup = await cleanStorage(access.supabase, body.data.requestKey, [], []);
  }
  if (!row.replayed) revalidateSpotPages(revalidatePath, row.spot_slug, id.data);
  return mobileAdminJson({
    ok: true,
    outcome: "deleted",
    replayed: row.replayed,
    slug: row.spot_slug,
    cleanup,
  });
}

/**
 * Après une réponse perdue : relit le résultat de la demande sans jamais
 * supprimer ni nettoyer. « not_applied » = rien n'a été fait, le spot est intact.
 */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);
  const denied = denyRole(access.role);
  if (denied) return denied;
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return mobileAdminJson({ ok: false, error: "not_found" }, 404);
  const url = new URL(request.url);
  const query = statusSchema.safeParse({
    expectedVersion: url.searchParams.get("expectedVersion"),
    requestKey: url.searchParams.get("requestKey"),
  });
  if (!query.success) return mobileAdminJson({ ok: false, error: "invalid_request" }, 400);
  try {
    const { data, error } = await access.supabase.rpc("admin_spot_deletion_status", {
      p_spot_id: id.data,
      p_expected_updated_at: query.data.expectedVersion,
      p_request_key: query.data.requestKey,
    });
    if (error) return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
    const row = data?.[0];
    if (!row) return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
    // Lecture seule : un nettoyage à reprendre passe par un nouvel envoi
    // POST avec la même clé (la suppression n'est pas rejouée).
    return mobileAdminJson({ ok: true, result: row.result, cleanup: row.cleanup_state ?? "unknown" });
  } catch {
    return mobileAdminJson({ ok: false, error: "service_unavailable" }, 503);
  }
}
