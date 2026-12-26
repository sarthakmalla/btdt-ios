import type { SupabaseClient } from "@supabase/supabase-js";
import {
  createSendChatMessageHandler,
  createSupabaseDeps,
  validateChatAttachmentUrl,
  type InsertMessageInput,
  type SendChatMessageDeps,
} from "./index.ts";
import {
  moderateLayer1,
  moderateWithOpenAi,
  type ModerationOptions,
} from "../_shared/moderation.ts";

function makeMockOpenAiFetch(flagged = false, status = 200): typeof fetch {
  return async (_input, _init) =>
    new Response(JSON.stringify({ results: [{ flagged }] }), {
      status,
      headers: { "Content-Type": "application/json" },
    });
}

const USER_UID = "11111111-1111-4111-8111-111111111111";
const OTHER_UID = "22222222-2222-4222-8222-222222222222";
const THIRD_UID = "33333333-3333-4333-8333-333333333333";
const ORIGIN = "https://example.supabase.co";

function assertEquals<T>(actual: T, expected: T, msg?: string): void {
  if (actual !== expected) {
    throw new Error(
      `${msg ? msg + ": " : ""}expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`,
    );
  }
}

function makeRequest(body: Record<string, unknown>, token = "valid-jwt"): Request {
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (token) headers["Authorization"] = `Bearer ${token}`;
  return new Request(`${ORIGIN}/functions/v1/send-chat-message`, {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
}

function makeDeps(overrides: Partial<SendChatMessageDeps> = {}): {
  deps: SendChatMessageDeps;
  inserted: InsertMessageInput[];
} {
  const inserted: InsertMessageInput[] = [];
  const deps: SendChatMessageDeps = {
    allowedStorageOrigin: ORIGIN,
    verifyJwt: async (token) => (token === "valid-jwt" ? USER_UID : null),
    checkBurstLimit: () => true,
    isApprovedParticipant: async (_uid, _kind, _targetId) => true,
    checkRateLimit: async (_uid, _kind) => true,
    moderate: moderateLayer1,
    moderateLayer2: (input) =>
      moderateWithOpenAi(input, {
        openAiApiKey: "test-openai-key",
        fetchFn: makeMockOpenAiFetch(false),
      }),
    createSignedImageUrl: async (storagePath) =>
      `${ORIGIN}/storage/v1/object/sign/chat-attachments/${storagePath}?token=test-sig`,
    insertMessage: async (input) => {
      inserted.push(input);
      return {
        id: "msg-001",
        ...input,
        created_at: "2026-12-15T00:00:00Z",
      };
    },
    ...overrides,
  };
  return { deps, inserted };
}

Deno.test("B-19a: phone number in text returns 422 pii_contact and does not insert", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Call me at +49 176 12345678" }),
  );
  const json = await res.json();
  assertEquals(res.status, 422);
  assertEquals(json.code, "pii_contact");
  assertEquals(inserted.length, 0);
});

Deno.test("B-19b: email address in text returns 422 pii_contact and does not insert", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Email me at sarah.miller@gmail.com" }),
  );
  const json = await res.json();
  assertEquals(res.status, 422);
  assertEquals(json.code, "pii_contact");
  assertEquals(inserted.length, 0);
});

Deno.test("B-19c: Instagram handle in text returns 422 pii_contact and does not insert", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({ kind: "group", target_id: "group-1", text: "Add me on IG @john_doe99" }),
  );
  const json = await res.json();
  assertEquals(res.status, 422);
  assertEquals(json.code, "pii_contact");
  assertEquals(inserted.length, 0);
});

Deno.test("B-20: profanity in text returns 422 profanity and does not insert", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "You are a fucking idiot" }),
  );
  const json = await res.json();
  assertEquals(res.status, 422);
  assertEquals(json.code, "profanity");
  assertEquals(inserted.length, 0);
});

