import {
  deepStrictEqual as assertEquals,
} from "node:assert/strict";
import {
  deleteAccountHandler,
  resolveRecentAuthTimestampMs,
  type DeleteAccountDeps,
  type StorageBucketName,
} from "./handler.ts";

const USER_ID = "11111111-1111-4111-8111-111111111111";
const OTHER_USER_ID = "22222222-2222-4222-8222-222222222222";
const FIXED_NOW_MS = Date.parse("2026-12-26T12:00:00Z");

function makeJwtWithPayload(payload: Record<string, unknown>): string {
  const header = btoa(JSON.stringify({ alg: "HS256", typ: "JWT" }))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
  const body = btoa(JSON.stringify(payload))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
  return `${header}.${body}.sig`;
}

function makeFreshToken(ageSeconds = 30): string {
  const ts = Math.floor((FIXED_NOW_MS - ageSeconds * 1000) / 1000);
  return makeJwtWithPayload({
    sub: USER_ID,
    amr: [{ method: "password", timestamp: ts }],
  });
}

function makeRequest(
  body: unknown,
  authHeader: string | null = `Bearer ${makeFreshToken(30)}`,
  method = "POST",
): Request {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
  };
  if (authHeader !== null) {
    headers["Authorization"] = authHeader;
  }
  return new Request("https://example.supabase.co/functions/v1/delete-account", {
    method,
    headers,
    body: method === "POST"
      ? (typeof body === "string" ? body : JSON.stringify(body))
      : undefined,
  });
}

function makeDeps(overrides: Partial<DeleteAccountDeps> = {}) {
  const callOrder: string[] = [];
  const calls: {
    removed: Array<{ bucket: StorageBucketName; paths: string[] }>;
    deletedProfiles: string[];
    finalizedUsers: string[];
    revokedTokens: string[];
    deletedAuthUsers: string[];
  } = {
    removed: [],
    deletedProfiles: [],
    finalizedUsers: [],
    revokedTokens: [],
    deletedAuthUsers: [],
  };

  const deps: DeleteAccountDeps = {
    getUser: async (token: string) => {
      if (token === "invalid-token") {
        return { user: null, error: { message: "Invalid JWT" } };
      }
      return {
        user: { id: USER_ID },
        error: null,
      };
    },
    deleteProfileRpc: async (uid) => {
      callOrder.push("rpc");
      calls.deletedProfiles.push(uid);
      return {
        data: {
          user_id: uid,
          deleted_profile: true,
          storage_objects: {
            "mentor-ids": [`${uid}.jpg`],
            avatars: [`${uid}.jpg`],
            "chat-attachments": [
              `${uid.toUpperCase()}/doc.pdf`,
              `${OTHER_USER_ID}/unreferenced_reply.jpg`,
            ],
          },
        },
        error: null,
      };
    },
    removeStorageObjects: async (bucket, paths) => {
      callOrder.push(`storage:${bucket}`);
      calls.removed.push({ bucket, paths });
      return { error: null };
    },
    deleteAuthUser: async (uid) => {
      callOrder.push("deleteAuthUser");
      calls.deletedAuthUsers.push(uid);
      return { error: null };
    },
    finalizeDeletionRpc: async (uid) => {
      callOrder.push("finalize");
      calls.finalizedUsers.push(uid);
      return { error: null };
    },
    revokeUserSessions: async (token) => {
      callOrder.push("revokeSessions");
      calls.revokedTokens.push(token);
    },
    nowMs: () => FIXED_NOW_MS,
    ...overrides,
  };

  return { deps, calls, callOrder };
}

Deno.test("delete-account: rejects missing/invalid JWT with 401 and no side effects", async () => {
  const { deps, calls } = makeDeps();

  const resMissing = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }, null),
    deps,
  );
  assertEquals(resMissing.status, 401);

  const resInvalid = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }, "Bearer invalid-token"),
    deps,
  );
  assertEquals(resInvalid.status, 401);

  assertEquals(calls.removed.length, 0);
  assertEquals(calls.deletedProfiles.length, 0);
  assertEquals(calls.deletedAuthUsers.length, 0);
  assertEquals(calls.finalizedUsers.length, 0);
});

