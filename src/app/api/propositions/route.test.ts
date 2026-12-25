// @vitest-environment node

import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Création d'une proposition : sans jeton, parcours public inchangé
 * (create_public_proposal) ; avec un jeton vérifié, rattachement au compte
 * du jeton (create_my_proposal). Jeton refusé : 401, rien n'est créé.
 */

vi.mock("server-only", () => ({}));
vi.mock("@/lib/env", () => ({ isSupabaseConfigured: () => true }));

type Call = { client: string; name: string; args: Record<string, unknown> };
const calls: Call[] = [];
let verification: { ok: boolean; error?: string } = { ok: true };
let rpcError: { message: string } | null = null;

const makeClient = (client: string) => ({
  rpc: async (name: string, args: Record<string, unknown>) => {
    calls.push({ client, name, args });
    if (rpcError) return { data: null, error: rpcError };
    return { data: [{ proposal_id: "p-1", tracking_id: "SPT-ABCDEFGHIJ" }], error: null };
  },
});

vi.mock("@/lib/supabase/public-server", () => ({
  createSupabasePublicServerClient: () => makeClient("public"),
}));
vi.mock("@/lib/supabase/bearer-auth", () => ({
  verifyBearer: async () =>
    verification.ok
      ? { ok: true, token: "t", supabase: makeClient("user"), claims: { sub: "u-1", aal: "aal1", iat: 1, exp: null } }
      : { ok: false, error: verification.error },
}));

const { POST } = await import("@/app/api/propositions/route");

const body = {
  payload: {
    address: "12 quai de la Daurade",
    latitude: 43.6,
    longitude: 1.44,
    municipality: "Toulouse",
    postalCode: "31000",
    displayPrecision: "exact",
    accessWithoutTrespass: true,
    name: "Quai de la Daurade",
    categories: ["urban"],
    shortDescription: "Un quai pavé au bord de la Garonne, idéal au coucher du soleil.",
    bestTimes: ["sunset"],
    visualFeatures: "Briques roses",
    accessLevel: "easy",
    parking: "Parking moto rue Peyrolières",
    walkingApproach: "Aucune marche",
    surfaceType: "asphalt",
    traffic: "Calme le matin",
    attendance: "variable",
    risks: "Piétons nombreux le week-end, rester au pas.",
    locationStatus: "public",
  },
  email: "rider@example.com",
  pseudonym: "Rider",
  photoCredit: "",
  website: "",
  rightsDeclared: true,
  peopleConfirmed: true,
  charterAccepted: true,
  termsAccepted: true,
  privacyAccepted: true,
};

const request = (headers: Record<string, string> = {}) =>
  new Request("http://localhost/api/propositions", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
  });

beforeEach(() => {
  calls.length = 0;
  verification = { ok: true };
  rpcError = null;
});

describe("POST /api/propositions", () => {
  it("sans jeton : parcours public, aucun rattachement", async () => {
    const response = await POST(request());
    const json = await response.json();
    if (response.status !== 200) throw new Error(JSON.stringify(json));
    expect(json).toMatchObject({ ok: true, trackingId: "SPT-ABCDEFGHIJ", linkedToAccount: false });
    expect(calls).toEqual([expect.objectContaining({ client: "public", name: "create_public_proposal" })]);
  });

  it("jeton vérifié : création rattachée au compte du jeton, adresse jamais utilisée pour le propriétaire", async () => {
    const response = await POST(request({ authorization: "Bearer a.b.c" }));
    expect(await response.json()).toMatchObject({ ok: true, linkedToAccount: true });
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatchObject({ client: "user", name: "create_my_proposal" });
    expect(Object.keys(calls[0].args)).not.toContain("p_owner");
  });

  it("jeton refusé ou expiré : 401, rien n'est créé", async () => {
    verification = { ok: false, error: "session_expired" };
    const response = await POST(request({ authorization: "Bearer a.b.c" }));
    expect(response.status).toBe(401);
    expect(await response.json()).toMatchObject({ error: "session_expired" });
    expect(calls).toEqual([]);
  });

  it("session de récupération refusée par la base : 401", async () => {
    rpcError = { message: "not_authenticated" };
    const response = await POST(request({ authorization: "Bearer a.b.c" }));
    expect(response.status).toBe(401);
  });
});
