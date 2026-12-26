import { deepStrictEqual as assertEquals, ok as assertExists } from "node:assert/strict";
import {
  moderateLayer1,
  moderateWithOpenAi,
  parseCsvSecret,
  type ModerationOptions,
  type OpenAiModerationInput,
} from "../_shared/moderation.ts";
import {
  createReviewHandler,
  type CreateReviewDeps,
  type ModCreateReviewParams,
} from "./handler.ts";

function makeMockOpenAiFetch(flagged = false, status = 200): typeof fetch {
  return async () => {
    if (status !== 200) {
      return new Response("upstream error", { status });
    }
    return new Response(
      JSON.stringify({ results: [{ flagged }] }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  };
}

const AUTH_STUDENT_ID = "11111111-1111-4111-8111-111111111111";
const FORGED_STUDENT_ID = "22222222-2222-4222-8222-222222222222";
const MENTOR_ID = "33333333-3333-4333-8333-333333333333";
const BOOKING_ID = "44444444-4444-4444-8444-444444444444";

function makeRequest(
  body: unknown,
  authHeader: string | null = "Bearer valid-jwt-token",
  method = "POST",
): Request {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
  };
  if (authHeader !== null) {
    headers["Authorization"] = authHeader;
  }
  return new Request("https://example.supabase.co/functions/v1/create-review", {
    method,
    headers,
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

function makeDeps(overrides: Partial<CreateReviewDeps> = {}): {
  deps: CreateReviewDeps;
  rpcCalls: ModCreateReviewParams[];
} {
  const rpcCalls: ModCreateReviewParams[] = [];
  const deps: CreateReviewDeps = {
    getUser: async (token: string) => {
      if (token === "valid-jwt-token") {
        return { user: { id: AUTH_STUDENT_ID }, error: null };
      }
      return { user: null, error: { message: "Invalid JWT" } };
    },
    isApprovedStudent: async () => true,
    moderate: (text: string, opts?: ModerationOptions) => moderateLayer1(text, opts),
    moderateLayer2: (input: OpenAiModerationInput, opts?: ModerationOptions) =>
      moderateWithOpenAi(input, opts),
    moderationOptions: {
      blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
      blockedTerms: parseCsvSecret("whatsapp,telegram"),
      openAiApiKey: "test-openai-key",
      fetchFn: makeMockOpenAiFetch(false),
    },
    createReview: async (params: ModCreateReviewParams) => {
      rpcCalls.push(params);
      return {
        data: {
          id: "55555555-5555-4555-8555-555555555555",
          booking_id: params.p_booking_id,
          student_id: params.p_student_id,
          mentor_id: params.p_mentor_id,
          rating: params.p_rating,
          comment: params.p_comment,
          created_at: "2026-12-25T17:00:00Z",
          student: {
            id: params.p_student_id,
            full_name: "Ada Student",
          },
        },
        error: null,
      };
    },
    ...overrides,
  };
  return { deps, rpcCalls };
}

Deno.test("create-review: blocks PII (email, phone, handle, blocked domain) with 422 { code: pii_contact }", async () => {
  for (const comment of [
    "Great mentor! Email me at alice@gmail.com for coffee",
    "Call me at +49 176 12345678 anytime",
    "Follow my handle @student_life_99",
    "Join my group at t.me/berlin_students",
  ]) {
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      moderateLayer2: async (input, opts) => {
        l2Calls++;
        return await moderateWithOpenAi(input, opts);
      },
    });
    const res = await createReviewHandler(
      makeRequest({
        booking_id: BOOKING_ID,
        mentor_id: MENTOR_ID,
        rating: 9,
        comment,
      }),
      deps,
    );
    assertEquals(res.status, 422, `expected 422 for PII comment: ${comment}`);
    assertEquals((await res.json()).code, "pii_contact");
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }
});

Deno.test("create-review: blocks spaced-out provider and profanity in comment with 422", async () => {
  for (const comment of [
    "Awesome mentor, add me on w h a t s a p p!",
    "Reach me on t.e.l.e.g.r.a.m anytime",
    "This session was total bullshit",
  ]) {
    const { deps, rpcCalls } = makeDeps();
    const res = await createReviewHandler(
      makeRequest({
        booking_id: BOOKING_ID,
        mentor_id: MENTOR_ID,
        rating: 8,
        comment,
      }),
      deps,
    );
    assertEquals(res.status, 422, `expected 422 for comment: ${comment}`);
    assertEquals((await res.json()).code, "profanity");
    assertEquals(rpcCalls.length, 0);
  }
});

Deno.test("create-review: ignores forged student_id in body and binds JWT uid (happy path)", async () => {
  const { deps, rpcCalls } = makeDeps();
  const res = await createReviewHandler(
    makeRequest({
      booking_id: BOOKING_ID,
      student_id: FORGED_STUDENT_ID,
      mentor_id: MENTOR_ID,
      rating: 10,
      comment: "  Super helpful with TU Munich 2026 intake and visa prep!  ",
    }),
    deps,
  );
  assertEquals(res.status, 201);
  const json = await res.json();
  assertExists(json.id);
  assertEquals(json.student_id, AUTH_STUDENT_ID);
  assertEquals(json.comment, "Super helpful with TU Munich 2026 intake and visa prep!");
  assertEquals(json.student, { id: AUTH_STUDENT_ID, full_name: "Ada Student" });
  assertEquals(rpcCalls.length, 1);
  assertEquals(rpcCalls[0].p_student_id, AUTH_STUDENT_ID);
  assertEquals(rpcCalls[0].p_rating, 10);
});

Deno.test("create-review: rejects missing or invalid JWT with 401", async () => {
  const { deps, rpcCalls } = makeDeps();
  for (const authHeader of [null, "", "Basic abc", "Bearer invalid-token"]) {
    const res = await createReviewHandler(
      makeRequest(
        { booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Great" },
        authHeader,
      ),
      deps,
    );
    assertEquals(res.status, 401);
  }
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-review: pending/rejected/mentor caller gets 403 BEFORE Layer 1 or Layer 2", async () => {
  let l1Calls = 0;
  let l2Calls = 0;
  const { deps, rpcCalls } = makeDeps({
    isApprovedStudent: async () => false,
    moderate: async (text, opts) => {
      l1Calls++;
      return await moderateLayer1(text, opts);
    },
    moderateLayer2: async (input, opts) => {
      l2Calls++;
      return await moderateWithOpenAi(input, opts);
    },
  });
  const res = await createReviewHandler(
    makeRequest({
      booking_id: BOOKING_ID,
      mentor_id: MENTOR_ID,
      rating: 9,
      comment: "Probe text for filter oracle",
    }),
    deps,
  );
  assertEquals(res.status, 403);
  assertEquals(await res.json(), { error: "Forbidden", code: "forbidden" });
  assertEquals(l1Calls, 0);
  assertEquals(l2Calls, 0);
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-review: fails closed with 503 when Layer 1, Layer 2, or OPENAI_API_KEY errors", async () => {
  // 1. Layer 1 throws
  {
    const { deps, rpcCalls } = makeDeps({
      moderate: async () => {
        throw new Error("simulated L1 crash");
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Nice" }),
      deps,
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(rpcCalls.length, 0);
  }

  // 2. Missing OPENAI_API_KEY fails closed even on empty comment
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: [],
        blockedTerms: [],
        openAiApiKey: "",
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "" }),
      deps,
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(rpcCalls.length, 0);
  }

  // 3. Layer 2 flags unsafe content -> 422
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: [],
        blockedTerms: [],
        openAiApiKey: "test-openai-key",
        fetchFn: makeMockOpenAiFetch(true),
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Flagged by L2" }),
      deps,
    );
    assertEquals(res.status, 422);
    assertEquals((await res.json()).code, "unsafe_content");
    assertEquals(rpcCalls.length, 0);
  }

  // 4. Empty comment with configured key skips upstream fetch and succeeds with 201
  {
    let fetchCalls = 0;
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: [],
        blockedTerms: [],
        openAiApiKey: "test-openai-key",
        fetchFn: async () => {
          fetchCalls++;
          return new Response(JSON.stringify({ results: [{ flagged: false }] }), { status: 200 });
        },
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 8, comment: "" }),
      deps,
    );
    assertEquals(res.status, 201);
    assertEquals(fetchCalls, 0);
    assertEquals(rpcCalls.length, 1);
  }
});