Deno.test("delete-account: rejects missing or wrong confirm string with 400", async () => {
  const { deps, calls } = makeDeps();

  const res1 = await deleteAccountHandler(makeRequest({}), deps);
  assertEquals(res1.status, 400);

  const res2 = await deleteAccountHandler(
    makeRequest({ confirm: "delete" }),
    deps,
  );
  assertEquals(res2.status, 400);

  assertEquals(calls.removed.length, 0);
  assertEquals(calls.deletedProfiles.length, 0);
});

Deno.test("delete-account (R-1 F4): rejects stale, missing-amr, and refresh-only JWTs with 403 REAUTH_REQUIRED", async () => {
  const { deps, calls } = makeDeps();

  const staleToken = makeFreshToken(15 * 60);
  const resStale = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }, `Bearer ${staleToken}`),
    deps,
  );
  assertEquals(resStale.status, 403);
  assertEquals((await resStale.json()).code, "REAUTH_REQUIRED");

  const refreshOnlyToken = makeJwtWithPayload({
    sub: USER_ID,
    amr: [{ method: "refresh", timestamp: Math.floor(FIXED_NOW_MS / 1000) }],
  });
  const resRefresh = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }, `Bearer ${refreshOnlyToken}`),
    deps,
  );
  assertEquals(resRefresh.status, 403);
  assertEquals((await resRefresh.json()).code, "REAUTH_REQUIRED");

  const missingAmrToken = makeJwtWithPayload({ sub: USER_ID });
  const resMissing = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }, `Bearer ${missingAmrToken}`),
    deps,
  );
  assertEquals(resMissing.status, 403);
  assertEquals((await resMissing.json()).code, "REAUTH_REQUIRED");

  assertEquals(calls.removed.length, 0);
  assertEquals(calls.deletedProfiles.length, 0);
  assertEquals(calls.deletedAuthUsers.length, 0);
});

Deno.test("delete-account (R-1 F2/F4a): last-admin P0001 or rolled-back RPC fails BEFORE touching storage", async () => {
  const { deps: lastAdminDeps, calls: lastAdminCalls } = makeDeps({
    deleteProfileRpc: async () => ({
      data: null,
      error: { code: "P0001", message: "Cannot delete the last approved admin account" },
    }),
  });

  const res409 = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    lastAdminDeps,
  );
  assertEquals(res409.status, 409);
  assertEquals((await res409.json()).code, "LAST_ADMIN");
  assertEquals(lastAdminCalls.removed.length, 0);
  assertEquals(lastAdminCalls.deletedAuthUsers.length, 0);
  assertEquals(lastAdminCalls.finalizedUsers.length, 0);

  const { deps: rollbackDeps, calls: rollbackCalls } = makeDeps({
    deleteProfileRpc: async () => ({
      data: null,
      error: { code: "PGRST202", message: "Could not find the function public.delete_user_account" },
    }),
  });
  const res500 = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    rollbackDeps,
  );
  assertEquals(res500.status, 500);
  assertEquals(rollbackCalls.removed.length, 0);
  assertEquals(rollbackCalls.deletedAuthUsers.length, 0);
});

Deno.test("delete-account (R-1 F1/F2/F4b): fails closed on storage/deleteAuthUser errors without finalizing job or revoking session", async () => {
  const { deps: storageFailDeps, calls: storageFailCalls } = makeDeps({
    removeStorageObjects: async (bucket) => {
      if (bucket === "avatars") {
        return { error: { message: "Storage outage" } };
      }
      return { error: null };
    },
  });

  const resStorage = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    storageFailDeps,
  );
  assertEquals(resStorage.status, 500);
  assertEquals(storageFailCalls.deletedAuthUsers.length, 0);
  assertEquals(storageFailCalls.finalizedUsers.length, 0);
  assertEquals(storageFailCalls.revokedTokens.length, 0);

  const { deps: authFailDeps, calls: authFailCalls } = makeDeps({
    deleteAuthUser: async () => ({ error: { message: "GoTrue timeout", status: 504 } }),
  });

  const resAuth = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    authFailDeps,
  );
  assertEquals(resAuth.status, 500);
  assertEquals(authFailCalls.finalizedUsers.length, 0);
  assertEquals(authFailCalls.revokedTokens.length, 0);
});

