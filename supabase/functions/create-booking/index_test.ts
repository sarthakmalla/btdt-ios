import { deepStrictEqual as assertEquals, ok as assertExists } from "node:assert/strict";
import {
  moderateMessage,
  parseCsvSecret,
  type ModerationOptions,
} from "../_shared/moderation.ts";
import {
  createBookingHandler,
  type CreateBookingDeps,
  type ModCreateBookingParams,
} from "./handler.ts";

const AUTH_STUDENT_ID = "11111111-1111-4111-8111-111111111111";
const FORGED_STUDENT_ID = "22222222-2222-4222-8222-222222222222";
const MENTOR_ID = "33333333-3333-4333-8333-333333333333";
const FUTURE_ISO = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();

function makeRequest(
  body: Record<string, unknown>,
  options: { method?: string; token?: string | null } = {},
): Request {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
  };
  const token = options.token === undefined ? "valid-jwt-token" : options.token;
  if (token !== null) {
    headers["Authorization"] = `Bearer ${token}`;
  }
  return new Request("https://example.supabase.co/functions/v1/create-booking", {
    method: options.method ?? "POST",
    headers,
    body: (options.method ?? "POST") === "POST" ? JSON.stringify(body) : undefined,
  });
}

function makeDeps(overrides: Partial<CreateBookingDeps> = {}): {
  deps: CreateBookingDeps;
  rpcCalls: ModCreateBookingParams[];
} {
  const rpcCalls: ModCreateBookingParams[] = [];
  const deps: CreateBookingDeps = {
    getUser: async (token: string) => {
      if (token === "valid-jwt-token") {
        return { user: { id: AUTH_STUDENT_ID }, error: null };
      }
      return { user: null, error: { message: "Invalid JWT" } };
    },
    moderate: (text: string, opts?: ModerationOptions) => moderateMessage(text, opts),
    moderationOptions: {
      blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
      blockedTerms: [],
    },
    createBooking: async (params: ModCreateBookingParams) => {
      rpcCalls.push(params);
      return {
        data: {
          id: "44444444-4444-4444-8444-444444444444",
          student_id: params.p_student_id,
          mentor_id: params.p_mentor_id,
          tier: params.p_tier,
          price_eur: params.p_price_eur,
          status: "pending",
          scheduled_at: params.p_scheduled_at,
          completed_at: null,
          slot_label: params.p_slot_label,
          notes: params.p_notes,
          created_at: new Date().toISOString(),
        },
        error: null,
      };
    },
    ...overrides,
  };
  return { deps, rpcCalls };
}

Deno.test("create-booking: blocks PII (email) in notes with 422 { code: pii_contact }", async () => {
  const { deps, rpcCalls } = makeDeps();
  const req = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "1-on-1 Video Call",
    scheduled_at: FUTURE_ISO,
    slot_label: "Mon 14:00 CET",
    notes: "Please email me at alex.mueller@gmail.com before the call",
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 422);
  assertEquals(await res.json(), { code: "pii_contact" });
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: blocks PII (phone & blocked domain) in slot_label with 422 { code: pii_contact }", async () => {
  const { deps, rpcCalls } = makeDeps();

  const phoneReq = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "1-on-1 Video Call",
    scheduled_at: FUTURE_ISO,
    slot_label: "+49 170 1234567",
    notes: "Excited to discuss TUM admission",
  });
  const phoneRes = await createBookingHandler(phoneReq, deps);
  assertEquals(phoneRes.status, 422);
  assertEquals(await phoneRes.json(), { code: "pii_contact" });

  const domainReq = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "1-on-1 Video Call",
    scheduled_at: FUTURE_ISO,
    slot_label: "Ping me at t.me/myhandle",
    notes: "Excited to discuss TUM admission",
  });
  const domainRes = await createBookingHandler(domainReq, deps);
  assertEquals(domainRes.status, 422);
  assertEquals(await domainRes.json(), { code: "pii_contact" });
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: blocks profanity in notes with 422 { code: profanity }", async () => {
  const { deps, rpcCalls } = makeDeps();
  const req = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
    slot_label: "Anytime this week",
    notes: "This application process is fucking ridiculous",
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 422);
  assertEquals(await res.json(), { code: "profanity" });
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: blocks profanity in slot_label with 422 { code: profanity }", async () => {
  const { deps, rpcCalls } = makeDeps();
  const req = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
    slot_label: "shit morning slot",
    notes: "Need help with housing",
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 422);
  assertEquals(await res.json(), { code: "profanity" });
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: ignores forged student_id in body and binds JWT uid", async () => {
  const { deps, rpcCalls } = makeDeps();
  const req = makeRequest({
    student_id: FORGED_STUDENT_ID,
    mentor_id: MENTOR_ID,
    tier: "1-on-1 Video Call",
    price_eur: 0,
    status: "confirmed",
    scheduled_at: FUTURE_ISO,
    slot_label: "Tue 16:00 CET",
    notes: "Looking forward to discussing Munich student visas",
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 201);
  const body = await res.json();
  assertExists(body.id);
  assertEquals(body.student_id, AUTH_STUDENT_ID);
  assertEquals(body.status, "pending");
  assertEquals(body.price_eur, 0);
  assertEquals(rpcCalls.length, 1);
  assertEquals(rpcCalls[0].p_student_id, AUTH_STUDENT_ID);
  assertEquals(rpcCalls[0].p_mentor_id, MENTOR_ID);
  assertEquals(rpcCalls[0].p_price_eur, 0);
});

