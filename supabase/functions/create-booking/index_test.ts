import { deepStrictEqual as assertEquals, ok as assertExists } from "node:assert/strict";
import {
  moderateLayer1,
  moderateWithOpenAi,
  parseCsvSecret,
  type ModerationOptions,
  type OpenAiModerationInput,
} from "../_shared/moderation.ts";

function makeMockOpenAiFetch(flagged = false, status = 200): typeof fetch {
  return async () =>
    new Response(JSON.stringify({ results: [{ flagged }] }), {
      status,
      headers: { "Content-Type": "application/json" },
    });
}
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
    isApprovedStudent: async () => true,
    moderate: (text: string, opts?: ModerationOptions) => moderateLayer1(text, opts),
    moderateLayer2: (input: OpenAiModerationInput, opts?: ModerationOptions) =>
      moderateWithOpenAi(input, opts),
    moderationOptions: {
      blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
      blockedTerms: [],
      openAiApiKey: "test-openai-key",
      fetchFn: makeMockOpenAiFetch(false),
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
    tier: "Async Q&A",
    scheduled_at: FUTURE_ISO,
    slot_label: "Mon 14:00 CET",
    notes: "Please email me at alex.mueller@gmail.com before the call",
  });

  const res = await createBookingHandler(req, deps);
  assertEquals(res.status, 422);
  assertEquals((await res.json()).code, "pii_contact");
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: blocks PII (phone & blocked domain) in slot_label with 422 { code: pii_contact }", async () => {
  const { deps, rpcCalls } = makeDeps();

  const phoneReq = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
    scheduled_at: FUTURE_ISO,
    slot_label: "+49 170 1234567",
    notes: "Excited to discuss TUM admission",
  });
  const phoneRes = await createBookingHandler(phoneReq, deps);
  assertEquals(phoneRes.status, 422);
  assertEquals((await phoneRes.json()).code, "pii_contact");

  const domainReq = makeRequest({
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
    scheduled_at: FUTURE_ISO,
    slot_label: "Ping me at t.me/myhandle",
    notes: "Excited to discuss TUM admission",
  });
  const domainRes = await createBookingHandler(domainReq, deps);
  assertEquals(domainRes.status, 422);
  assertEquals((await domainRes.json()).code, "pii_contact");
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
  assertEquals((await res.json()).code, "profanity");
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
  assertEquals((await res.json()).code, "profanity");
  assertEquals(rpcCalls.length, 0);
});

Deno.test("create-booking: ignores forged student_id in body and binds JWT uid", async () => {
  const { deps, rpcCalls } = makeDeps();
  const req = makeRequest({
    student_id: FORGED_STUDENT_ID,
    mentor_id: MENTOR_ID,
    tier: "Async Q&A",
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
  assertEquals((await res.json()).code, "moderation_unavailable");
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
      tier: "Async Q&A",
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

Deno.test("create-booking Layer 2 OpenAI: single combined call on clean booking, short-circuits on Layer 1 block, 422 on flagged, 503 on missing key", async () => {
  // 1. Clean booking with both notes + slot_label invokes OpenAI exactly ONCE
  {
    let openAiCalls = 0;
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
        blockedTerms: [],
        openAiApiKey: "test-openai-key",
        fetchFn: async () => {
          openAiCalls++;
          return new Response(JSON.stringify({ results: [{ flagged: false }] }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          });
        },
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Mon 14:00 CET",
        notes: "Questions about housing registration",
      }),
      deps,
    );
    assertEquals(res.status, 201);
    assertEquals(openAiCalls, 1);
    assertEquals(rpcCalls.length, 1);
  }

  // 2. Layer 1 PII block short-circuits (0 OpenAI calls)
  {
    let openAiCalls = 0;
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
        blockedTerms: [],
        openAiApiKey: "test-openai-key",
        fetchFn: async () => {
          openAiCalls++;
          return new Response(JSON.stringify({ results: [{ flagged: false }] }), {
            status: 200,
            headers: { "Content-Type": "application/json" },
          });
        },
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Mon 14:00 CET",
        notes: "Email me at sarah.miller@gmail.com",
      }),
      deps,
    );
    assertEquals(res.status, 422);
    assertEquals(openAiCalls, 0);
    assertEquals(rpcCalls.length, 0);
  }

  // 3. Layer 2 flagged -> 422 unsafe_content, no RPC insert
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: [],
        blockedTerms: [],
        openAiApiKey: "test-openai-key",
        fetchFn: makeMockOpenAiFetch(true),
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Flexible",
        notes: "Flagged harmful booking note",
      }),
      deps,
    );
    assertEquals(res.status, 422);
    assertEquals((await res.json()).code, "unsafe_content");
    assertEquals(rpcCalls.length, 0);
  }

  // 4. Missing OPENAI_API_KEY -> 503 moderation_unavailable, no RPC insert
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: [],
        blockedTerms: [],
        openAiApiKey: "",
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Flexible",
        notes: "Normal housing question",
      }),
      deps,
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(rpcCalls.length, 0);
  }

  // 5. R-1 F6: Empty notes + slot_label still fails closed 503 if OPENAI_API_KEY is missing,
  //    and succeeds with 0 upstream HTTP calls when key is configured
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: [],
        blockedTerms: [],
        openAiApiKey: "",
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "",
        notes: "",
      }),
      deps,
    );
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "moderation_unavailable");
    assertEquals(rpcCalls.length, 0);
  }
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
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "",
        notes: "",
      }),
      deps,
    );
    assertEquals(res.status, 201);
    assertEquals(fetchCalls, 0);
    assertEquals(rpcCalls.length, 1);
  }

  // 6. R-1 F3: Pending/rejected caller blocked with 403 BEFORE Layer 1 or Layer 2 moderation
  {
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
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Flexible",
        notes: "Probe text for oracle",
      }),
      deps,
    );
    assertEquals(res.status, 403);
    assertEquals(await res.json(), { error: "Forbidden", code: "forbidden" });
    assertEquals(l1Calls, 0);
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }
});