Deno.test("create-review: validates inputs, payload size, and maps RPC errors (23505 -> 409, 42501 -> 403)", async () => {
  const { deps, rpcCalls } = makeDeps();

  // Rating out of range
  for (const badRating of [0, 11, 7.5, "9"]) {
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: badRating, comment: "ok" }),
      deps,
    );
    assertEquals(res.status, 400);
  }

  // Self-review
  const selfRes = await createReviewHandler(
    makeRequest({ booking_id: BOOKING_ID, mentor_id: AUTH_STUDENT_ID, rating: 10, comment: "ok" }),
    deps,
  );
  assertEquals(selfRes.status, 400);

  // Comment > 600 chars
  const longRes = await createReviewHandler(
    makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "a".repeat(601) }),
    deps,
  );
  assertEquals(longRes.status, 400);

  // Oversized body > 16 KB
  const bigRes = await createReviewHandler(
    makeRequest(JSON.stringify({ padding: "x".repeat(17 * 1024) })),
    deps,
  );
  assertEquals(bigRes.status, 413);
  assertEquals(rpcCalls.length, 0);

  // Duplicate booking (23505) -> 409
  const { deps: dupDeps } = makeDeps({
    createReview: async () => ({ data: null, error: { code: "23505", message: "duplicate key" } }),
  });
  const dupRes = await createReviewHandler(
    makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Great" }),
    dupDeps,
  );
  assertEquals(dupRes.status, 409);
  assertEquals(await dupRes.json(), {
    error: "Booking has already been reviewed",
    code: "already_reviewed",
  });

  // Ineligible booking (42501) -> 403
  const { deps: forbDeps } = makeDeps({
    createReview: async () => ({ data: null, error: { code: "42501", message: "not eligible" } }),
  });
  const forbRes = await createReviewHandler(
    makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Great" }),
    forbDeps,
  );
  assertEquals(forbRes.status, 403);
  assertEquals(await forbRes.json(), { error: "Forbidden", code: "forbidden" });
});

