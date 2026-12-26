import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/supabase/database.types";

/**
 * Demandes d'accès association et événements des associations pour
 * l'administration mobile. Toutes les lectures et décisions passent par les
 * fonctions SQL `admin_*` (private.is_staff : rôle + AAL2), appelées avec la
 * session du membre de l'équipe : son identité reste dans le journal.
 */

type Client = SupabaseClient<Database>;

export const REQUEST_FILTERS = ["pending", "decided"] as const;
export type RequestFilter = (typeof REQUEST_FILTERS)[number];
export const EVENT_FILTERS = ["pending", "published", "archive"] as const;
export type EventFilter = (typeof EVENT_FILTERS)[number];
export const REQUEST_DECISIONS = ["approved", "rejected"] as const;
export const EVENT_DECISIONS = ["publish", "reject", "withdraw"] as const;

export type AssociationFailure =
  | "forbidden"
  | "not_found"
  | "invalid_request"
  | "invalid_reason"
  | "event_ended"
  | "decision_failed";

export class AssociationAdminError extends Error {
  constructor(readonly reason: AssociationFailure) {
    super(reason);
  }
}

/** Erreur SQL → motif stable (jamais le message brut renvoyé à l'application). */
export function mapAssociationError(message: string | undefined): AssociationFailure {
  const text = message ?? "";
  if (text.includes("forbidden")) return "forbidden";
  if (text.includes("not_found")) return "not_found";
  if (text.includes("invalid_reason")) return "invalid_reason";
  if (text.includes("event_ended")) return "event_ended";
  if (text.includes("invalid_decision") || text.includes("invalid_request")) return "invalid_request";
  return "decision_failed";
}

async function rpc<T>(
  run: () => PromiseLike<{ data: T | null; error: { message?: string } | null }>,
): Promise<T> {
  const { data, error } = await run();
  if (error) throw new AssociationAdminError(mapAssociationError(error.message));
  return (data ?? ([] as unknown)) as T;
}

export async function getAssociationQueueCounts(supabase: Client) {
  const rows = await rpc(() => supabase.rpc("admin_count_association_queues"));
  const row = rows[0];
  return { pendingRequests: row?.pending_requests ?? 0, pendingEvents: row?.pending_events ?? 0 };
}

export async function listAssociationRequests(supabase: Client, filter: RequestFilter) {
  const rows = await rpc(() => supabase.rpc("admin_list_association_requests", { p_state: filter }));
  return rows.map((row) => ({
    id: row.id,
    associationName: row.association_name,
    municipality: row.municipality,
    publicUrl: row.public_url,
    state: row.state,
    requesterEmail: row.requester_email,
    createdAt: row.created_at,
    decidedAt: row.decided_at,
  }));
}

export async function getAssociationRequest(supabase: Client, id: string) {
  const rows = await rpc(() => supabase.rpc("admin_get_association_request", { p_request_id: id }));
  const row = rows[0];
  if (!row) return null;
  return {
    id: row.id,
    associationName: row.association_name,
    municipality: row.municipality,
    inseeCode: row.insee_code,
    publicUrl: row.public_url,
    state: row.state,
    decisionReason: row.decision_reason,
    requesterEmail: row.requester_email,
    requesterEmailConfirmed: row.requester_email_confirmed,
    requesterOtherRequests: row.requester_other_requests,
    associationId: row.association_id,
    createdAt: row.created_at,
    decidedAt: row.decided_at,
  };
}

export async function decideAssociationRequest(
  supabase: Client,
  id: string,
  decision: (typeof REQUEST_DECISIONS)[number],
  reason: string | null,
) {
  const rows = await rpc(() =>
    supabase.rpc("admin_decide_association_request", {
      p_request_id: id,
      p_decision: decision,
      p_reason: reason ?? undefined,
    }),
  );
  const row = rows[0];
  if (!row) throw new AssociationAdminError("decision_failed");
  return { outcome: row.outcome, state: row.state, associationId: row.association_id };
}

export async function listAdminEvents(supabase: Client, filter: EventFilter) {
  const rows = await rpc(() => supabase.rpc("admin_list_events", { p_state: filter }));
  return rows.map((row) => ({
    id: row.id,
    title: row.title,
    associationName: row.association_name,
    municipality: row.municipality,
    startsAt: row.starts_at,
    endsAt: row.ends_at,
    state: row.state,
    displayState: row.display_state,
    submittedAt: row.submitted_at,
    updatedAt: row.updated_at,
    version: row.version,
  }));
}

export async function getAdminEvent(supabase: Client, id: string) {
  const rows = await rpc(() => supabase.rpc("admin_get_event", { p_event_id: id }));
  const row = rows[0];
  if (!row) return null;
  return {
    id: row.id,
    association: {
      id: row.association_id,
      name: row.association_name,
      municipality: row.association_municipality,
      url: row.association_url,
    },
    title: row.title,
    description: row.description,
    startsAt: row.starts_at,
    endsAt: row.ends_at,
    timeZone: row.time_zone,
    municipality: row.municipality,
    postalCode: row.postal_code,
    meetingPoint: row.meeting_point,
    latitude: row.latitude,
    longitude: row.longitude,
    infoUrl: row.info_url,
    state: row.state,
    displayState: row.display_state,
    moderationReason: row.moderation_reason,
    version: row.version,
    submittedAt: row.submitted_at,
    publishedAt: row.published_at,
    decidedAt: row.decided_at,
    updatedAt: row.updated_at,
  };
}

export async function decideAdminEvent(
  supabase: Client,
  id: string,
  decision: (typeof EVENT_DECISIONS)[number],
  version: number,
  reason: string | null,
) {
  const rows = await rpc(() =>
    supabase.rpc("admin_decide_event", {
      p_event_id: id,
      p_decision: decision,
      p_expected_version: version,
      p_reason: reason ?? undefined,
    }),
  );
  const row = rows[0];
  if (!row) throw new AssociationAdminError("decision_failed");
  return { outcome: row.outcome, state: row.state, version: row.version };
}

const FAILURE_RESPONSES: Record<AssociationFailure, { status: number; message: string }> = {
  forbidden: { status: 403, message: "Accès réservé à l’équipe de modération." },
  not_found: { status: 404, message: "Élément introuvable." },
  invalid_request: { status: 400, message: "Requête invalide." },
  invalid_reason: { status: 400, message: "Indique un motif de 3 à 500 caractères." },
  event_ended: { status: 409, message: "Cet événement est déjà terminé." },
  decision_failed: { status: 503, message: "La décision n’a pas pu être enregistrée. Réessaie." },
};

export function associationFailure(reason: AssociationFailure) {
  return { ...FAILURE_RESPONSES[reason], body: { ok: false, error: reason, message: FAILURE_RESPONSES[reason].message } };
}
