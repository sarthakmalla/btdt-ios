import {
  buildCombinedModerationCandidates,
  moderationErrorMessage,
  type ModerationOptions,
  type ModerationResult,
  type OpenAiModerationInput,
} from "../_shared/moderation.ts";

export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Beta (Bundle 1 / 2C): Async Q&A only; Video Call & Airport Concierge are disabled server-side.
const VALID_TIERS = new Set<string>([
  "Async Q&A",
]);

const TIMED_TIERS = new Set<string>();

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const MAX_TEXT_LENGTH = 1000;
const MAX_BODY_BYTES = 16 * 1024;
const BURST_WINDOW_MS = 60_000;
const MAX_BURST_REQUESTS_PER_MINUTE = 15;

const inMemoryBookingTimestamps = new Map<string, number[]>();

export function checkBookingBurstLimit(uid: string, now = Date.now()): boolean {
  const cutoff = now - BURST_WINDOW_MS;
  if (inMemoryBookingTimestamps.size > 1000) {
    for (const [key, timestamps] of inMemoryBookingTimestamps) {
      const active = timestamps.filter((ts) => ts >= cutoff);
      if (active.length === 0) {
        inMemoryBookingTimestamps.delete(key);
      } else {
        inMemoryBookingTimestamps.set(key, active);
      }
    }
  }
  const recent = (inMemoryBookingTimestamps.get(uid) ?? []).filter((ts) => ts >= cutoff);
  if (recent.length >= MAX_BURST_REQUESTS_PER_MINUTE) {
    inMemoryBookingTimestamps.set(uid, recent);
    return false;
  }
  recent.push(now);
  inMemoryBookingTimestamps.set(uid, recent);
  return true;
}

export type BookingEligibilityResult = "ok" | "invalid_mentor" | "rate_limited";

export interface ModCreateBookingParams {
  p_student_id: string;
  p_mentor_id: string;
  p_tier: string;
  p_scheduled_at: string | null;
  p_slot_label: string;
  p_notes: string;
  p_price_eur: number;
}

export interface RpcError {
  code?: string;
  message?: string;
}

export interface CreateBookingDeps {
  getUser: (
    token: string,
  ) => Promise<{ user: { id: string } | null; error: { message?: string } | null }>;
  /** Verifies caller has status = 'approved' BEFORE running moderation or upstream OpenAI calls. */
  isApprovedStudent: (studentId: string) => Promise<boolean>;
  /** Optional per-UID burst limiter run before body parse, DB eligibility checks, and OpenAI. */
  checkBurstLimit?: (studentId: string) => boolean;
  /** Optional pre-OpenAI check verifying target mentor approval and hourly booking cap. */
  checkBookingEligibility?: (
    studentId: string,
    mentorId: string,
  ) => Promise<BookingEligibilityResult>;
  /** Layer 1 (local OpenRedaction + Obscenity + denylists). */
  moderate: (text: string, options?: ModerationOptions) => Promise<ModerationResult>;
  /** Layer 2 (OpenAI `omni-moderation-latest`), invoked once after Layer 1 passes. */
  moderateLayer2: (
    input: OpenAiModerationInput,
    options?: ModerationOptions,
  ) => Promise<ModerationResult>;
  moderationOptions?: ModerationOptions;
  createBooking: (
    params: ModCreateBookingParams,
  ) => Promise<{ data: Record<string, unknown> | null; error: RpcError | null }>;
  now?: () => number;
}

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });
}

function extractBearerToken(req: Request): string | null {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return null;
  const match = authHeader.match(/^Bearer\s+(.+)$/i);
  if (!match) return null;
  const token = match[1].trim();
  return token.length > 0 ? token : null;
}

