// @vitest-environment node

import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Administration mobile : demandes d'accès association et événements.
 * L'accès (jeton, rôle, MFA, fréquence) est couvert par mobile-admin.test.ts ;
 * il est simulé ici pour tester les règles de chaque route.
 */

vi.mock("server-only", () => ({}));

type Fake = {
  allowed: boolean;
  rpc: Record<string, { data: unknown; error: { message: string } | null }>;
  calls: [string, Record<string, unknown> | undefined][];
};
let fake: Fake;

const client = {
  rpc: async (name: string, args?: Record<string, unknown>) => {
    fake.calls.push([name, args]);
    return fake.rpc[name] ?? { data: null, error: { message: "inconnue" } };
  },
};

vi.mock("@/features/admin/mobile/mobile-admin-auth", () => ({
  authorizeMobileAdmin: async () =>
    fake.allowed ? { ok: true, supabase: client, role: "moderator" } : { ok: false, error: "mfa_required" },
  mobileAdminDenied: (error: string) => Response.json({ ok: false, error }, { status: 403 }),
  mobileAdminJson: (body: unknown, status = 200) => Response.json(body, { status }),
}));

const { GET: listRequests } = await import("@/app/api/admin/mobile/associations/route");
const { POST: decideRequest } = await import("@/app/api/admin/mobile/associations/[id]/decision/route");
const { GET: listEvents } = await import("@/app/api/admin/mobile/events/route");
const { GET: getEvent } = await import("@/app/api/admin/mobile/events/[id]/route");
const { POST: decideEvent } = await import("@/app/api/admin/mobile/events/[id]/decision/route");

const ID = "11111111-1111-4111-8111-111111111111";
const params = (id = ID) => ({ params: Promise.resolve({ id }) });
const post = (body: unknown) =>
  new Request("https://x/api", { method: "POST", body: JSON.stringify(body) });

beforeEach(() => {
  fake = {
    allowed: true,
    calls: [],
    rpc: {
      admin_count_association_queues: { data: [{ pending_requests: 2, pending_events: 1 }], error: null },
    },
  };
});

describe("demandes d'accès association", () => {
  it("refuse sans MFA", async () => {
    fake.allowed = false;
    const response = await listRequests(new Request("https://x/api"));
    expect(response.status).toBe(403);
    expect(fake.calls).toHaveLength(0);
  });

  it("liste les demandes en attente avec les compteurs", async () => {
    fake.rpc.admin_list_association_requests = {
      data: [{ id: ID, association_name: "Club", municipality: "Muret", public_url: null, state: "pending", requester_email: "a@x.fr", created_at: "2026-12-26T10:00:00Z", decided_at: null }],
      error: null,
    };
    const response = await listRequests(new Request("https://x/api?state=pending"));
    const body = await response.json();
    expect(body).toMatchObject({ ok: true, pendingRequests: 2, pendingEvents: 1 });
    expect(body.items[0]).toMatchObject({ associationName: "Club", requesterEmail: "a@x.fr" });
  });

  it("refuse un filtre inconnu", async () => {
    const response = await listRequests(new Request("https://x/api?state=all"));
    expect(response.status).toBe(400);
  });

  it("transmet un refus motivé et signale une demande déjà traitée", async () => {
    fake.rpc.admin_decide_association_request = { data: [{ outcome: "already_decided", state: "approved", association_id: null }], error: null };
    const response = await decideRequest(post({ decision: "rejected", reason: "Inconnue" }), params());
    expect(response.status).toBe(409);
    expect(fake.calls.at(-1)).toEqual(["admin_decide_association_request", { p_request_id: ID, p_decision: "rejected", p_reason: "Inconnue" }]);
  });

  it("rejette un corps avec un champ en trop", async () => {
    const response = await decideRequest(post({ decision: "approved", userId: "x" }), params());
    expect(response.status).toBe(400);
  });

  it("traduit l'absence de motif", async () => {
    fake.rpc.admin_decide_association_request = { data: null, error: { message: "invalid_reason" } };
    const response = await decideRequest(post({ decision: "rejected" }), params());
    expect(response.status).toBe(400);
    expect((await response.json()).error).toBe("invalid_reason");
  });
});

describe("événements", () => {
  it("liste les événements à valider", async () => {
    fake.rpc.admin_list_events = { data: [], error: null };
    const response = await listEvents(new Request("https://x/api"));
    expect(response.status).toBe(200);
    expect(fake.calls[0]).toEqual(["admin_list_events", { p_state: "pending" }]);
  });

  it("renvoie 404 pour un identifiant invalide", async () => {
    const response = await getEvent(new Request("https://x/api"), params("abc"));
    expect(response.status).toBe(404);
  });

  it("exige la version et signale un conflit", async () => {
    let response = await decideEvent(post({ decision: "publish" }), params());
    expect(response.status).toBe(400);
    fake.rpc.admin_decide_event = { data: [{ outcome: "conflict", state: "pending", version: 4 }], error: null };
    response = await decideEvent(post({ decision: "publish", version: 3 }), params());
    expect(response.status).toBe(409);
    expect(await response.json()).toMatchObject({ error: "conflict", version: 4 });
  });

  it("publie un événement", async () => {
    fake.rpc.admin_decide_event = { data: [{ outcome: "decided", state: "published", version: 4 }], error: null };
    const response = await decideEvent(post({ decision: "publish", version: 3 }), params());
    expect(await response.json()).toMatchObject({ ok: true, state: "published", version: 4 });
  });

  it("refuse de publier un événement terminé", async () => {
    fake.rpc.admin_decide_event = { data: null, error: { message: "event_ended" } };
    const response = await decideEvent(post({ decision: "publish", version: 3 }), params());
    expect(response.status).toBe(409);
  });
});
