import {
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

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const MIN_RATING = 1;
const MAX_RATING = 10;
const MAX_COMMENT_LENGTH = 600;
const MAX_BODY_BYTES = 16 * 1024;
const BURST_WINDOW_MS = 60_000;
const MAX_BURST_REQUESTS_PER_MINUTE = 15;

const inMemoryReviewTimestamps = new Map<string, number[]>();

export function checkReviewBurstLimit(uid: string, now = Date.now()): boolean {
  const cutoff = now - BURST_WINDOW_MS;
  if (inMemoryReviewTimestamps.size > 1000) {
    for (const [key, timestamps] of inMemoryReviewTimestamps) {
      const active = timestamps.filter((ts) => ts >= cutoff);
      if (active.length === 0) {
        inMemoryReviewTimestamps.delete(key);
      } else {
        inMemoryReviewTimestamps.set(key, active);
      }
    }
  }
  const recent = (inMemoryReviewTimestamps.get(uid) ?? []).filter((ts) => ts >= cutoff);
  if (recent.length >= MAX_BURST_REQUESTS_PER_MINUTE) {
    inMemoryReviewTimestamps.set(uid, recent);
    return false;
  }
  recent.push(now);
  inMemoryReviewTimestamps.set(uid, recent);
  return true;
}

export type ReviewEligibilityResult = "ok" | "invalid_booking" | "already_reviewed";

export interface ModCreateReviewParams {
  p_booking_id: string;
  p_student_id: string;
  p_mentor_id: string;
  p_rating: number;
  p_comment: string;
}

export interface RpcError {
  code?: string;
  message?: string;
}

export interface CreateReviewDeps {
  getUser: (
    token: string,
  ) => Promise<{ user: { id: string } | null; error: { message?: string } | null }>;
  /** Verifies caller has role = 'student' and status = 'approved' BEFORE running moderation or OpenAI calls. */
  isApprovedStudent: (studentId: string) => Promise<boolean>;
  /** Optional per-UID burst limiter run before body parse, DB eligibility checks, and OpenAI. */
  checkBurstLimit?: (studentId: string) => boolean;
  /** Optional pre-OpenAI check verifying completed booking ownership and non-duplicate review. */
  checkReviewEligibility?: (
    studentId: string,
    bookingId: string,
    mentorId: string,
  ) => Promise<ReviewEligibilityResult>;
  /** Layer 1 (local OpenRedaction + Obscenity + denylists). */
  moderate: (text: string, options?: ModerationOptions) => Promise<ModerationResult>;
  /** Layer 2 (OpenAI `omni-moderation-latest`), invoked once after Layer 1 passes. */
  moderateLayer2: (
    input: OpenAiModerationInput,
    options?: ModerationOptions,
  ) => Promise<ModerationResult>;
  moderationOptions?: ModerationOptions;
  createReview: (
    params: ModCreateReviewParams,
  ) => Promise<{ data: Record<string, unknown> | null; error: RpcError | null }>;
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
  deps: CreateReviewDeps,
): Promise<Response | null> {
  if (text.trim().length === 0) return null;

  let result: ModerationResult;
  try {
    result = await deps.moderate(text, deps.moderationOptions);
  } catch (err) {
    console.error("create-review moderation fail-closed error:", err);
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
  deps: CreateReviewDeps,
): Promise<Response | null> {
  // Always invoke moderateLayer2 (even for empty comment) so a missing OPENAI_API_KEY fails closed with 503;
  // when the key is configured and text is empty, moderateWithOpenAi returns allowed without an upstream call.
  let result: ModerationResult;
  try {
    result = await deps.moderateLayer2({ text }, deps.moderationOptions);
  } catch (err) {
    console.error(
      "create-review Layer 2 moderation fail-closed error:",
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

export async function createReviewHandler(
  req: Request,
  deps: CreateReviewDeps,
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const token = extractBearerToken(req);
  if (!token) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  let authResult: { user: { id: string } | null; error: { message?: string } | null };
  try {
    authResult = await deps.getUser(token);
  } catch (err) {
    console.error("create-review auth error:", err);
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  if (authResult.error || !authResult.user?.id) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  const studentId = authResult.user.id;
  if (!UUID_REGEX.test(studentId)) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  if (deps.checkBurstLimit && !deps.checkBurstLimit(studentId)) {
    return jsonResponse(
      { error: "Too many review requests. Please slow down.", code: "rate_limited" },
      429,
    );
  }

  const bodyResult = await readJsonBodyWithCap(req, MAX_BODY_BYTES);
  if ("errorResponse" in bodyResult) {
    return bodyResult.errorResponse;
  }

  const rawBody = bodyResult.body;
  if (typeof rawBody !== "object" || rawBody === null || Array.isArray(rawBody)) {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const body = rawBody as Record<string, unknown>;

  const bookingId = body.booking_id;
  if (typeof bookingId !== "string" || !UUID_REGEX.test(bookingId)) {
    return jsonResponse({ error: "Invalid booking_id" }, 400);
  }

  const mentorId = body.mentor_id;
  if (typeof mentorId !== "string" || !UUID_REGEX.test(mentorId)) {
    return jsonResponse({ error: "Invalid mentor_id" }, 400);
  }

  if (mentorId.toLowerCase() === studentId.toLowerCase()) {
    return jsonResponse({ error: "Cannot review yourself" }, 400);
  }

  const rating = body.rating;
  if (
    typeof rating !== "number" ||
    !Number.isInteger(rating) ||
    rating < MIN_RATING ||
    rating > MAX_RATING
  ) {
    return jsonResponse({ error: `rating must be an integer between ${MIN_RATING} and ${MAX_RATING}` }, 400);
  }

  let comment = "";
  if (body.comment !== undefined && body.comment !== null) {
    if (typeof body.comment !== "string") {
      return jsonResponse({ error: "comment must be a string" }, 400);
    }
    const trimmed = body.comment.trim();
    if (trimmed.length > MAX_COMMENT_LENGTH) {
      return jsonResponse(
        { error: `comment exceeds maximum length (${MAX_COMMENT_LENGTH})` },
        400,
      );
    }
    comment = trimmed;
  }

  // Authz before moderation so pending/rejected/mentor accounts cannot probe filters or trigger OpenAI calls.
  // mod_create_review still enforces approved student, approved mentor, and completed booking at the DB boundary.
  let isApproved = false;
  try {
    isApproved = await deps.isApprovedStudent(studentId);
  } catch (err) {
    console.error(
      "create-review isApprovedStudent error:",
      err instanceof Error ? err.message : "unknown",
    );
    return jsonResponse({ error: "Could not verify review permissions" }, 500);
  }
  if (!isApproved) {
    return jsonResponse({ error: "Forbidden", code: "forbidden" }, 403);
  }

  // Pre-OpenAI completed-booking ownership & duplicate check to prevent Layer 2 quota amplification.
  // mod_create_review still enforces these invariants atomically under advisory lock.
  if (deps.checkReviewEligibility) {
    let eligibility: ReviewEligibilityResult;
    try {
      eligibility = await deps.checkReviewEligibility(studentId, bookingId, mentorId);
    } catch (err) {
      console.error(
        "create-review checkReviewEligibility error:",
        err instanceof Error ? err.message : "unknown",
      );
      return jsonResponse({ error: "Could not verify review permissions" }, 500);
    }
    if (eligibility === "invalid_booking") {
      return jsonResponse({ error: "Forbidden", code: "forbidden" }, 403);
    }
    if (eligibility === "already_reviewed") {
      return jsonResponse(
        { error: "Booking has already been reviewed", code: "already_reviewed" },
        409,
      );
    }
  }

  // Layer 1 (local, fail-closed) before Layer 2 / Postgres.
  const layer1Block = await runModerationFailClosed(comment, deps);
  if (layer1Block) return layer1Block;

  // Layer 2 (OpenAI `omni-moderation-latest`, fail-closed).
  const layer2Block = await runLayer2ModerationFailClosed(comment, deps);
  if (layer2Block) return layer2Block;

  let rpcResult: { data: Record<string, unknown> | null; error: RpcError | null };
  try {
    rpcResult = await deps.createReview({
      p_booking_id: bookingId,
      p_student_id: studentId,
      p_mentor_id: mentorId,
      p_rating: rating,
      p_comment: comment,
    });
  } catch (err) {
    console.error("create-review RPC threw unexpectedly:", err);
    return jsonResponse({ error: "Failed to create review" }, 500);
  }

  if (rpcResult.error) {
    const code = rpcResult.error.code;
    if (code === "23505") {
      return jsonResponse(
        { error: "Booking has already been reviewed", code: "already_reviewed" },
        409,
      );
    }
    if (code === "42501") {
      return jsonResponse({ error: "Forbidden", code: "forbidden" }, 403);
    }
    if (code === "22023" || code === "23514" || code === "22P02" || code === "23503") {
      return jsonResponse({ error: "Invalid review request", code: "invalid_request" }, 400);
    }
    console.error("create-review RPC error:", rpcResult.error);
    return jsonResponse({ error: "Failed to create review" }, 500);
  }

  if (!rpcResult.data || typeof rpcResult.data !== "object" || Array.isArray(rpcResult.data)) {
    return jsonResponse({ error: "Failed to create review" }, 500);
  }

  return jsonResponse(rpcResult.data, 201);
}