Deno.test("B-21: forged sender_id in body is ignored; JWT uid is used for insert", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      sender_id: OTHER_UID,
      text: "Hey, can we discuss the TUM MSc application tomorrow at 3pm?",
    }),
  );
  const json = await res.json();
  assertEquals(res.status, 201);
  assertEquals(inserted.length, 1);
  assertEquals(inserted[0].sender_id, USER_UID);
  assertEquals(json.message.sender_id, USER_UID);
});

Deno.test("B-22: non-participant returns 403 and does not insert", async () => {
  const { deps, inserted } = makeDeps({
    isApprovedParticipant: async () => false,
  });
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({
      kind: "group",
      target_id: "group-1",
      text: "Hello everyone in the group!",
    }),
  );
  assertEquals(res.status, 403);
  assertEquals(inserted.length, 0);
});

Deno.test("fail-closed: moderation exception blocks send with 503 and does not insert", async () => {
  const { deps, inserted } = makeDeps({
    moderate: async () => {
      throw new Error("simulated moderation crash");
    },
  });
  const handler = createSendChatMessageHandler(deps);
  const res = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Clean text during outage",
    }),
  );
  const json = await res.json();
  assertEquals(res.status, 503);
  assertEquals(json.code, "moderation_unavailable");
  assertEquals(inserted.length, 0);
});

Deno.test("missing or invalid JWT returns 401 and does not insert", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);
  const resNoAuth = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Hi" }, ""),
  );
  const resBadAuth = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Hi" }, "bad-jwt"),
  );
  assertEquals(resNoAuth.status, 401);
  assertEquals(resBadAuth.status, 401);
  assertEquals(inserted.length, 0);
});

Deno.test("happy path: clean text and own-folder attachment return 201 with message", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);

  const dmRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Hi Sarah, I applied to ETH Zurich for Computer Science.",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/campus_map.png`,
    }),
  );
  const dmJson = await dmRes.json();
  assertEquals(dmRes.status, 201);
  assertEquals(dmJson.message.id, "msg-001");
  assertEquals(dmJson.message.kind, "dm");

  const groupRes = await handler(
    makeRequest({
      kind: "group",
      target_id: "group-1",
      text: "Let's meet at 3.30pm for the assessment assignment in Scunthorpe.",
    }),
  );
  const groupJson = await groupRes.json();
  assertEquals(groupRes.status, 201);
  assertEquals(groupJson.message.kind, "group");
  assertEquals(inserted.length, 2);
});

Deno.test("R-1 F2: obfuscated contact info and profanity are blocked with 422", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);

  const piiCases = [
    "reach me: sarah [at] gmail [dot] com",
    "sarah.miller at gmail dot com",
    "sarah (at) gmail (dot) com",
    "https://instagram.com/john.doe99",
    "+49-176-12345678",
    "reach me at sarah@gm\u0430il.com",
  ];
  for (const text of piiCases) {
    const res = await handler(makeRequest({ kind: "dm", target_id: "thread-1", text }));
    const json = await res.json();
    assertEquals(res.status, 422, `pii case failed: ${text}`);
    assertEquals(json.code, "pii_contact", `pii code failed: ${text}`);
  }

  const profanityCases = [
    "f u c k you",
    "f\u200buck you",
  ];
  for (const text of profanityCases) {
    const res = await handler(makeRequest({ kind: "dm", target_id: "thread-1", text }));
    const json = await res.json();
    assertEquals(res.status, 422, `profanity case failed: ${text}`);
    assertEquals(json.code, "profanity", `profanity code failed: ${text}`);
  }

  assertEquals(inserted.length, 0);
});

Deno.test("R-1 F2: secret-configured external domain/term blocklists block off-platform links and extra terms", async () => {
  const { deps, inserted } = makeDeps({
    moderate: (text) =>
      moderateLayer1(text, {
        blockedDomains: ["wa.me", "t.me", "discord.gg"],
        blockedTerms: ["arschloch"],
      }),
  });
  const handler = createSendChatMessageHandler(deps);

  for (const text of ["continue on wa.me/4917612345678 please", "t.me/johndoe99", "discord.gg/abcdef"]) {
    const res = await handler(makeRequest({ kind: "dm", target_id: "thread-1", text }));
    const json = await res.json();
    assertEquals(res.status, 422, `domain case failed: ${text}`);
    assertEquals(json.code, "pii_contact");
  }

  const resTerm = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Du Arschloch!" }),
  );
  const jsonTerm = await resTerm.json();
  assertEquals(resTerm.status, 422);
  assertEquals(jsonTerm.code, "profanity");
  assertEquals(inserted.length, 0);
});