Deno.test("create-booking: rejects missing or invalid JWT with 401", async () => {
  const { deps, rpcCalls } = makeDeps();

  const missingRes = await createBookingHandler(
    makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A" }, { token: null }),
    deps,
  );
  assertEquals(missingRes.status, 401);

  const invalidRes = await createBookingHandler(
    makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A" }, { token: "bad-token" }),
    deps,
  );
  assertEquals(invalidRes.status, 401);
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: fails closed with 503 when moderation engine errors", async () => {
  const { deps, rpcCalls } = makeDeps({
    moderate: async () => {
      throw new Error("simulated moderation crash");
    },
  });
  const req = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
    slot_label: "Flexible",
    notes: "Clean question about coursework",
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 503);
  assertEquals(await res.json(), { code: "moderation_unavailable" });
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: rejects non-zero price_eur, self-booking, and maps overlap 23P01 to 409", async () => {
  const { deps, rpcCalls } = makeDeps({
    createBooking: async (params) => {
      rpcCalls.push(params);
      return {
        data: null,
        error: { code: "23P01", message: "Requested time overlaps an existing booking" },
      };
    },
  });

  const paidRes = await createBookingHandler(
    makeRequest({
      mentor_id: MENTOR_ID,
      tier: "Async Q&A",
      price_eur: 99,
      notes: "Clean note",
    }),
    deps,
  );
  assertEquals(paidRes.status, 400);

  const selfRes = await createBookingHandler(
    makeRequest({
      mentor_id: AUTH_STUDENT_ID,
      tier: "Async Q&A",
      notes: "Clean note",
    }),
    deps,
  );
  assertEquals(selfRes.status, 400);
  assertEquals(rpcCalls.length, 0);

  const overlapRes = await createBookingHandler(
    makeRequest({
      mentor_id: MENTOR_ID,
      tier: "1-on-1 Video Call",
      scheduled_at: FUTURE_ISO,
      slot_label: "Wed 10:00 CET",
      notes: "Clean note",
    }),
    deps,
  );
  assertEquals(overlapRes.status, 409);
  assertEquals(rpcCalls.length, 1);
});

Deno.test("create-booking: maps RPC rate-limit P0429 to HTTP 429 { code: rate_limited }", async () => {
  const { deps } = makeDeps({
    createBooking: async () => ({
      data: null,
      error: { code: "P0429", message: "Rate limit exceeded: maximum 10 bookings per hour" },
    }),
  });

  const res = await createBookingHandler(
    makeRequest({
      mentor_id: MENTOR_ID,
      tier: "Async Q&A",
      slot_label: "Flexible",
      notes: "Clean question",
    }),
    deps,
  );
  assertEquals(res.status, 429);
  assertEquals(await res.json(), {
    error: "Too many booking requests",
    code: "rate_limited",
  });
});

Deno.test("create-booking: rejects oversized request body (>16 KB) with HTTP 413 before JSON parse", async () => {
  const { deps, rpcCalls } = makeDeps();
  const hugePayload = JSON.stringify({
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
    notes: "a".repeat(20_000),
  });

  // Streamed body without Content-Length header to prove byte cap runs during streaming
  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      const encoded = new TextEncoder().encode(hugePayload);
      controller.enqueue(encoded.subarray(0, 10_000));
      controller.enqueue(encoded.subarray(10_000));
      controller.close();
    },
  });

  const req = new Request("https://example.supabase.co/functions/v1/create-booking", {
    method: "POST",
    headers: {
      Authorization: "Bearer valid-jwt-token",
      "Content-Type": "application/json",
    },
    body: stream,
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 413);
  assertEquals(rpcCalls.length, 0);
});