Deno.test("create-booking: blocks spaced-out provider and split-field PII across notes + slot_label", async () => {
  // 1. Spaced-out provider in notes
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
        blockedTerms: parseCsvSecret("whatsapp,telegram"),
        openAiApiKey: "test-openai-key",
        fetchFn: makeMockOpenAiFetch(false),
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Flexible",
        notes: "Message me on w h a t s a p p instead",
      }),
      deps,
    );
    assertEquals(res.status, 422);
    assertEquals(rpcCalls.length, 0);
  }

  // 2. Split phone number across notes + slot_label
  {
    const { deps, rpcCalls } = makeDeps();
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        notes: "Call me at +49 176",
        slot_label: "12345678",
      }),
      deps,
    );
    assertEquals(res.status, 422);
    assertEquals((await res.json()).code, "pii_contact");
    assertEquals(rpcCalls.length, 0);
  }

  // 3. Split email across slot_label + notes (reverse order)
  {
    const { deps, rpcCalls } = makeDeps();
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Reach alice@",
        notes: "gmail.com",
      }),
      deps,
    );
    assertEquals(res.status, 422);
    assertEquals((await res.json()).code, "pii_contact");
    assertEquals(rpcCalls.length, 0);
  }

  // 4. Clean notes + slot_label still succeeds
  {
    const { deps, rpcCalls } = makeDeps({
      moderationOptions: {
        blockedDomains: parseCsvSecret("t.me,wa.me,instagram.com"),
        blockedTerms: parseCsvSecret("whatsapp,telegram"),
        openAiApiKey: "test-openai-key",
        fetchFn: makeMockOpenAiFetch(false),
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: "Async Q&A",
        slot_label: "Mon 14:00 CET",
        notes: "TU Munich 2026 intake visa checklist",
      }),
      deps,
    );
    assertEquals(res.status, 201);
    assertEquals(rpcCalls.length, 1);
  }
});

Deno.test("MEDIUM-4: create-booking 422 and 503 moderation responses include human-readable error strings", async () => {
  // 422 unsafe_content
  const { deps: flaggedDeps } = makeDeps({
    moderationOptions: {
      openAiApiKey: "test-openai-key",
      fetchFn: makeMockOpenAiFetch(true),
    },
  });
  const flaggedRes = await createBookingHandler(
    makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A", notes: "flagged text" }),
    flaggedDeps,
  );
  assertEquals(flaggedRes.status, 422);
  const flaggedBody = await flaggedRes.json();
  assertEquals(flaggedBody.code, "unsafe_content");
  assertEquals(typeof flaggedBody.error === "string" && flaggedBody.error.length > 0, true);

  // 503 moderation_unavailable
  const { deps: outageDeps } = makeDeps({
    moderationOptions: { openAiApiKey: undefined },
  });
  const outageRes = await createBookingHandler(
    makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A", notes: "hello" }),
    outageDeps,
  );
  assertEquals(outageRes.status, 503);
  const outageBody = await outageRes.json();
  assertEquals(outageBody.code, "moderation_unavailable");
  assertEquals(typeof outageBody.error === "string" && outageBody.error.length > 0, true);
});

Deno.test("HIGH-4: create-booking burst limit and eligibility pre-check short-circuit before OpenAI", async () => {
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
    const res = await createBookingHandler(
      makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A", notes: "hello" }),
      deps,
    );
    assertEquals(res.status, 429);
    assertEquals((await res.json()).code, "rate_limited");
    assertEquals(l1Calls, 0);
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }

  // 2. Invalid/unapproved mentor -> 400 before Layer 2 OpenAI
  {
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      checkBookingEligibility: async () => "invalid_mentor",
      moderateLayer2: async () => {
        l2Calls += 1;
        return { allowed: true };
      },
    });
    const res = await createBookingHandler(
      makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A", notes: "hello" }),
      deps,
    );
    assertEquals(res.status, 400);
    assertEquals((await res.json()).code, "invalid_request");
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }

  // 3. Hourly booking cap reached -> 429 before Layer 2 OpenAI
  {
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      checkBookingEligibility: async () => "rate_limited",
      moderateLayer2: async () => {
        l2Calls += 1;
        return { allowed: true };
      },
    });
    const res = await createBookingHandler(
      makeRequest({ mentor_id: MENTOR_ID, tier: "Async Q&A", notes: "hello" }),
      deps,
    );
    assertEquals(res.status, 429);
    assertEquals((await res.json()).code, "rate_limited");
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }
});

Deno.test("F-24 (2C): create-booking rejects disabled Video Call and Airport Concierge tiers with 400", async () => {
  for (const disabledTier of ["1-on-1 Video Call", "Airport Concierge"]) {
    let l2Calls = 0;
    const { deps, rpcCalls } = makeDeps({
      moderateLayer2: async () => {
        l2Calls += 1;
        return { allowed: true };
      },
    });
    const res = await createBookingHandler(
      makeRequest({
        mentor_id: MENTOR_ID,
        tier: disabledTier,
        scheduled_at: FUTURE_ISO,
        slot_label: "Thu 10:00 CET",
        notes: "Clean note",
      }),
      deps,
    );
    assertEquals(res.status, 400);
    assertEquals(l2Calls, 0);
    assertEquals(rpcCalls.length, 0);
  }
});
