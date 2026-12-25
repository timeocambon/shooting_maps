// @vitest-environment node

import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Administration mobile : modification, création, suppression définitive
 * d'un spot et décision sur une demande de retrait. L'accès (jeton, rôle,
 * MFA) est couvert par mobile-admin.test.ts ; ici il est simulé pour tester
 * les règles de chaque route. Le client Supabase est simulé.
 */

vi.mock("server-only", () => ({}));
const revalidated: string[] = [];
vi.mock("next/cache", () => ({ revalidatePath: (path: string) => revalidated.push(path) }));

type Call = [string, Record<string, unknown>];
type Fake = {
  role: "moderator" | "administrator";
  rpc: Record<string, { data: unknown; error: { message: string } | null }>;
  calls: Call[];
  removed: string[];
  removeFails: string[];
  withdrawal: { state: string; spots: { slug: string } | null } | null;
};
let fake: Fake;

const client = {
  rpc: async (name: string, args: Record<string, unknown>) => {
    fake.calls.push([name, args]);
    return fake.rpc[name] ?? { data: null, error: { message: "inconnue" } };
  },
  from: () => {
    const builder = {
      select: () => builder,
      eq: () => builder,
      maybeSingle: async () => ({ data: fake.withdrawal, error: null }),
    };
    return builder;
  },
  storage: {
    from: (bucket: string) => ({
      remove: async (paths: string[]) => {
        if (fake.removeFails.includes(bucket)) return { data: null, error: { message: "échec" } };
        fake.removed.push(...paths.map((path) => `${bucket}:${path}`));
        return { data: [], error: null };
      },
    }),
  },
};

vi.mock("@/features/admin/mobile/mobile-admin-auth", () => ({
  authorizeMobileAdmin: async () => ({ ok: true, supabase: client, role: fake.role }),
  mobileAdminDenied: (error: string) => Response.json({ ok: false, error }, { status: 403 }),
  mobileAdminJson: (body: unknown, status = 200) => Response.json(body, { status }),
}));

const { POST: postEdit } = await import("@/app/api/admin/mobile/spots/[id]/edit/route");
const { POST: postCreate } = await import("@/app/api/admin/mobile/spots/new/route");
const { POST: postDelete, GET: getDelete } = await import("@/app/api/admin/mobile/spots/[id]/delete/route");
const { POST: postDecision } = await import("@/app/api/admin/mobile/withdrawals/[id]/decision/route");

const SPOT_ID = "d1111111-1111-4111-8111-111111111111";
const KEY = "f2222222-2222-4222-8222-222222222222";
const VERSION = "2026-12-25T10:00:00.000+00:00";
const params = (id = SPOT_ID) => ({ params: Promise.resolve({ id }) });
const post = (body: unknown) =>
  new Request("http://localhost/x", { method: "POST", body: JSON.stringify(body), headers: { "content-type": "application/json" } });

const base = {
  name: "Belvédère de recette",
  address: "12 rue de la Recette",
  latitude: 43.6,
  longitude: 1.44,
  municipality: "Toulouse",
  postalCode: "31000",
  shortDescription: "Un belvédère de recette pour les tests.",
  accessLevel: "easy",
  surfaceType: "asphalt",
  attendance: "quiet",
  locationStatus: "public",
  displayPrecision: "exact",
  parking: "Parking public",
  walkingApproach: "Deux minutes",
};
const edit = {
  ...base,
  categories: ["panorama"],
  bestTimes: ["sunset"],
  lightOrientation: "",
  warnings: " Un \n\n Deux ",
  markVerified: false,
  expectedVersion: VERSION,
};
const create = { ...base, category: "panorama", bestTime: "sunset", warnings: "", requestKey: KEY };

beforeEach(() => {
  fake = { role: "moderator", rpc: {}, calls: [], removed: [], removeFails: [], withdrawal: null };
  revalidated.length = 0;
});

