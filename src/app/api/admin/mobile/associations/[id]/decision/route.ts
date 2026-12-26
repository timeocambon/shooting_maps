import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  AssociationAdminError,
  associationFailure,
  decideAssociationRequest,
  REQUEST_DECISIONS,
} from "@/features/admin/mobile/mobile-association-dto";

export const runtime = "nodejs";

const bodySchema = z
  .object({
    decision: z.enum(REQUEST_DECISIONS),
    reason: z.string().trim().max(500).nullable().optional(),
  })
  .strict();

/**
 * Approbation (crée l'association et l'espace « Mes événements » du
 * demandeur) ou refus motivé d'une demande d'accès. Rejeu de la même
 * décision : succès sans nouvelle trace ; demande déjà traitée autrement : 409.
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
    const result = await decideAssociationRequest(
      access.supabase,
      id.data,
      body.data.decision,
      body.data.reason || null,
    );
    if (result.outcome === "already_decided") {
      return mobileAdminJson(
        { ok: false, error: "already_reviewed", message: "Cette demande a déjà été traitée.", state: result.state },
        409,
      );
    }
    return mobileAdminJson({ ok: true, requestId: id.data, ...result });
  } catch (error) {
    const reason = error instanceof AssociationAdminError ? error.reason : "decision_failed";
    if (reason === "forbidden") return mobileAdminDenied("forbidden");
    const failure = associationFailure(reason);
    return mobileAdminJson(failure.body, failure.status);
  }
}
