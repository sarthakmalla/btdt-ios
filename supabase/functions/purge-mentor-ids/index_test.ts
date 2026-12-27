import { deepStrictEqual as assertEquals } from "node:assert/strict";
import {
  purgeMentorIdsHandler,
  type PurgeMentorIdsDeps,
  type RetentionDueRow,
} from "./handler.ts";

const VALID_SECRET = "a".repeat(48);

function makeReq(
  opts: {
    method?: string;
    token?: string | null;
    body?: string | Record<string, unknown>;
  } = {},
): Request {
  const headers = new Headers();
  if (opts.token !== null) {
    headers.set("Authorization", `Bearer ${opts.token ?? VALID_SECRET}`);
  }
  let body: string | undefined;
  if (typeof opts.body === "string") {
    body = opts.body;
    headers.set("Content-Type", "application/json");
  } else if (opts.body !== undefined) {
    body = JSON.stringify(opts.body);
    headers.set("Content-Type", "application/json");
  }
  return new Request("https://example.supabase.co/functions/v1/purge-mentor-ids", {
    method: opts.method ?? "POST",
    headers,
    body,
  });
}

function makeDeps(overrides: Partial<PurgeMentorIdsDeps> = {}): PurgeMentorIdsDeps {
  return {
    getPurgeSecret: () => VALID_SECRET,
    listDueObjects: async () => ({ data: [], error: null }),
    removeStorageObject: async () => ({ error: null }),
    finalizePurgeRpc: async (row) => ({
      data: { object_name: row.object_name, status: "purged", profile_cleared: true },
      error: null,
    }),
    ...overrides,
  };
}

Deno.test("rejects non-POST methods with 405", async () => {
  const res = await purgeMentorIdsHandler(makeReq({ method: "GET" }), makeDeps());
  assertEquals(res.status, 405);
});

Deno.test("fails closed with 500 when MENTOR_ID_PURGE_SECRET is missing or <32 chars", async () => {
  const resMissing = await purgeMentorIdsHandler(
    makeReq(),
    makeDeps({ getPurgeSecret: () => undefined }),
  );
  assertEquals(resMissing.status, 500);

  const resShort = await purgeMentorIdsHandler(
    makeReq({ token: "too-short-secret" }),
    makeDeps({ getPurgeSecret: () => "too-short-secret" }),
  );
  assertEquals(resShort.status, 500);
});

Deno.test("rejects missing or invalid bearer token with 401", async () => {
  const resNoAuth = await purgeMentorIdsHandler(makeReq({ token: null }), makeDeps());
  assertEquals(resNoAuth.status, 401);

  const resWrong = await purgeMentorIdsHandler(
    makeReq({ token: "b".repeat(48) }),
    makeDeps(),
  );
  assertEquals(resWrong.status, 401);
});

Deno.test("rejects caller-supplied object paths or invalid params with 400", async () => {
  const resPathInjection = await purgeMentorIdsHandler(
    makeReq({ body: { object_name: "victim.jpg" } }),
    makeDeps(),
  );
  assertEquals(resPathInjection.status, 400);

  const resBadLimit = await purgeMentorIdsHandler(
    makeReq({ body: { limit: 101 } }),
    makeDeps(),
  );
  assertEquals(resBadLimit.status, 400);

  const resBadDryRun = await purgeMentorIdsHandler(
    makeReq({ body: { dry_run: "yes" } }),
    makeDeps(),
  );
  assertEquals(resBadDryRun.status, 400);
});

Deno.test("dry_run returns due_count without deleting or calling finalize RPC", async () => {
  const due: RetentionDueRow[] = [
    {
      object_name: "11111111-1111-1111-1111-111111111111.jpg",
      user_id: "11111111-1111-1111-1111-111111111111",
      profile_status: "approved",
      decision_at: "2026-01-01T00:00:00Z",
    },
  ];
  let removed = 0;
  let finalized = 0;

  const res = await purgeMentorIdsHandler(
    makeReq({ body: { dry_run: true, limit: 10 } }),
    makeDeps({
      listDueObjects: async (limit) => {
        assertEquals(limit, 10);
        return { data: due, error: null };
      },
      removeStorageObject: async () => {
        removed += 1;
        return { error: null };
      },
      finalizePurgeRpc: async () => {
        finalized += 1;
        return { data: null, error: null };
      },
    }),
  );

  assertEquals(res.status, 200);
  assertEquals(removed, 0);
  assertEquals(finalized, 0);
  assertEquals(await res.json(), {
    dry_run: true,
    due_count: 1,
    purged_count: 0,
    skipped_count: 0,
    failed_count: 0,
  });
});

Deno.test("purges due objects via Storage API and finalizes each deleted row", async () => {
  const due: RetentionDueRow[] = [
    {
      object_name: "11111111-1111-1111-1111-111111111111.jpg",
      user_id: "11111111-1111-1111-1111-111111111111",
      profile_status: "approved",
      decision_at: "2026-01-01T00:00:00Z",
    },
    {
      object_name: "22222222-2222-2222-2222-222222222222.jpg",
      user_id: null,
      profile_status: "orphaned",
      decision_at: "2026-01-02T00:00:00Z",
    },
  ];
  const removedNames: string[] = [];
  const finalizedNames: string[] = [];

  const res = await purgeMentorIdsHandler(
    makeReq(),
    makeDeps({
      listDueObjects: async () => ({ data: due, error: null }),
      removeStorageObject: async (name) => {
        removedNames.push(name);
        return { error: null };
      },
      finalizePurgeRpc: async (row) => {
        finalizedNames.push(row.object_name);
        return {
          data: { object_name: row.object_name, status: "purged", profile_cleared: row.user_id !== null },
          error: null,
        };
      },
    }),
  );

  assertEquals(res.status, 200);
  assertEquals(removedNames, [due[0].object_name, due[1].object_name]);
  assertEquals(finalizedNames, [due[0].object_name, due[1].object_name]);
  assertEquals(await res.json(), {
    dry_run: false,
    due_count: 2,
    purged_count: 2,
    skipped_count: 0,
    failed_count: 0,
  });
});

Deno.test("does not finalize when Storage removal fails and returns 500 on partial failure", async () => {
  const due: RetentionDueRow[] = [
    {
      object_name: "11111111-1111-1111-1111-111111111111.jpg",
      user_id: "11111111-1111-1111-1111-111111111111",
      profile_status: "approved",
      decision_at: "2026-01-01T00:00:00Z",
    },
    {
      object_name: "22222222-2222-2222-2222-222222222222.jpg",
      user_id: "22222222-2222-2222-2222-222222222222",
      profile_status: "rejected",
      decision_at: "2026-01-02T00:00:00Z",
    },
  ];
  const finalizedNames: string[] = [];

  const res = await purgeMentorIdsHandler(
    makeReq(),
    makeDeps({
      listDueObjects: async () => ({ data: due, error: null }),
      removeStorageObject: async (name) =>
        name === due[0].object_name
          ? { error: { message: "storage transient error" } }
          : { error: null },
      finalizePurgeRpc: async (row) => {
        finalizedNames.push(row.object_name);
        return {
          data: { object_name: row.object_name, status: "skipped_object_still_present", profile_cleared: false },
          error: null,
        };
      },
    }),
  );

  assertEquals(res.status, 500);
  assertEquals(finalizedNames, [due[1].object_name]);
  assertEquals(await res.json(), {
    dry_run: false,
    due_count: 2,
    purged_count: 0,
    skipped_count: 1,
    failed_count: 1,
  });
});
