export const MIN_PURGE_SECRET_LENGTH = 32;
export const DEFAULT_BATCH_LIMIT = 50;
export const MAX_BATCH_LIMIT = 100;
const MAX_BODY_BYTES = 2048;

const ALLOWED_BODY_KEYS = new Set(["limit", "dry_run"]);

const responseHeaders: Record<string, string> = {
  "Content-Type": "application/json",
  "Cache-Control": "no-store",
};

export interface RetentionDueRow {
  object_name: string;
  user_id: string | null;
  profile_status: string;
  decision_at: string;
}

export interface FinalizePurgeResult {
  object_name?: string;
  status?: "purged" | "skipped_object_still_present";
  profile_cleared?: boolean;
}

export interface PurgeMentorIdsDeps {
  getPurgeSecret: () => string | undefined;
  listDueObjects: (
    limit: number,
  ) => Promise<{ data: RetentionDueRow[] | null; error: { message?: string } | null }>;
  removeStorageObject: (
    objectName: string,
  ) => Promise<{ error: { message?: string } | null }>;
  finalizePurgeRpc: (
    row: RetentionDueRow,
  ) => Promise<{ data: FinalizePurgeResult | null; error: { code?: string; message?: string } | null }>;
}

function jsonResponse(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: responseHeaders,
  });
}

async function constantTimeSecretMatch(
  provided: string,
  expected: string,
): Promise<boolean> {
  const enc = new TextEncoder();
  const [aBuf, bBuf] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(provided)),
    crypto.subtle.digest("SHA-256", enc.encode(expected)),
  ]);
  const a = new Uint8Array(aBuf);
  const b = new Uint8Array(bBuf);
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

function extractBearerToken(req: Request): string | null {
  const auth = req.headers.get("authorization");
  if (!auth) return null;
  const match = /^Bearer\s+(\S+)$/i.exec(auth.trim());
  return match ? match[1] : null;
}

function isSafeObjectName(name: string): boolean {
  if (!name || name !== name.trim()) return false;
  if (name.includes("..") || name.includes("\\") || name.startsWith("/")) {
    return false;
  }
  return true;
}

export async function purgeMentorIdsHandler(
  req: Request,
  deps: PurgeMentorIdsDeps,
): Promise<Response> {
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const expectedSecret = (deps.getPurgeSecret() ?? "").trim();
  if (expectedSecret.length < MIN_PURGE_SECRET_LENGTH) {
    return jsonResponse({ error: "Server configuration error" }, 500);
  }

  const providedToken = extractBearerToken(req);
  if (!providedToken) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  const authorized = await constantTimeSecretMatch(providedToken, expectedSecret);
  if (!authorized) {
    return jsonResponse({ error: "Unauthorized" }, 401);
  }

  let limit = DEFAULT_BATCH_LIMIT;
  let dryRun = false;

  const rawBuf = await req.arrayBuffer();
  if (rawBuf.byteLength > MAX_BODY_BYTES) {
    return jsonResponse({ error: "Request body too large" }, 413);
  }

  if (rawBuf.byteLength > 0) {
    const rawText = new TextDecoder().decode(rawBuf).trim();
    if (rawText.length > 0) {
      let parsed: unknown;
      try {
        parsed = JSON.parse(rawText);
      } catch {
        return jsonResponse({ error: "Invalid JSON body" }, 400);
      }

      if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
        return jsonResponse({ error: "JSON body must be an object" }, 400);
      }

      const obj = parsed as Record<string, unknown>;
      for (const key of Object.keys(obj)) {
        if (!ALLOWED_BODY_KEYS.has(key)) {
          return jsonResponse({ error: `Unsupported parameter: ${key}` }, 400);
        }
      }

      if (obj.limit !== undefined) {
        if (
          typeof obj.limit !== "number" ||
          !Number.isInteger(obj.limit) ||
          obj.limit < 1 ||
          obj.limit > MAX_BATCH_LIMIT
        ) {
          return jsonResponse(
            { error: `limit must be an integer between 1 and ${MAX_BATCH_LIMIT}` },
            400,
          );
        }
        limit = obj.limit;
      }

      if (obj.dry_run !== undefined) {
        if (typeof obj.dry_run !== "boolean") {
          return jsonResponse({ error: "dry_run must be a boolean" }, 400);
        }
        dryRun = obj.dry_run;
      }
    }
  }

  const { data: dueRows, error: listError } = await deps.listDueObjects(limit);
  if (listError || !dueRows) {
    return jsonResponse({ error: "Failed to query retention queue" }, 500);
  }

  if (dryRun) {
    return jsonResponse(
      {
        dry_run: true,
        due_count: dueRows.length,
        purged_count: 0,
        skipped_count: 0,
        failed_count: 0,
      },
      200,
    );
  }

  let purgedCount = 0;
  let skippedCount = 0;
  let failedCount = 0;

  for (const row of dueRows) {
    if (!isSafeObjectName(row.object_name)) {
      failedCount += 1;
      continue;
    }

    const { error: removeError } = await deps.removeStorageObject(row.object_name);
    if (removeError) {
      failedCount += 1;
      continue;
    }

    const { data: finalizeData, error: finalizeError } = await deps.finalizePurgeRpc(row);
    if (finalizeError) {
      failedCount += 1;
      continue;
    }

    if (finalizeData?.status === "skipped_object_still_present") {
      skippedCount += 1;
    } else {
      purgedCount += 1;
    }
  }

  return jsonResponse(
    {
      dry_run: false,
      due_count: dueRows.length,
      purged_count: purgedCount,
      skipped_count: skippedCount,
      failed_count: failedCount,
    },
    failedCount > 0 ? 500 : 200,
  );
}
