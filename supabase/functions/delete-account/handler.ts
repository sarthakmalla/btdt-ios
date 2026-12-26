export const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

export const REAUTH_MAX_AGE_SECONDS = 10 * 60; // 10 minutes
const MAX_CLOCK_SKEW_MS = 60 * 1000;
const MAX_BODY_BYTES = 4 * 1024;
const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type StorageBucketName = "mentor-ids" | "avatars" | "chat-attachments";

export interface AuthenticatedUser {
  id: string;
}

export interface RpcError {
  code?: string;
  message?: string;
}

export interface DeleteProfileRpcResult {
  user_id?: string;
  deleted_profile?: boolean;
  auth_user_exists?: boolean;
  storage_objects?: Partial<Record<StorageBucketName, string[]>>;
}

export interface DeleteAccountDeps {
  getUser: (
    token: string,
  ) => Promise<{ user: AuthenticatedUser | null; error: { message?: string } | null }>;
  /**
   * Executes `public.delete_user_account(p_user_id)` as `service_role` FIRST:
   * enforces `btdt_last_admin_delete_guard`, locks down profile/storage writes via
   * `account_deletion_jobs`, cascades `profiles`, preserves shared counterparty attachments,
   * and durably persists/returns the exact storage cleanup queue.
   */
  deleteProfileRpc: (
    userId: string,
  ) => Promise<{ data: DeleteProfileRpcResult | null; error: RpcError | null }>;
  /** Removes a list of bucket-relative paths from a bucket via the Storage API. */
  removeStorageObjects: (
    bucket: StorageBucketName,
    paths: string[],
  ) => Promise<{ error: { message?: string } | null }>;
  /** Hard-deletes the user from `auth.users` via `auth.admin.deleteUser(uid, false)`. */
  deleteAuthUser: (
    userId: string,
  ) => Promise<{ error: { message?: string; status?: number } | null }>;
  /**
   * Executes `public.finalize_user_account_deletion(p_user_id)` ONLY AFTER storage cleanup
   * and `deleteAuthUser` succeed, clearing `account_deletion_jobs` and its storage queue.
   */
  finalizeDeletionRpc: (
    userId: string,
  ) => Promise<{ error: RpcError | null }>;
  /**
   * Best-effort global session revocation called ONLY AFTER `deleteAuthUser` succeeds,
   * so transient GoTrue errors leave the caller's session valid for immediate retry.
   */
  revokeUserSessions?: (token: string) => Promise<void>;
  /** Injectable clock for deterministic tests. */
  nowMs?: () => number;
  /** Override max re-auth age in seconds (defaults to REAUTH_MAX_AGE_SECONDS). */
  reauthMaxAgeSeconds?: number;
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
  }

  const combined = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }

  const rawText = new TextDecoder().decode(combined);
  try {
    return { body: JSON.parse(rawText) };
  } catch {
    return { errorResponse: jsonResponse({ error: "Invalid JSON body" }, 400) };
  }
}

/**
 * Decodes the payload of a JWT that has ALREADY been verified by `admin.auth.getUser(token)`.
 * Never call this on an unverified token.
 */
export function decodeVerifiedJwtPayload(token: string): Record<string, unknown> | null {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const base64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const padded = base64 + "=".repeat((4 - (base64.length % 4)) % 4);
    const decoded = atob(padded);
    const parsed = JSON.parse(decoded);
    if (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) {
      return parsed as Record<string, unknown>;
    }
    return null;
  } catch {
    return null;
  }
}

/**
 * Explicit allowlist of interactive Supabase GoTrue `amr` authentication methods.
 * Fail-closed: any non-interactive, refresh, anonymous, or unknown method is rejected.
 */
const INTERACTIVE_AMR_METHODS = new Set([
  "password",
  "oauth",
  "otp",
  "magiclink",
  "recovery",
  "totp",
  "mfa/totp",
  "sso/saml",
  "passkey",
  "webauthn",
  "email/signup",
  "email",
  "phone",
]);

/**
 * Computes the most recent interactive authentication timestamp (in epoch ms) strictly from
 * THIS session's verified JWT `amr` claim using an explicit interactive-method allowlist
 * (never falling back to account-wide `last_sign_in_at`). Missing, empty, refresh, anonymous,
 * or unrecognized `amr` entries fail closed (`null` -> HTTP 403 `REAUTH_REQUIRED`).
 */
export function resolveRecentAuthTimestampMs(verifiedToken: string): number | null {
  const payload = decodeVerifiedJwtPayload(verifiedToken);
  if (!payload || !Array.isArray(payload.amr)) {
    return null;
  }

  let latestSec: number | null = null;
  for (const entry of payload.amr) {
    if (typeof entry !== "object" || entry === null) continue;
    const rec = entry as Record<string, unknown>;
    const method = typeof rec.method === "string" ? rec.method.trim().toLowerCase() : "";
    const ts = typeof rec.timestamp === "number" ? rec.timestamp : Number.NaN;
    if (!INTERACTIVE_AMR_METHODS.has(method) || !Number.isFinite(ts) || ts <= 0) continue;
    if (latestSec === null || ts > latestSec) {
      latestSec = ts;
    }
  }

  return latestSec !== null ? latestSec * 1000 : null;
}

function sanitizePaths(paths: unknown): string[] {
  if (!Array.isArray(paths)) return [];
  const unique = new Set<string>();
  for (const raw of paths) {
    if (typeof raw !== "string") continue;
    const p = raw.trim().replace(/^\/+/, "");
    if (!p || p.includes("..") || /[\x00-\x1f\x7f]/.test(p)) continue;
    unique.add(p);
  }
  return Array.from(unique);
}

