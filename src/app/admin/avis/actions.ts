"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { z } from "zod";
import { getAdminSessionState } from "@/features/admin/admin-session";
import { decidePendingReview } from "@/features/photographers/server/review-decision";
import { createSupabaseServerClient } from "@/lib/supabase/server";

const reviewSchema = z.object({
  reviewId: z.uuid(),
  photographerSlug: z.string().min(1),
  moderationState: z.enum(["approved", "rejected"]),
});

export async function reviewPhotographerReviewAction(formData: FormData) {
  const session = await getAdminSessionState();
  if (session.status !== "authenticated") redirect("/admin");

  const parsed = reviewSchema.safeParse({
    reviewId: formData.get("reviewId"),
    photographerSlug: formData.get("photographerSlug"),
    moderationState: formData.get("moderationState"),
  });
  if (!parsed.success) redirect("/admin/avis?erreur=validation");

  // Avis en attente : même traitement protégé que l'application mobile
  // (verrou, statut contrôlé, journal dans la même transaction). La
  // revalidation (/admin/avis, /admin, /photographes en « layout ») est
  // faite par decidePendingReview.
  const supabase = await createSupabaseServerClient();
  const result = await decidePendingReview(
    supabase,
    parsed.data.reviewId,
    parsed.data.moderationState,
  );

  if (!result.ok) {
    console.error("admin_decide_pending_photographer_review", result.reason);
    redirect("/admin/avis?erreur=traitement");
  }
  if (result.outcome === "already_reviewed") {
    revalidatePath("/admin/avis");
    redirect("/admin/avis?erreur=deja-traite");
  }

  redirect(`/admin/avis?decision=${parsed.data.moderationState}`);
}

const deleteSchema = z.object({ reviewId: z.uuid() });

export async function deletePhotographerReviewAction(formData: FormData) {
  const session = await getAdminSessionState();
  if (session.status !== "authenticated") redirect("/admin");

  const parsed = deleteSchema.safeParse({ reviewId: formData.get("reviewId") });
  if (!parsed.success) redirect("/admin/avis?erreur=validation");

  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("admin_delete_photographer_review", {
    p_review_id: parsed.data.reviewId,
  });

  if (error) {
    console.error("admin_delete_photographer_review", error.message);
    redirect("/admin/avis?erreur=traitement");
  }

  revalidatePath("/admin/avis");
  revalidatePath("/admin");
  revalidatePath("/photographes", "layout");
  redirect("/admin/avis?decision=supprime");
}