Deno.test("MEDIUM-4: create-review 422 and 503 moderation responses include human-readable error strings", async () => {
  const { deps: flaggedDeps } = makeDeps({
    moderationOptions: {
      openAiApiKey: "test-openai-key",
      fetchFn: makeMockOpenAiFetch(true),
    },
  });
  const flaggedRes = await createReviewHandler(
    makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 5, comment: "flagged text" }),
    flaggedDeps,
  );
  assertEquals(flaggedRes.status, 422);
  const flaggedBody = await flaggedRes.json();
  assertEquals(flaggedBody.code, "unsafe_content");
  assertEquals(typeof flaggedBody.error === "string" && flaggedBody.error.length > 0, true);

  const { deps: outageDeps } = makeDeps({
    moderationOptions: { openAiApiKey: undefined },
  });
  const outageRes = await createReviewHandler(
    makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 5, comment: "great mentor" }),
    outageDeps,
  );
  assertEquals(outageRes.status, 503);
  const outageBody = await outageRes.json();
  assertEquals(outageBody.code, "moderation_unavailable");
  assertEquals(typeof outageBody.error === "string" && outageBody.error.length > 0, true);
});

Deno.test("HIGH-4: create-review burst limit and eligibility pre-check short-circuit before OpenAI", async () => {
  // 1. Burst limit -> 429 before authz, Layer 1, or Layer 2
  {
    let l1Calls = 0;
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      checkBurstLimit: () => false,
      moderate: async () => {
        l1Calls += 1;
        return { allowed: true };
      },
      moderateLayer2: async () => {
        l2Calls += 1;
        return { allowed: true };
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Great" }),
      deps,
    );
    assertEquals(res.status, 429);
    assertEquals((await res.json()).code, "rate_limited");
    assertEquals(l1Calls, 0);
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }

  // 2. Non-owned or uncompleted booking -> 403 before Layer 2 OpenAI
  {
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      checkReviewEligibility: async () => "invalid_booking",
      moderateLayer2: async () => {
        l2Calls += 1;
        return { allowed: true };
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Great" }),
      deps,
    );
    assertEquals(res.status, 403);
    assertEquals((await res.json()).code, "forbidden");
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }

  // 3. Already reviewed booking -> 409 before Layer 2 OpenAI
  {
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      checkReviewEligibility: async () => "already_reviewed",
      moderateLayer2: async () => {
        l2Calls += 1;
        return { allowed: true };
      },
    });
    const res = await createReviewHandler(
      makeRequest({ booking_id: BOOKING_ID, mentor_id: MENTOR_ID, rating: 9, comment: "Great" }),
      deps,
    );
    assertEquals(res.status, 409);
    assertEquals((await res.json()).code, "already_reviewed");
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }
});