Deno.test("delete-account: happy path runs RPC -> Storage (incl. mixed-case paths) -> deleteAuthUser -> finalize -> revokeSessions", async () => {
  const { deps, calls, callOrder } = makeDeps();

  const res = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE", user_id: OTHER_USER_ID }),
    deps,
  );
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.deleted, true);
  assertEquals(body.user_id, USER_ID);
  assertEquals(body.deleted_storage_objects, 4);

  assertEquals(callOrder, [
    "rpc",
    "storage:mentor-ids",
    "storage:avatars",
    "storage:chat-attachments",
    "deleteAuthUser",
    "finalize",
    "revokeSessions",
  ]);
  assertEquals(calls.deletedProfiles, [USER_ID]);
  assertEquals(calls.removed, [
    { bucket: "mentor-ids", paths: [`${USER_ID}.jpg`] },
    { bucket: "avatars", paths: [`${USER_ID}.jpg`] },
    {
      bucket: "chat-attachments",
      paths: [
        `${USER_ID.toUpperCase()}/doc.pdf`,
        `${OTHER_USER_ID}/unreferenced_reply.jpg`,
      ],
    },
  ]);
  assertEquals(calls.deletedAuthUsers, [USER_ID]);
  assertEquals(calls.finalizedUsers, [USER_ID]);
  assertEquals(calls.revokedTokens.length, 1);
});

Deno.test("delete-account: sanitizes traversal paths returned in storage_objects", async () => {
  const { deps, calls } = makeDeps({
    deleteProfileRpc: async (uid) => ({
      data: {
        user_id: uid,
        deleted_profile: true,
        storage_objects: {
          "mentor-ids": [`${uid}.jpg`, "../evil.jpg"],
          avatars: [],
          "chat-attachments": [`${uid}/ok.pdf`, `${uid}/../escape.pdf`],
        },
      },
      error: null,
    }),
  });

  const res = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    deps,
  );
  assertEquals(res.status, 200);
  assertEquals(calls.removed, [
    { bucket: "mentor-ids", paths: [`${USER_ID}.jpg`] },
    { bucket: "chat-attachments", paths: [`${USER_ID}/ok.pdf`] },
  ]);
});

Deno.test("delete-account (R-1 F-03): treats auth_user_exists=false and GoTrue 404 as idempotent 200 without stranding jobs", async () => {
  const { deps: alreadyGoneDeps, calls: alreadyGoneCalls } = makeDeps({
    deleteProfileRpc: async (uid) => ({
      data: {
        user_id: uid,
        deleted_profile: false,
        auth_user_exists: false,
        storage_objects: { "mentor-ids": [], avatars: [], "chat-attachments": [] },
      },
      error: null,
    }),
  });
  const resGone = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    alreadyGoneDeps,
  );
  assertEquals(resGone.status, 200);
  assertEquals((await resGone.json()).deleted, true);
  assertEquals(alreadyGoneCalls.removed.length, 0);
  assertEquals(alreadyGoneCalls.deletedAuthUsers.length, 0);

  const { deps: notFoundDeps, calls: notFoundCalls } = makeDeps({
    deleteAuthUser: async () => ({
      error: { message: "User not found", status: 404 },
    }),
  });
  const res404 = await deleteAccountHandler(
    makeRequest({ confirm: "DELETE" }),
    notFoundDeps,
  );
  assertEquals(res404.status, 200);
  assertEquals((await res404.json()).deleted, true);
  assertEquals(notFoundCalls.finalizedUsers, [USER_ID]);
});

Deno.test("delete-account: resolveRecentAuthTimestampMs enforces interactive allowlist (rejects refresh/token_refresh/anonymous/unknown)", () => {
  const disallowedMethods = ["refresh", "refresh_token", "token_refresh", "anonymous", "unknown_future_method"];
  for (const method of disallowedMethods) {
    const token = makeJwtWithPayload({
      sub: USER_ID,
      amr: [{ method, timestamp: Math.floor(FIXED_NOW_MS / 1000) }],
    });
    assertEquals(resolveRecentAuthTimestampMs(token), null);
  }

  const oauthTs = Math.floor((FIXED_NOW_MS - 60_000) / 1000);
  const interactive = makeJwtWithPayload({
    sub: USER_ID,
    amr: [
      { method: "token_refresh", timestamp: Math.floor(FIXED_NOW_MS / 1000) },
      { method: "oauth", timestamp: oauthTs },
    ],
  });
  assertEquals(resolveRecentAuthTimestampMs(interactive), oauthTs * 1000);
});
