import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  AssociationAdminError,
  associationFailure,
  decideAdminEvent,
  EVENT_DECISIONS,
} from "@/features/admin/mobile/mobile-association-dto";

export const runtime = "nodejs";

const bodySchema = z
  .object({
    decision: z.enum(EVENT_DECISIONS),
    version: z.number().int().positive(),
    reason: z.string().trim().max(500).nullable().optional(),
  })
  .strict();

/**
 * Publication, refus motivé ou retrait motivé d'un événement. La version lue
 * est comparée sous verrou : si l'organisateur a modifié l'événement
 * entre-temps, rien n'est décidé (409 « conflict »).
 */
export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "write");
  if (!access.ok) return mobileAdminDenied(access.error);

  const id = z.uuid().safeParse((await params).id);
  if (!id.success) {
    const failure = associationFailure("not_found");
    return mobileAdminJson(failure.body, failure.status);
  }
  let raw: unknown;
  try {
    raw = await request.json();
  } catch {
    raw = null;
  }
  const body = bodySchema.safeParse(raw);
  if (!body.success) {
    const failure = associationFailure("invalid_request");
    return mobileAdminJson(failure.body, failure.status);
  }

  try {
    const result = await decideAdminEvent(
      access.supabase,
      id.data,
      body.data.decision,
      body.data.version,
      body.data.reason || null,
    );
    if (result.outcome === "conflict") {
      return mobileAdminJson(
        {
          ok: false,
          error: "conflict",
          message: "L’événement a été modifié entre-temps. Relis-le avant de décider.",
          state: result.state,
          version: result.version,
        },
        409,
      );
    }
    if (result.outcome === "invalid_state") {
      return mobileAdminJson(
        { ok: false, error: "already_reviewed", message: "Cet événement a déjà été traité.", state: result.state },
        409,
      );
    }
    return mobileAdminJson({ ok: true, eventId: id.data, ...result });
  } catch (error) {
    const reason = error instanceof AssociationAdminError ? error.reason : "decision_failed";
    if (reason === "forbidden") return mobileAdminDenied("forbidden");
    const failure = associationFailure(reason);
    return mobileAdminJson(failure.body, failure.status);
  }
}