Deno.test("R-1 F3: PII in image_url or pdf_url basename is blocked with 422 pii_contact", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);

  const resImg = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/call-017612345678.png`,
    }),
  );
  assertEquals(resImg.status, 422);
  assertEquals((await resImg.json()).code, "pii_contact");

  const resPdf = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      pdf_name: "notes.pdf",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/017612345678.pdf`,
    }),
  );
  assertEquals(resPdf.status, 422);
  assertEquals((await resPdf.json()).code, "pii_contact");

  const resPdfName = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      pdf_name: "sarah.miller@gmail.com.pdf",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/doc.pdf`,
    }),
  );
  assertEquals(resPdfName.status, 422);
  assertEquals((await resPdfName.json()).code, "pii_contact");

  assertEquals(inserted.length, 0);
});

Deno.test("R-1 F4: attachment URL validator mirrors migration 022 and fails closed on missing origin", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);

  const badUrls = [
    `${ORIGIN}/storage/v1/object/public/chat-attachments/${USER_UID}/x.png`,
    `${ORIGIN}/storage/v1/object/sign/chat-attachments/${USER_UID}/x.png?token=abc`,
    `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/sub/nested/x.png`,
    `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/x.png?token=abc`,
    `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${OTHER_UID}/photo.png`,
    `https://evil.example.com/storage/v1/object/authenticated/chat-attachments/${USER_UID}/x.png`,
    `${ORIGIN}/storage/v1/object/authenticated/mentor-ids/${USER_UID}/id.png`,
  ];

  for (const image_url of badUrls) {
    const res = await handler(
      makeRequest({ kind: "dm", target_id: "thread-1", text: "look", image_url }),
    );
    assertEquals(res.status, 400, `expected 400 for ${image_url}`);
  }

  // Missing pdf_name with pdf_url -> 400
  const resNoName = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/doc.pdf`,
    }),
  );
  assertEquals(resNoName.status, 400);

  // Undefined allowedOrigin fails closed
  const noOrigin = validateChatAttachmentUrl(
    `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/doc.png`,
    undefined,
    USER_UID,
  );
  assertEquals(noOrigin.valid, false);
  assertEquals(inserted.length, 0);
});

Deno.test("R-1 F5: burst limit runs pre-body-parse & pre-authz; oversized body returns 413; DB rate limit returns 429", async () => {
  let authzCalls = 0;
  const { deps: burstDeps } = makeDeps({
    checkBurstLimit: () => false,
    isApprovedParticipant: async () => {
      authzCalls++;
      return false;
    },
  });
  const burstHandler = createSendChatMessageHandler(burstDeps);
  const resBurst = await burstHandler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "spam" }),
  );
  assertEquals(resBurst.status, 429);
  assertEquals(authzCalls, 0);

  const { deps: sizeDeps } = makeDeps();
  const sizeHandler = createSendChatMessageHandler(sizeDeps);
  const resTooLarge = await sizeHandler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "a".repeat(20_000) }),
  );
  assertEquals(resTooLarge.status, 413);

  const { deps: dbLimitDeps, inserted } = makeDeps({
    checkRateLimit: async () => false,
  });
  const dbLimitHandler = createSendChatMessageHandler(dbLimitDeps);
  const resDbLimit = await dbLimitHandler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Hello again" }),
  );
  assertEquals(resDbLimit.status, 429);
  assertEquals(inserted.length, 0);
});

Deno.test("R-1 F7: group text > 2000 chars returns 400 while DM <= 4000 chars returns 201", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);

  const longClean = "hello ".repeat(500).trim(); // ~3000 chars
  const resGroup = await handler(
    makeRequest({ kind: "group", target_id: "group-1", text: longClean }),
  );
  assertEquals(resGroup.status, 400);
  assertEquals(inserted.length, 0);

  const resDm = await handler(
    makeRequest({ kind: "dm", target_id: "thread-1", text: longClean }),
  );
  assertEquals(resDm.status, 201);
  assertEquals(inserted.length, 1);
});

// Fake SupabaseClient exercising the REAL createSupabaseDeps authz, rate-limit, and RPC logic (R-1 F8).
function makeFakeSupabaseClient(config: {
  jwtUsers?: Record<string, string>;
  profiles?: Record<string, { status: string } | "error">;
  threads?: Record<string, { student_id: string; mentor_id: string } | "error">;
  memberships?: Record<string, { status: string } | "error">;
  recentCount?: number | "error";
  rpcResult?: { data: unknown; error: unknown };
}): SupabaseClient {
  const client = {
    auth: {
      getUser: async (token: string) => {
        const id = config.jwtUsers?.[token];
        return id ? { data: { user: { id } }, error: null } : { data: { user: null }, error: null };
      },
    },
    from: (table: string) => {
      const filters: Record<string, string> = {};
      const builder = {
        select: (_cols: string, _opts?: Record<string, unknown>) => builder,
        eq: (col: string, val: string) => {
          filters[col] = val;
          return builder;
        },
        gte: (_col: string, _val: string) => {
          if (config.recentCount === "error") {
            return Promise.resolve({ count: null, error: new Error("count failed") });
          }
          return Promise.resolve({ count: config.recentCount ?? 0, error: null });
        },
        maybeSingle: async () => {
          if (table === "profiles") {
            const row = config.profiles?.[filters.id];
            if (row === "error") return { data: null, error: new Error("profile db error") };
            return { data: row ?? null, error: null };
          }
          if (table === "chat_threads") {
            const row = config.threads?.[filters.id];
            if (row === "error") return { data: null, error: new Error("thread db error") };
            return { data: row ?? null, error: null };
          }
          if (table === "group_memberships") {
            const row = config.memberships?.[`${filters.group_id}:${filters.user_id}`];
            if (row === "error") return { data: null, error: new Error("membership db error") };
            return { data: row ?? null, error: null };
          }
          return { data: null, error: null };
        },
      };
      return builder;
    },
    rpc: async (_fn: string, params: Record<string, unknown>) => {
      if (config.rpcResult) return config.rpcResult;
      return { data: { id: "db-msg-1", ...params }, error: null };
    },
  };
  return client as unknown as SupabaseClient;
}

Deno.test("R-1 F8: real createSupabaseDeps enforces pending/rejected/other-party/membership/fail-closed gates", async () => {
  const fakeAdmin = makeFakeSupabaseClient({
    jwtUsers: {
      "tok-approved": USER_UID,
      "tok-pending": OTHER_UID,
      "tok-third": THIRD_UID,
    },
    profiles: {
      [USER_UID]: { status: "approved" },
      [OTHER_UID]: { status: "pending" },
      [THIRD_UID]: { status: "approved" },
    },
    threads: {
      "thread-with-pending": { student_id: USER_UID, mentor_id: OTHER_UID },
      "thread-approved": { student_id: USER_UID, mentor_id: THIRD_UID },
    },
    memberships: {
      [`group-1:${USER_UID}`]: { status: "approved" },
      [`group-1:${THIRD_UID}`]: { status: "pending" },
    },
  });

  const testModOpts: ModerationOptions = {
    openAiApiKey: "test-openai-key",
    fetchFn: makeMockOpenAiFetch(false),
  };
  const deps = createSupabaseDeps(fakeAdmin, ORIGIN, testModOpts);
  deps.checkBurstLimit = () => true;
  const handler = createSendChatMessageHandler(deps);

  // Pending sender -> 403
  const resPending = await handler(
    makeRequest({ kind: "dm", target_id: "thread-with-pending", text: "Hi" }, "tok-pending"),
  );
  assertEquals(resPending.status, 403);

  // Approved sender DMing pending counterpart -> 403
  const resOtherPending = await handler(
    makeRequest({ kind: "dm", target_id: "thread-with-pending", text: "Hi" }, "tok-approved"),
  );
  assertEquals(resOtherPending.status, 403);

  // Approved non-participant in DM -> 403
  const resNonPart = await handler(
    makeRequest({ kind: "dm", target_id: "thread-with-pending", text: "Hi" }, "tok-third"),
  );
  assertEquals(resNonPart.status, 403);

  // Approved DM participant with approved counterpart -> 201
  const resDmOk = await handler(
    makeRequest({ kind: "dm", target_id: "thread-approved", text: "Hi there!" }, "tok-approved"),
  );
  assertEquals(resDmOk.status, 201);

  // Pending group member -> 403; approved group member -> 201
  const resGrpPending = await handler(
    makeRequest({ kind: "group", target_id: "group-1", text: "Hi group" }, "tok-third"),
  );
  assertEquals(resGrpPending.status, 403);

  const resGrpOk = await handler(
    makeRequest({ kind: "group", target_id: "group-1", text: "Hi group" }, "tok-approved"),
  );
  assertEquals(resGrpOk.status, 201);

  // DB error on profile lookup fails closed with 500
  const errAdmin = makeFakeSupabaseClient({
    jwtUsers: { "tok-approved": USER_UID },
    profiles: { [USER_UID]: "error" },
  });
  const errDeps = createSupabaseDeps(errAdmin, ORIGIN, testModOpts);
  errDeps.checkBurstLimit = () => true;
  const resDbErr = await createSendChatMessageHandler(errDeps)(
    makeRequest({ kind: "dm", target_id: "thread-approved", text: "Hi" }, "tok-approved"),
  );
  assertEquals(resDbErr.status, 500);

  // Array RPC payload fails closed with 500 (must return single object)
  const badRpcAdmin = makeFakeSupabaseClient({
    jwtUsers: { "tok-approved": USER_UID },
    profiles: { [USER_UID]: { status: "approved" }, [THIRD_UID]: { status: "approved" } },
    threads: { "thread-approved": { student_id: USER_UID, mentor_id: THIRD_UID } },
    rpcResult: { data: [{ id: "array-not-object" }], error: null },
  });
  const badRpcDeps = createSupabaseDeps(badRpcAdmin, ORIGIN, testModOpts);
  badRpcDeps.checkBurstLimit = () => true;
  const resBadRpc = await createSendChatMessageHandler(badRpcDeps)(
    makeRequest({ kind: "dm", target_id: "thread-approved", text: "Hi" }, "tok-approved"),
  );
  assertEquals(resBadRpc.status, 500);
});

Deno.test("Layer 2 OpenAI: Layer 1 PII block short-circuits before OpenAI or image signing", async () => {
  let openAiCalls = 0;
  let signedCalls = 0;
  const { deps, inserted } = makeDeps({
    createSignedImageUrl: async () => {
      signedCalls++;
      return `${ORIGIN}/storage/v1/object/sign/chat-attachments/${USER_UID}/photo.jpg?token=sig`;
    },
    moderateLayer2: (input) => {
      openAiCalls++;
      return moderateWithOpenAi(input, {
        openAiApiKey: "test-openai-key",
        fetchFn: makeMockOpenAiFetch(false),
      });
    },
  });

  const res = await createSendChatMessageHandler(deps)(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Reach me at sarah@gmail.com",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/photo.jpg`,
    }),
  );
  assertEquals(res.status, 422);
  assertEquals((await res.json()).code, "pii_contact");
  assertEquals(openAiCalls, 0);
  assertEquals(signedCalls, 0);
  assertEquals(inserted.length, 0);
});