describe("POST /api/admin/mobile/spots/[id]/edit", () => {
  it("enregistre avec la version lue ; avertissements une ligne chacun", async () => {
    fake.rpc.admin_update_spot_checked = {
      data: [{ outcome: "saved", current_version: "v2", spot_slug: "belvedere" }],
      error: null,
    };
    const response = await postEdit(post(edit), params());
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ ok: true, spotId: SPOT_ID, slug: "belvedere", version: "v2" });
    expect(fake.calls[0][1]).toMatchObject({ p_expected_updated_at: VERSION, p_warnings: ["Un", "Deux"], p_address: "12 rue de la Recette" });
    expect(revalidated).toContain("/spots/belvedere");
  });

  it("spot modifié ailleurs : 409, rien n'est revalidé", async () => {
    fake.rpc.admin_update_spot_checked = {
      data: [{ outcome: "conflict", current_version: "v3", spot_slug: "belvedere" }],
      error: null,
    };
    const response = await postEdit(post(edit), params());
    expect(response.status).toBe(409);
    expect(await response.json()).toMatchObject({ error: "conflict" });
    expect(revalidated).toEqual([]);
  });

  it("emplacement sensible en position exacte : refusé avant tout appel", async () => {
    const response = await postEdit(post({ ...edit, locationStatus: "sensitive" }), params());
    expect(response.status).toBe(400);
    expect(await response.json()).toMatchObject({ error: "validation", fields: { displayPrecision: expect.any(String) } });
    expect(fake.calls).toEqual([]);
  });

  it("spot déjà sensible : refus de la base renvoyé sur le champ", async () => {
    fake.rpc.admin_update_spot_checked = { data: null, error: { message: "sensitive_precision" } };
    const response = await postEdit(post(edit), params());
    expect(await response.json()).toMatchObject({ fields: { displayPrecision: expect.any(String) } });
  });

  it("champs invalides ou en trop : erreurs par champ", async () => {
    const response = await postEdit(post({ ...edit, name: "ab", postalCode: "3100", role: "x" }), params());
    expect(response.status).toBe(400);
    const body = await response.json();
    expect(body.error).toBe("validation");
    expect(fake.calls).toEqual([]);
  });
});

describe("POST /api/admin/mobile/spots/new", () => {
  it("crée le spot avec la clé de demande et le slug du site", async () => {
    fake.rpc.admin_create_spot_once = { data: [{ outcome: "created", spot_id: SPOT_ID, spot_slug: "belvedere-de-recette" }], error: null };
    const response = await postCreate(post(create));
    expect(await response.json()).toEqual({ ok: true, outcome: "created", spotId: SPOT_ID, slug: "belvedere-de-recette" });
    expect(fake.calls[0][1]).toMatchObject({ p_request_key: KEY, p_slug: "belvedere-de-recette", p_category_slug: "panorama" });
    expect(revalidated).toContain("/spots/belvedere-de-recette");
  });

  it("renvoi après coupure : spot existant, aucune nouvelle revalidation", async () => {
    fake.rpc.admin_create_spot_once = { data: [{ outcome: "existing", spot_id: SPOT_ID, spot_slug: "belvedere-de-recette" }], error: null };
    const response = await postCreate(post(create));
    expect(await response.json()).toMatchObject({ outcome: "existing" });
    expect(revalidated).toEqual([]);
  });

  it("clé de demande absente ou position cachée : refusé", async () => {
    expect((await postCreate(post({ ...create, requestKey: undefined }))).status).toBe(400);
    expect((await postCreate(post({ ...create, displayPrecision: "hidden" }))).status).toBe(400);
    expect(fake.calls).toEqual([]);
  });

  it("nom déjà pris : erreur sur le nom", async () => {
    fake.rpc.admin_create_spot_once = { data: null, error: { message: 'duplicate key value violates unique constraint "spots_slug_key"' } };
    const body = await (await postCreate(post(create))).json();
    expect(body).toMatchObject({ error: "validation", fields: { name: expect.any(String) } });
  });
});

