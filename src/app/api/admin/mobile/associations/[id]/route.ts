import { z } from "zod";
import {
  authorizeMobileAdmin,
  mobileAdminDenied,
  mobileAdminJson,
} from "@/features/admin/mobile/mobile-admin-auth";
import {
  AssociationAdminError,
  associationFailure,
  getAssociationRequest,
} from "@/features/admin/mobile/mobile-association-dto";

export const runtime = "nodejs";

/** Détail d'une demande d'accès association (identification par l'équipe). */
export async function GET(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const access = await authorizeMobileAdmin(request, "read");
  if (!access.ok) return mobileAdminDenied(access.error);

  const notFound = associationFailure("not_found");
  const id = z.uuid().safeParse((await params).id);
  if (!id.success) return mobileAdminJson(notFound.body, notFound.status);

  try {
    const item = await getAssociationRequest(access.supabase, id.data);
    if (!item) return mobileAdminJson(notFound.body, notFound.status);
    return mobileAdminJson({ ok: true, request: item });
  } catch (error) {
    if (error instanceof AssociationAdminError && error.reason === "forbidden") {
      return mobileAdminDenied("forbidden");
    }
    return mobileAdminDenied("unavailable");
  }
}