Deno.test("Layer 2 OpenAI: flagged text returns 422 unsafe_content and does not insert", async () => {
  let capturedBody: Record<string, unknown> | null = null;
  const { deps, inserted } = makeDeps({
    moderateLayer2: (input) =>
      moderateWithOpenAi(input, {
        openAiApiKey: "test-openai-key",
        fetchFn: async (_url, init) => {
          capturedBody = JSON.parse(String(init?.body ?? "{}"));
          return new Response(JSON.stringify({ results: [{ flagged: true }] }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          });
        },
      }),
  });

  const res = await createSendChatMessageHandler(deps)(
    makeRequest({ kind: "dm", target_id: "thread-1", text: "Subtle threat message" }),
  );
  assertEquals(res.status, 422);
  assertEquals((await res.json()).code, "unsafe_content");
  assertEquals(inserted.length, 0);
  assertEquals(capturedBody?.["model"], "omni-moderation-latest");
});

Deno.test("Layer 2 OpenAI: image-only DM signs validated path and blocks flagged image with 422 unsafe_content", async () => {
  const signedPaths: string[] = [];
  let sentInputs: unknown[] = [];
  const { deps, inserted } = makeDeps({
    createSignedImageUrl: async (path) => {
      signedPaths.push(path);
      return `${ORIGIN}/storage/v1/object/sign/chat-attachments/${path}?token=short-sig`;
    },
    moderateLayer2: (input) =>
      moderateWithOpenAi(input, {
        openAiApiKey: "test-openai-key",
        fetchFn: async (_url, init) => {
          const parsed = JSON.parse(String(init?.body ?? "{}"));
          sentInputs = parsed.input ?? [];
          return new Response(JSON.stringify({ results: [{ flagged: true }] }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          });
        },
      }),
  });

  const res = await createSendChatMessageHandler(deps)(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/unsafe_img.jpg`,
    }),
  );
  assertEquals(res.status, 422);
  assertEquals((await res.json()).code, "unsafe_content");
  assertEquals(signedPaths.length, 1);
  assertEquals(signedPaths[0], `${USER_UID}/unsafe_img.jpg`);
  assertEquals(sentInputs.length, 1);
  assertEquals((sentInputs[0] as { type?: string }).type, "image_url");
  assertEquals(inserted.length, 0);
});

Deno.test("Layer 2 OpenAI: missing key, upstream 500, timeout, malformed JSON, and signing failure all fail closed with 503", async () => {
  // 1. Missing OPENAI_API_KEY
  {
    const { deps, inserted } = makeDeps({
      moderateLayer2: (input) => moderateWithOpenAi(input, { openAiApiKey: "" }),
    });
    const res = await createSendChatMessageHandler(deps)(
      makeRequest({ kind: "dm", target_id: "thread-1", text: "Hello campus" }),
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(inserted.length, 0);
  }

  // 2. Upstream 500
  {
    const { deps, inserted } = makeDeps({
      moderateLayer2: (input) =>
        moderateWithOpenAi(input, {
          openAiApiKey: "test-openai-key",
          fetchFn: makeMockOpenAiFetch(false, 500),
        }),
    });
    const res = await createSendChatMessageHandler(deps)(
      makeRequest({ kind: "dm", target_id: "thread-1", text: "Hello campus" }),
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(inserted.length, 0);
  }

  // 3. Timeout aborts cleanly and fails closed with 503
  {
    const { deps, inserted } = makeDeps({
      moderateLayer2: (input) =>
        moderateWithOpenAi(input, {
          openAiApiKey: "test-openai-key",
          openAiTimeoutMs: 25,
          fetchFn: (_url, init) =>
            new Promise((_resolve, reject) => {
              init?.signal?.addEventListener("abort", () =>
                reject(new DOMException("Aborted", "AbortError")),
              );
            }),
        }),
    });
    const res = await createSendChatMessageHandler(deps)(
      makeRequest({ kind: "dm", target_id: "thread-1", text: "Hello campus" }),
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(inserted.length, 0);
  }

  // 4. Malformed OpenAI payload or results.length !== 1 (R-1 F2) fails closed with 503
  for (const badPayload of [
    { results: [{}] },
    { results: [] },
    { results: [{ flagged: false }, { flagged: false }] },
  ]) {
    const { deps, inserted } = makeDeps({
      moderateLayer2: (input) =>
        moderateWithOpenAi(input, {
          openAiApiKey: "test-openai-key",
          fetchFn: async () =>
            new Response(JSON.stringify(badPayload), {
              status: 200,
              headers: { "Content-Type": "application/json" },
            }),
        }),
    });
    const res = await createSendChatMessageHandler(deps)(
      makeRequest({ kind: "dm", target_id: "thread-1", text: "Hello campus" }),
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(inserted.length, 0);
  }

  // 5. Image signed URL failure fails closed with 503 without calling OpenAI
  {
    let openAiCalls = 0;
    const { deps, inserted } = makeDeps({
      createSignedImageUrl: async () => null,
      moderateLayer2: async () => {
        openAiCalls++;
        return { allowed: true };
      },
    });
    const res = await createSendChatMessageHandler(deps)(
      makeRequest({
        kind: "dm",
        target_id: "thread-1",
        text: "See photo",
        image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/missing.jpg`,
      }),
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(openAiCalls, 0);
    assertEquals(inserted.length, 0);
  }
});