const REMOVE_BATCH_SIZE = 100;

export async function deleteAccountHandler(
  req: Request,
  deps: DeleteAccountDeps,
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const token = extractBearerToken(req);
  if (!token) {
    return jsonResponse({ error: "Missing or invalid authorization token" }, 401);
  }

  const parsed = await readJsonBodyWithCap(req, MAX_BODY_BYTES);
  if ("errorResponse" in parsed) {
    return parsed.errorResponse;
  }
  if (
    typeof parsed.body !== "object" ||
    parsed.body === null ||
    Array.isArray(parsed.body)
  ) {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }

  const body = parsed.body as Record<string, unknown>;
  if (body.confirm !== "DELETE") {
    return jsonResponse(
      { error: "Confirmation string 'DELETE' is required." },
      400,
    );
  }

  // 1. Verify caller JWT via GoTrue.
  const { user, error: authError } = await deps.getUser(token);
  if (authError || !user?.id || !UUID_REGEX.test(user.id)) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }
  const uid = user.id.toLowerCase();

  // 2. Enforce session-scoped server-side recent interactive re-authentication (JWT `amr` only).
  const nowMs = (deps.nowMs ?? Date.now)();
  const maxAgeSec = deps.reauthMaxAgeSeconds ?? REAUTH_MAX_AGE_SECONDS;
  const authTsMs = resolveRecentAuthTimestampMs(token);
  if (
    authTsMs === null ||
    nowMs - authTsMs > maxAgeSec * 1000 ||
    authTsMs > nowMs + MAX_CLOCK_SKEW_MS
  ) {
    return jsonResponse(
      {
        error: "Please re-authenticate before deleting your account.",
        code: "REAUTH_REQUIRED",
        max_age_seconds: maxAgeSec,
      },
      403,
    );
  }

  // 3. Execute atomic profile cascade + last-admin guard + mid-deletion lockdown + durable queue FIRST.
  const { data: rpcData, error: rpcError } = await deps.deleteProfileRpc(uid);
  if (rpcError) {
    if (rpcError.code === "P0001") {
      return jsonResponse(
        {
          error: "Cannot delete the last approved admin account.",
          code: "LAST_ADMIN",
        },
        409,
      );
    }
    console.error("[delete-account] delete_user_account RPC failed:", rpcError);
    return jsonResponse({ error: "Could not delete account data." }, 500);
  }

  // Concurrent double-submit race: auth.users row was already deleted by an earlier request.
  if (rpcData?.auth_user_exists === false) {
    return jsonResponse(
      {
        deleted: true,
        user_id: uid,
        deleted_storage_objects: 0,
      },
      200,
    );
  }

  // 4. Remove all queued storage objects across all 3 buckets via Storage API (fail-closed).
  let totalRemoved = 0;
  try {
    const storageMap = rpcData?.storage_objects ?? {};
    const buckets: StorageBucketName[] = ["mentor-ids", "avatars", "chat-attachments"];
    for (const bucket of buckets) {
      const paths = sanitizePaths(storageMap[bucket]);
      for (let i = 0; i < paths.length; i += REMOVE_BATCH_SIZE) {
        const batch = paths.slice(i, i + REMOVE_BATCH_SIZE);
        const { error: removeErr } = await deps.removeStorageObjects(bucket, batch);
        if (removeErr) {
          console.error(
            `[delete-account] storage removal failed for bucket=${bucket}:`,
            removeErr,
          );
          return jsonResponse(
            { error: "Could not delete stored files. Please try again." },
            500,
          );
        }
        totalRemoved += batch.length;
      }
    }
  } catch (err) {
    console.error("[delete-account] storage cleanup failed:", err);
    return jsonResponse(
      { error: "Could not clean up stored files. Please try again." },
      500,
    );
  }

  // 5. Hard-delete auth.users row BEFORE session revocation or job finalization so transient
  //    GoTrue errors keep both the caller's session (for retry) and deletion lockdown intact.
  //    Treat GoTrue 404 / "User not found" as idempotent success on concurrent double-submit.
  const { error: deleteUserErr } = await deps.deleteAuthUser(uid);
  const isAlreadyDeletedUser =
    deleteUserErr !== null &&
    (deleteUserErr.status === 404 ||
      /user\s+not\s+found/i.test(deleteUserErr.message ?? ""));
  if (deleteUserErr && !isAlreadyDeletedUser) {
    console.error("[delete-account] auth.admin.deleteUser failed:", deleteUserErr);
    return jsonResponse(
      { error: "Could not complete account deletion. Please try again." },
      500,
    );
  }

  // 6. Clear durable deletion job & storage queue rows (zero retained rows after completion).
  const { error: finalizeErr } = await deps.finalizeDeletionRpc(uid);
  if (finalizeErr) {
    console.error("[delete-account] finalize_user_account_deletion failed:", finalizeErr);
  }

  // 7. Best-effort global session revocation after hard delete (GoTrue already removes sessions).
  if (deps.revokeUserSessions) {
    try {
      await deps.revokeUserSessions(token);
    } catch {
      // Expected 404/invalidated after deleteUser; best-effort only.
    }
  }

  return jsonResponse(
    {
      deleted: true,
      user_id: uid,
      deleted_storage_objects: totalRemoved,
    },
    200,
  );
}