async function readJsonBodyWithCap(
  req: Request,
  maxBytes: number,
): Promise<{ body: unknown } | { errorResponse: Response }> {
  const contentLengthHeader = req.headers.get("Content-Length");
  if (contentLengthHeader !== null) {
    const parsedLength = Number(contentLengthHeader);
    if (Number.isFinite(parsedLength) && parsedLength > maxBytes) {
      return { errorResponse: jsonResponse({ error: "Payload too large" }, 413) };
    }
  }

  if (!req.body) {
    return { errorResponse: jsonResponse({ error: "Invalid JSON body" }, 400) };
  }

  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let totalBytes = 0;

  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value) {
        totalBytes += value.byteLength;
        if (totalBytes > maxBytes) {
          await reader.cancel();
          return { errorResponse: jsonResponse({ error: "Payload too large" }, 413) };
        }
        chunks.push(value);
      }
    }
  } catch {
    return { errorResponse: jsonResponse({ error: "Invalid JSON body" }, 400) };
  } finally {
    reader.releaseLock();
  }

  if (totalBytes === 0) {
    return { errorResponse: jsonResponse({ error: "Invalid JSON body" }, 400) };
  }

  const combined = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }

  let decoded: string;
  try {
    decoded = new TextDecoder("utf-8", { fatal: true }).decode(combined);
  } catch {
    return { errorResponse: jsonResponse({ error: "Invalid JSON body" }, 400) };
  }

  try {
    return { body: JSON.parse(decoded) };
  } catch {
    return { errorResponse: jsonResponse({ error: "Invalid JSON body" }, 400) };
  }
}

async function runModerationFailClosed(
  text: string,
  deps: CreateBookingDeps,
): Promise<Response | null> {
  if (text.trim().length === 0) return null;

  let result: ModerationResult;
  try {
    result = await deps.moderate(text, deps.moderationOptions);
  } catch (err) {
    console.error("create-booking moderation fail-closed error:", err);
    return jsonResponse(
      {
        code: "moderation_unavailable",
        error: moderationErrorMessage("moderation_unavailable"),
      },
      503,
    );
  }

  if (!result || typeof result.allowed !== "boolean") {
    return jsonResponse(
      {
        code: "moderation_unavailable",
        error: moderationErrorMessage("moderation_unavailable"),
      },
      503,
    );
  }

  if (!result.allowed) {
    if (result.code === "moderation_unavailable") {
      return jsonResponse(
        {
          code: "moderation_unavailable",
          error: moderationErrorMessage("moderation_unavailable"),
        },
        503,
      );
    }
    return jsonResponse(
      {
        code: result.code,
        error: moderationErrorMessage(result.code),
      },
      422,
    );
  }

  return null;
}

async function runLayer2ModerationFailClosed(
  text: string,
  deps: CreateBookingDeps,
): Promise<Response | null> {
  // Always invoke moderateLayer2 (even for empty text) so a missing OPENAI_API_KEY fails closed with 503;
  // when the key is configured and text is empty, moderateWithOpenAi returns allowed without an upstream call.
  let result: ModerationResult;
  try {
    result = await deps.moderateLayer2({ text }, deps.moderationOptions);
  } catch (err) {
    console.error(
      "create-booking Layer 2 moderation fail-closed error:",
      err instanceof Error ? err.message : "unknown",
    );
    return jsonResponse(
      {
        code: "moderation_unavailable",
        error: moderationErrorMessage("moderation_unavailable"),
      },
      503,
    );
  }

  if (!result || typeof result.allowed !== "boolean") {
    return jsonResponse(
      {
        code: "moderation_unavailable",
        error: moderationErrorMessage("moderation_unavailable"),
      },
      503,
    );
  }

  if (!result.allowed) {
    if (result.code === "moderation_unavailable") {
      return jsonResponse(
        {
          code: "moderation_unavailable",
          error: moderationErrorMessage("moderation_unavailable"),
        },
        503,
      );
    }
    return jsonResponse(
      {
        code: result.code,
        error: moderationErrorMessage(result.code),
      },
      422,
    );
  }

  return null;
}