Deno.test("Phone backstop: blocks international & spaced phones while allowing dates, prices, postcodes, and UUID filenames", async () => {
  const { deps, inserted } = makeDeps();
  const handler = createSendChatMessageHandler(deps);

  for (const text of [
    "Call me at +49 176 12345678",
    "My number is 0 1 7 6 1 2 3 4 5 6 7 8",
    "Reach me at (415) 555-2671",
    "WhatsApp 0048 512 345 678",
    "a017612345678",
    "x4155552671",
    "0176_1234_5678",
  ]) {
    const res = await handler(makeRequest({ kind: "dm", target_id: "thread-1", text }));
    assertEquals(res.status, 422, `expected 422 for phone: ${text}`);
    assertEquals((await res.json()).code, "pii_contact");
  }

  // R-1 F1: letter-prefixed phone inside attachment filename must also be blocked
  const letterPrefixFileRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "see photo",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/a017612345678.jpg`,
    }),
  );
  assertEquals(letterPrefixFileRes.status, 422);
  assertEquals((await letterPrefixFileRes.json()).code, "pii_contact");
  assertEquals(inserted.length, 0);

  // Clean student messages with dates, postcodes, prices, and UUID image filename must pass
  const cleanRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Let's meet on 2026-12-15 at 14:30 in room 304, postcode 10115 (rent is 850 EUR)",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/11111111-2222-4333-8444-555555555555_campus.jpg`,
    }),
  );
  assertEquals(cleanRes.status, 201);
  assertEquals(inserted.length, 1);
});

