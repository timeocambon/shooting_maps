// @vitest-environment node

import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * DELETE /api/account/mobile : suppression du compte de l'appelant. Tout
 * Supabase est simulé (aucun vrai compte n'est touché). On vérifie le
 * contrôle du jeton, l'exigence d'une authentification récente, l'ordre
 * Storage → fiche → journal → Auth, l'arrêt avant Auth en cas d'échec et
 * l'absence de toute donnée sensible dans les réponses.
 */

vi.mock("server-only", () => ({}));

const USER_ID = "a1111111-1111-4111-8111-111111111111";
const FICHE_ID = "b1111111-1111-4111-8111-111111111111";
const TOKEN_SECRET = "jeton-ultra-secret";
const NOW_S = Math.floor(Date.now() / 1000);

type World = {
  claims: Record<string, unknown> | null;
  serviceConfigured: boolean;
  userExists: boolean;
  staff: boolean;
  fiches: Array<{ id: string; photographer_photos: { object_path: string }[] }>;
  storageError: boolean;
  rpcError: string | null;
  updateError: boolean;
  deleteError: { status?: number; code?: string; message: string } | null;
  logs: Array<{ id: number; details: Record<string, unknown> }>;
  steps: string[];
  removed: string[];
};
let w: World;

process.env.NEXT_PUBLIC_SUPABASE_URL = "https://projet.supabase.co";
process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY = "sb_publishable_test";

vi.mock("@supabase/supabase-js", () => ({
  createClient: () => ({
    auth: {
      getClaims: async () =>
        w.claims ? { data: { claims: w.claims }, error: null } : { data: null, error: { message: "invalid JWT" } },
    },
    rpc: async (name: string) => {
      w.steps.push(`rpc:${name}`);
      if (name !== "delete_my_photographer_profile") throw new Error(`appel inattendu ${name}`);
      if (w.rpcError) return { data: null, error: { message: w.rpcError } };
      if (w.fiches.length === 0) return { data: null, error: { message: "not_owner" } };
      w.fiches.shift();
      return { data: FICHE_ID, error: null };
    },
  }),
}));

function adminClient() {
  return {
    auth: {
      admin: {
        getUserById: async (id: string) => {
          expect(id).toBe(USER_ID);
          return w.userExists
            ? { data: { user: { id, email: "testeur@example.com" } }, error: null }
            : { data: { user: null }, error: { status: 404, code: "user_not_found", message: "User not found" } };
        },
        deleteUser: async (id: string) => {
          w.steps.push("auth:deleteUser");
          expect(id).toBe(USER_ID);
          if (w.deleteError) return { data: null, error: w.deleteError };
          if (!w.userExists) return { data: null, error: { status: 404, code: "user_not_found", message: "User not found" } };
          w.userExists = false;
          return { data: {}, error: null };
        },
      },
    },
    from: (table: string) => {
      const filters: Record<string, unknown> = {};
      let update: Record<string, unknown> | null = null;
      const builder = {
        select: () => builder,
        update: (value: Record<string, unknown>) => {
          update = value;
          return builder;
        },
        eq: (column: string, value: unknown) => {
          filters[column] = value;
          if (update) {
            if (w.updateError) return Promise.resolve({ error: { message: "update" } });
            const log = w.logs.find((entry) => entry.id === value);
            if (log) log.details = update.details as Record<string, unknown>;
            w.steps.push("log:anonymized");
            return Promise.resolve({ error: null });
          }
          return builder;
        },
        maybeSingle: async () => {
          if (table === "admin_users") return { data: w.staff ? { user_id: USER_ID } : null, error: null };
          return { data: null, error: null };
        },
        then: (resolve: (value: unknown) => void) => {
          if (table === "photographers") {
            expect(filters.owner_user_id).toBe(USER_ID);
            return resolve({ data: w.fiches.map((f) => ({ ...f })), error: null });
          }
          if (table === "moderation_actions") {
            expect(filters).toMatchObject({ actor_user_id: USER_ID, action: "profile_claimed" });
            return resolve({ data: w.logs, error: null });
          }
          return resolve({ data: [], error: null });
        },
      };
      return builder;
    },
    storage: {
      from: (bucket: string) => ({
        remove: async (paths: string[]) => {
          expect(bucket).toBe("photographer-photos");
          w.steps.push("storage:remove");
          if (w.storageError) return { data: null, error: { message: "storage down: bucket photographer-photos" } };
          w.removed.push(...paths);
          return { data: [], error: null };
        },
      }),
    },
  };
}

vi.mock("@/lib/supabase/service-role-server", () => ({
  isServiceRoleConfigured: () => w.serviceConfigured,
  createSupabaseServiceRoleClient: () => adminClient(),
}));

const { DELETE } = await import("@/app/api/account/mobile/route");

const jwt = (payload: Record<string, unknown>) => {
  const enc = (value: object) => Buffer.from(JSON.stringify(value)).toString("base64url");
  return `${enc({ alg: "ES256" })}.${enc({ ...payload, secret: TOKEN_SECRET })}.sig`;
};
const fresh = (extra: Record<string, unknown> = {}) => ({
  sub: USER_ID,
  role: "authenticated",
  aal: "aal1",
  iat: NOW_S - 10,
  exp: NOW_S + 3600,
  email: "testeur@example.com",
  ...extra,
});
const call = (header: string | null = `Bearer ${jwt(fresh())}`) =>
  DELETE(new Request("http://localhost/api/account/mobile", { method: "DELETE", headers: header ? { authorization: header } : {} }));
const body = async (response: Response) => {
  const text = await response.text();
  expect(text).not.toMatch(/testeur@example\.com|jeton-ultra-secret|photographers\/|photographer-photos|storage down|User not found|a1111111/);
  return JSON.parse(text);
};

beforeEach(() => {
  w = {
    claims: fresh(),
    serviceConfigured: true,
    userExists: true,
    staff: false,
    fiches: [],
    storageError: false,
    rpcError: null,
    updateError: false,
    deleteError: null,
    logs: [],
    steps: [],
    removed: [],
  };
});

describe("authentification", () => {
  it.each([null, "", "Basic abc", "Bearer ", "Bearer pas-un-jwt", "Bearer a.b"])("header absent ou mal formé (%s) : 401", async (header) => {
    const response = await call(header);
    expect(response.status).toBe(401);
    expect(await body(response)).toMatchObject({ ok: false, error: "unauthenticated" });
    expect(w.steps).toHaveLength(0);
  });

  it("jeton invalide : 401 ; jeton expiré : 401 session_expired", async () => {
    w.claims = null;
    expect((await call()).status).toBe(401);
    const expired = await call(`Bearer ${jwt(fresh({ exp: NOW_S - 5 }))}`);
    expect(expired.status).toBe(401);
    expect(await body(expired)).toMatchObject({ error: "session_expired" });
    expect(w.steps).toHaveLength(0);
  });

  it("jeton valide mais trop ancien (> 5 min) ou daté du futur : 401 reauthentication_required", async () => {
    w.claims = fresh({ iat: NOW_S - 6 * 60 });
    const response = await call();
    expect(response.status).toBe(401);
    expect(await body(response)).toMatchObject({ error: "reauthentication_required" });
    w.claims = fresh({ iat: undefined });
    expect((await body(await call())).error).toBe("reauthentication_required");
    w.claims = fresh({ iat: NOW_S + 600 });
    expect((await body(await call())).error).toBe("reauthentication_required");
    expect(w.steps).toHaveLength(0);
  });

  it("jeton d'un autre rôle : 401", async () => {
    w.claims = fresh({ role: "service_role" });
    expect((await call()).status).toBe(401);
  });

  it("configuration service_role absente : 503 not_configured, rien n'est supprimé", async () => {
    w.serviceConfigured = false;
    const response = await call();
    expect(response.status).toBe(503);
    expect(await body(response)).toMatchObject({ error: "not_configured" });
    expect(w.steps).toHaveLength(0);
  });
});

describe("suppression", () => {
  it("compte sans fiche photographe : suppression Auth, réponse minimale", async () => {
    const response = await call();
    expect(response.status).toBe(200);
    expect(await body(response)).toEqual({ ok: true });
    expect(response.headers.get("cache-control")).toBe("no-store, private");
    expect(response.headers.get("vary")).toBe("Authorization");
    expect(w.steps).toEqual(["auth:deleteUser"]);
    expect(w.userExists).toBe(false);
  });

  it("compte avec fiche et photos : Storage → fiche → journal → Auth, dans cet ordre", async () => {
    w.fiches = [{ id: FICHE_ID, photographer_photos: [
      { object_path: `photographers/${FICHE_ID}/1.webp` },
      { object_path: `photographers/${FICHE_ID}/2.webp` },
      { object_path: `photographers/autre-fiche/3.webp` },
      { object_path: `photographers/${FICHE_ID}/../../spot-published/x.webp` },
    ] }];
    w.logs = [{ id: 7, details: { name: "Studio Test", email: "testeur@example.com" } }];
    const response = await call();
    expect(response.status).toBe(200);
    expect(w.steps).toEqual(["storage:remove", "rpc:delete_my_photographer_profile", "log:anonymized", "auth:deleteUser"]);
    expect(w.removed).toEqual([`photographers/${FICHE_ID}/1.webp`, `photographers/${FICHE_ID}/2.webp`]);
    expect(w.logs[0].details).toEqual({ name: "Studio Test" });
  });

  it("échec Storage : ni fiche ni compte supprimés, 503 réessayable sans détail", async () => {
    w.fiches = [{ id: FICHE_ID, photographer_photos: [{ object_path: `photographers/${FICHE_ID}/1.webp` }] }];
    w.storageError = true;
    const response = await call();
    expect(response.status).toBe(503);
    expect(await body(response)).toMatchObject({ error: "cleanup_failed" });
    expect(w.steps).toEqual(["storage:remove"]);
    expect(w.userExists).toBe(true);
  });

  it("échec de la suppression de la fiche : compte conservé", async () => {
    w.fiches = [{ id: FICHE_ID, photographer_photos: [] }];
    w.rpcError = "deadlock detected";
    const response = await call();
    expect(response.status).toBe(503);
    expect(await body(response)).toMatchObject({ error: "cleanup_failed" });
    expect(w.steps).not.toContain("auth:deleteUser");
    expect(w.userExists).toBe(true);
  });

  it("échec de l'anonymisation du journal : compte conservé", async () => {
    w.logs = [{ id: 7, details: { email: "testeur@example.com" } }];
    w.updateError = true;
    expect((await call()).status).toBe(503);
    expect(w.userExists).toBe(true);
  });

  it("échec de la suppression Auth : 503 neutre", async () => {
    w.deleteError = { status: 500, message: "Database error deleting user" };
    const response = await call();
    expect(response.status).toBe(503);
    expect(await body(response)).toMatchObject({ error: "unavailable" });
  });

  it("compte de l'équipe : 409, rien n'est supprimé", async () => {
    w.staff = true;
    const response = await call();
    expect(response.status).toBe(409);
    expect(await body(response)).toMatchObject({ error: "staff_account" });
    expect(w.steps).toHaveLength(0);
  });

  it("seconde tentative après suppression : succès idempotent, aucune nouvelle action", async () => {
    expect((await call()).status).toBe(200);
    w.steps = [];
    const second = await call();
    expect(second.status).toBe(200);
    expect(await body(second)).toEqual({ ok: true });
    expect(w.steps).toEqual([]);
  });

  it("deux requêtes simultanées : une seule suppression effective, les deux répondent 200", async () => {
    w.fiches = [{ id: FICHE_ID, photographer_photos: [{ object_path: `photographers/${FICHE_ID}/1.webp` }] }];
    const [a, b] = await Promise.all([call(), call()]);
    expect([a.status, b.status]).toEqual([200, 200]);
    expect(w.steps.filter((step) => step === "auth:deleteUser").length).toBeGreaterThanOrEqual(1);
    expect(w.userExists).toBe(false);
    expect(w.fiches).toHaveLength(0);
  });
});

describe("module", () => {
  it("chemins acceptés : uniquement les fichiers de la fiche", async () => {
    const { isPhotographerObjectPath, isRecentAuthentication } = await import("@/features/account/server/delete-account");
    expect(isPhotographerObjectPath(`photographers/${FICHE_ID}/a.webp`, FICHE_ID)).toBe(true);
    expect(isPhotographerObjectPath(`photographers/${FICHE_ID}/sub/a.webp`, FICHE_ID)).toBe(false);
    expect(isPhotographerObjectPath(`photographers/x/a.webp`, FICHE_ID)).toBe(false);
    expect(isPhotographerObjectPath(42, FICHE_ID)).toBe(false);
    const now = Date.now();
    expect(isRecentAuthentication(Math.floor(now / 1000) - 299, now)).toBe(true);
    expect(isRecentAuthentication(Math.floor(now / 1000) - 301, now)).toBe(false);
    expect(isRecentAuthentication(null, now)).toBe(false);
  });
});