describe("POST/GET /api/admin/mobile/spots/[id]/delete", () => {
  const body = { confirmation: "SUPPRIMER", expectedVersion: VERSION, requestKey: KEY };

  it("modérateur : réservé aux administrateurs, aucun appel", async () => {
    const response = await postDelete(post(body), params());
    expect(response.status).toBe(403);
    expect(fake.calls).toEqual([]);
  });

  it("mot de confirmation exact exigé", async () => {
    fake.role = "administrator";
    const response = await postDelete(post({ ...body, confirmation: "supprimer" }), params());
    expect(await response.json()).toMatchObject({ error: "invalid_confirmation" });
    expect(fake.calls).toEqual([]);
  });

  it("supprime, efface les fichiers des deux espaces et enregistre le nettoyage", async () => {
    fake.role = "administrator";
    fake.rpc.admin_delete_spot_checked = {
      data: [{ outcome: "deleted", replayed: false, spot_slug: "belvedere", original_paths: ["o/1.jpg"], published_paths: ["p/1.webp"], cleanup_state: "pending" }],
      error: null,
    };
    fake.rpc.admin_record_spot_deletion_cleanup = { data: "done", error: null };
    const response = await postDelete(post(body), params());
    expect(await response.json()).toEqual({ ok: true, outcome: "deleted", replayed: false, slug: "belvedere", cleanup: "done" });
    expect(fake.removed).toEqual(["spot-originals:o/1.jpg", "spot-published:p/1.webp"]);
    expect(fake.calls[1]).toEqual(["admin_record_spot_deletion_cleanup", { p_request_key: KEY, p_remaining_original: [], p_remaining_published: [] }]);
    expect(revalidated).toContain("/spots/belvedere");
  });

  it("échec du stockage : suppression acquise, nettoyage incomplet signalé", async () => {
    fake.role = "administrator";
    fake.removeFails = ["spot-published"];
    fake.rpc.admin_delete_spot_checked = {
      data: [{ outcome: "deleted", replayed: false, spot_slug: "belvedere", original_paths: ["o/1.jpg"], published_paths: ["p/1.webp"], cleanup_state: "pending" }],
      error: null,
    };
    fake.rpc.admin_record_spot_deletion_cleanup = { data: "incomplete", error: null };
    const json = await (await postDelete(post(body), params())).json();
    expect(json).toMatchObject({ outcome: "deleted", cleanup: "incomplete" });
    expect(fake.calls[1][1]).toMatchObject({ p_remaining_published: ["p/1.webp"], p_remaining_original: [] });
  });

  it("rejeu : pas de nouvelle revalidation ; version périmée : 409", async () => {
    fake.role = "administrator";
    fake.rpc.admin_delete_spot_checked = {
      data: [{ outcome: "deleted", replayed: true, spot_slug: "belvedere", original_paths: [], published_paths: [], cleanup_state: "done" }],
      error: null,
    };
    expect(await (await postDelete(post(body), params())).json()).toMatchObject({ replayed: true, cleanup: "done" });
    expect(revalidated).toEqual([]);
    fake.rpc.admin_delete_spot_checked = {
      data: [{ outcome: "modified", replayed: false, spot_slug: "belvedere", original_paths: [], published_paths: [], cleanup_state: null }],
      error: null,
    };
    expect((await postDelete(post(body), params())).status).toBe(409);
  });

  it("relecture du résultat : lecture seule, aucun fichier effacé", async () => {
    fake.role = "administrator";
    fake.rpc.admin_spot_deletion_status = {
      data: [{ result: "deleted", spot_slug: "belvedere", original_paths: ["o/1.jpg"], published_paths: [], cleanup_state: "incomplete" }],
      error: null,
    };
    const url = `http://localhost/x?expectedVersion=${encodeURIComponent(VERSION)}&requestKey=${KEY}`;
    const json = await (await getDelete(new Request(url), params())).json();
    expect(json).toEqual({ ok: true, result: "deleted", cleanup: "incomplete" });
    expect(fake.removed).toEqual([]);
    expect(fake.calls.map(([name]) => name)).toEqual(["admin_spot_deletion_status"]);
  });
});

describe("POST /api/admin/mobile/withdrawals/[id]/decision", () => {
  const decide = (body: unknown) => postDecision(post(body), params());

  it("résolution avec masquage du spot : fonction du site, pages revalidées", async () => {
    fake.withdrawal = { state: "open", spots: { slug: "belvedere" } };
    fake.rpc.admin_review_withdrawal_request = { data: null, error: null };
    const response = await decide({ nextState: "resolved", decision: "Spot masqué.", internalNote: "", hideSpot: true, hidePhotoId: null });
    expect(await response.json()).toMatchObject({ ok: true, outcome: "decided", state: "resolved", spotHidden: true });
    expect(fake.calls[0]).toEqual([
      "admin_review_withdrawal_request",
      expect.objectContaining({ p_next_state: "resolved", p_hide_spot: true }),
    ]);
    expect(revalidated).toContain("/spots/belvedere");
  });

  it("demande déjà close : même décision → succès sans écriture, autre → 409", async () => {
    fake.withdrawal = { state: "resolved", spots: null };
    const same = await decide({ nextState: "resolved", decision: "OK fait", internalNote: "", hideSpot: false, hidePhotoId: null });
    expect(await same.json()).toMatchObject({ outcome: "already_applied" });
    const other = await decide({ nextState: "dismissed", decision: "Non fondé", internalNote: "", hideSpot: false, hidePhotoId: null });
    expect(other.status).toBe(409);
    expect(fake.calls).toEqual([]);
  });

  it("décision obligatoire pour clore", async () => {
    fake.withdrawal = { state: "open", spots: null };
    const response = await decide({ nextState: "dismissed", decision: "", internalNote: "", hideSpot: false, hidePhotoId: null });
    expect(response.status).toBe(400);
    expect(fake.calls).toEqual([]);
  });
});