Deno.test("send-chat-message: blocks spaced-out provider and split-field PII across text + pdf_name", async () => {
  const { deps, inserted } = makeDeps({
    moderate: (text) =>
      moderateLayer1(text, {
        blockedDomains: ["wa.me", "t.me", "discord.gg"],
        blockedTerms: ["whatsapp", "telegram"],
      }),
  });
  const handler = createSendChatMessageHandler(deps);

  // 1. Spaced-out provider in text
  const spacedRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Reach me on w h a t s a p p",
    }),
  );
  assertEquals(spacedRes.status, 422);

  // 2. Split email across text + pdf_name
  const splitEmailRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Send docs to alice@",
      pdf_name: "gmail.com.pdf",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/doc.pdf`,
    }),
  );
  assertEquals(splitEmailRes.status, 422);
  assertEquals((await splitEmailRes.json()).code, "pii_contact");

  // 3. Split phone across text + pdf_name
  const splitPhoneRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Call +49 176",
      pdf_name: "12345678.pdf",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/doc2.pdf`,
    }),
  );
  assertEquals(splitPhoneRes.status, 422);
  assertEquals((await splitPhoneRes.json()).code, "pii_contact");
  assertEquals(inserted.length, 0);

  // 4. Clean text + clean pdf_name still succeeds
  const cleanRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Here is my TU Munich 2026 checklist",
      pdf_name: "visa-checklist.pdf",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${USER_UID}/checklist.pdf`,
    }),
  );
  assertEquals(cleanRes.status, 201);
  assertEquals(inserted.length, 1);
});

Deno.test("CRITICAL-1: uppercase UUID folder in image_url or pdf_url returns 400 and never signs/inserts", async () => {
  const hexUid = "a1b2c3d4-1111-4111-8111-abcdef123456";
  const upperUid = hexUid.toUpperCase();
  const signedPaths: string[] = [];
  const { deps, inserted } = makeDeps({
    verifyJwt: async () => hexUid,
    createSignedImageUrl: async (objectPath) => {
      signedPaths.push(objectPath);
      return `${ORIGIN}/storage/v1/object/sign/chat-attachments/${objectPath}?token=sig`;
    },
  });
  const handler = createSendChatMessageHandler(deps);

  // 1. Uppercase folder in image_url must be rejected (400) before signing or inserting
  const upperImgRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      image_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${upperUid}/photo.jpg`,
    }),
  );
  assertEquals(upperImgRes.status, 400);
  assertEquals(signedPaths.length, 0);
  assertEquals(inserted.length, 0);

  // 2. Uppercase folder in pdf_url must also be rejected (400)
  const upperPdfRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      pdf_name: "guide.pdf",
      pdf_url: `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${upperUid}/guide.pdf`,
    }),
  );
  assertEquals(upperPdfRes.status, 400);
  assertEquals(inserted.length, 0);

  // 3. Happy path: exact lowercase folder signs and inserts the identical object path
  const lowerUrl = `${ORIGIN}/storage/v1/object/authenticated/chat-attachments/${hexUid}/photo.jpg`;
  const okRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "",
      image_url: lowerUrl,
    }),
  );
  assertEquals(okRes.status, 201);
  assertEquals(signedPaths.length, 1);
  assertEquals(signedPaths[0], `${hexUid}/photo.jpg`);
  assertEquals(inserted.length, 1);
  assertEquals(inserted[0].image_url, lowerUrl);
});