export async function createBookingHandler(
  req: Request,
  deps: CreateBookingDeps,
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  // Server is the trust boundary: verify caller JWT and derive student_id strictly from it.
  const token = extractBearerToken(req);
  if (!token) {
    return jsonResponse({ error: "Missing authorization token" }, 401);
  }

  let studentId: string;
  try {
    const { user, error } = await deps.getUser(token);
    if (error || !user || typeof user.id !== "string" || !UUID_REGEX.test(user.id)) {
      return jsonResponse({ error: "Invalid or expired authorization token" }, 401);
    }
    studentId = user.id;
  } catch (err) {
    console.error("create-booking auth verification failed:", err);
    return jsonResponse({ error: "Authentication failed" }, 401);
  }

  if (deps.checkBurstLimit && !deps.checkBurstLimit(studentId)) {
    return jsonResponse(
      { error: "Too many booking requests. Please slow down.", code: "rate_limited" },
      429,
    );
  }

  const parsedBody = await readJsonBodyWithCap(req, MAX_BODY_BYTES);
  if ("errorResponse" in parsedBody) {
    return parsedBody.errorResponse;
  }
  const rawBody = parsedBody.body;

  if (typeof rawBody !== "object" || rawBody === null || Array.isArray(rawBody)) {
    return jsonResponse({ error: "Request body must be a JSON object" }, 400);
  }
  const body = rawBody as Record<string, unknown>;

  // Note: body.student_id, body.status, and body.completed_at are intentionally ignored.
  const mentorId = body.mentor_id;
  if (typeof mentorId !== "string" || !UUID_REGEX.test(mentorId)) {
    return jsonResponse({ error: "Invalid mentor_id" }, 400);
  }

  if (mentorId.toLowerCase() === studentId.toLowerCase()) {
    return jsonResponse({ error: "Cannot book a session with yourself" }, 400);
  }

  const tier = body.tier;
  if (typeof tier !== "string" || !VALID_TIERS.has(tier)) {
    return jsonResponse({ error: "Unsupported booking tier" }, 400);
  }

  let priceEur = 0;
  if (body.price_eur !== undefined && body.price_eur !== null) {
    if (typeof body.price_eur !== "number" || !Number.isInteger(body.price_eur)) {
      return jsonResponse({ error: "price_eur must be an integer" }, 400);
    }
    if (body.price_eur !== 0) {
      return jsonResponse(
        { error: "Free Beta: bookings must be created with price_eur = 0" },
        400,
      );
    }
    priceEur = 0;
  }

  const nowMs = deps.now ? deps.now() : Date.now();
  let scheduledAtIso: string | null = null;
  if (body.scheduled_at !== undefined && body.scheduled_at !== null && body.scheduled_at !== "") {
    if (typeof body.scheduled_at !== "string") {
      return jsonResponse({ error: "scheduled_at must be an ISO-8601 timestamp string" }, 400);
    }
    const parsedMs = Date.parse(body.scheduled_at);
    if (!Number.isFinite(parsedMs)) {
      return jsonResponse({ error: "Invalid scheduled_at timestamp" }, 400);
    }
    if (parsedMs <= nowMs) {
      return jsonResponse({ error: "Booking scheduled_at must be in the future" }, 400);
    }
    scheduledAtIso = new Date(parsedMs).toISOString();
  } else if (TIMED_TIERS.has(tier)) {
    return jsonResponse({ error: "Timed bookings require a scheduled_at timestamp" }, 400);
  }

  let slotLabel = "";
  if (body.slot_label !== undefined && body.slot_label !== null) {
    if (typeof body.slot_label !== "string") {
      return jsonResponse({ error: "slot_label must be a string" }, 400);
    }
    if (body.slot_label.length > MAX_TEXT_LENGTH) {
      return jsonResponse({ error: `slot_label exceeds maximum length (${MAX_TEXT_LENGTH})` }, 400);
    }
    slotLabel = body.slot_label;
  }

  let notes = "";
  if (body.notes !== undefined && body.notes !== null) {
    if (typeof body.notes !== "string") {
      return jsonResponse({ error: "notes must be a string" }, 400);
    }
    if (body.notes.length > MAX_TEXT_LENGTH) {
      return jsonResponse({ error: `notes exceeds maximum length (${MAX_TEXT_LENGTH})` }, 400);
    }
    notes = body.notes;
  }

  // Authz before moderation so pending/rejected accounts cannot probe filters or trigger OpenAI calls.
  // mod_create_booking still enforces public.is_approved(p_student_id) at the DB boundary as backstop.
  let isApproved = false;
  try {
    isApproved = await deps.isApprovedStudent(studentId);
  } catch (err) {
    console.error(
      "create-booking isApprovedStudent error:",
      err instanceof Error ? err.message : "unknown",
    );
    return jsonResponse({ error: "Could not verify booking permissions" }, 500);
  }
  if (!isApproved) {
    return jsonResponse({ error: "Forbidden", code: "forbidden" }, 403);
  }

  // Pre-OpenAI eligibility and hourly-cap check to prevent Layer 2 quota amplification via dummy UUIDs.
  // mod_create_booking still enforces these invariants atomically under advisory lock.
  if (deps.checkBookingEligibility) {
    let eligibility: BookingEligibilityResult;
    try {
      eligibility = await deps.checkBookingEligibility(studentId, mentorId);
    } catch (err) {
      console.error(
        "create-booking checkBookingEligibility error:",
        err instanceof Error ? err.message : "unknown",
      );
      return jsonResponse({ error: "Could not verify booking permissions" }, 500);
    }
    if (eligibility === "rate_limited") {
      return jsonResponse(
        { error: "Rate limit exceeded: maximum 10 bookings per hour", code: "rate_limited" },
        429,
      );
    }
    if (eligibility === "invalid_mentor") {
      return jsonResponse({ error: "Invalid booking request", code: "invalid_request" }, 400);
    }
  }

  // Layer 1 (local, fail-closed) on notes, slot_label, and combined field pairs before Layer 2 / Postgres.
  for (const candidate of buildCombinedModerationCandidates([notes, slotLabel])) {
    const block = await runModerationFailClosed(candidate, deps);
    if (block) return block;
  }

  // Layer 2 (OpenAI `omni-moderation-latest`, fail-closed): one combined check after Layer 1 passes.
  const combinedBookingText = [notes, slotLabel]
    .filter((part) => part.trim().length > 0)
    .join("\n");
  const layer2Block = await runLayer2ModerationFailClosed(combinedBookingText, deps);
  if (layer2Block) return layer2Block;

  let rpcResult: { data: Record<string, unknown> | null; error: RpcError | null };
  try {
    rpcResult = await deps.createBooking({
      p_student_id: studentId,
      p_mentor_id: mentorId,
      p_tier: tier,
      p_scheduled_at: scheduledAtIso,
      p_slot_label: slotLabel,
      p_notes: notes,
      p_price_eur: priceEur,
    });
  } catch (err) {
    console.error("create-booking RPC threw unexpectedly:", err);
    return jsonResponse({ error: "Failed to create booking" }, 500);
  }

  if (rpcResult.error) {
    const code = rpcResult.error.code;
    if (code === "P0429") {
      return jsonResponse(
        { error: "Too many booking requests", code: "rate_limited" },
        429,
      );
    }
    if (code === "23P01") {
      return jsonResponse(
        { error: "Requested time slot is unavailable", code: "slot_unavailable" },
        409,
      );
    }
    if (code === "42501") {
      return jsonResponse({ error: "Forbidden", code: "forbidden" }, 403);
    }
    if (code === "22023" || code === "23514" || code === "22P02" || code === "23503") {
      return jsonResponse({ error: "Invalid booking request", code: "invalid_request" }, 400);
    }
    console.error("create-booking RPC error:", rpcResult.error);
    return jsonResponse({ error: "Failed to create booking" }, 500);
  }

  if (!rpcResult.data || typeof rpcResult.data !== "object" || Array.isArray(rpcResult.data)) {
    return jsonResponse({ error: "Failed to create booking" }, 500);
  }

  return jsonResponse(rpcResult.data, 201);
}