Deno.test("HIGH-3: invisible nonspacing marks (\\p{Mn}) and multi-char phone separators are blocked", async () => {
  const { deps, inserted } = makeDeps({
    moderate: (text) =>
      moderateLayer1(text, {
        blockedDomains: ["t.me", "wa.me", "instagram.com"],
        blockedTerms: ["whatsapp", "telegram"],
      }),
  });
  const handler = createSendChatMessageHandler(deps);

  const evasions: Array<{ text: string; expectedCode: string }> = [
    { text: "Reach me at alice\u034F@gmail\u034F.com", expectedCode: "pii_contact" },
    { text: "Hit me up on w\uFE0Fh\uFE0Fa\uFE0Ft\uFE0Fs\uFE0Fa\uFE0Fp\uFE0Fp", expectedCode: "profanity" },
    { text: "Join t\u034F.m\u034Fe/groupchat", expectedCode: "pii_contact" },
    { text: "Call +49\u034F 176\u034F 12345678", expectedCode: "pii_contact" },
    { text: "Call +49 (176) 12345678", expectedCode: "pii_contact" },
    { text: "Call +49  176  12345678", expectedCode: "pii_contact" },
    { text: "My number is 0176, 1234, 5678", expectedCode: "pii_contact" },
  ];

  for (const { text, expectedCode } of evasions) {
    const res = await handler(
      makeRequest({ kind: "dm", target_id: "thread-1", text }),
    );
    assertEquals(res.status, 422, `expected 422 for evasion: ${JSON.stringify(text)}`);
    assertEquals((await res.json()).code, expectedCode);
  }
  assertEquals(inserted.length, 0);

  // Happy path: accented European words & dates remain allowed
  const okRes = await handler(
    makeRequest({
      kind: "dm",
      target_id: "thread-1",
      text: "Grüße aus München! Café near Universität on 2026-12-15, rent 850 EUR.",
    }),
  );
  assertEquals(okRes.status, 201);
  assertEquals(inserted.length, 1);
});
