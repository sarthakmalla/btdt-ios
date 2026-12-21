import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  isPlainObject,
  normalizeEmail,
} from "../_shared/edu-otp.ts";

const MIN_PEPPER_LENGTH = 16;
const MAX_EMAIL_LENGTH = 320;
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

export const GENERIC_INVALID_MESSAGE =
  "This reset code is invalid or expired. Check the code or request a new one.";
export const GENERIC_FAILURE_MESSAGE =
  "Could not verify reset code. Please try again.";

function jsonNoStore(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });
}

async function hmacSha256Hex(pepper: string, message: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(pepper),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, enc.encode(message));
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export async function hashRecoveryOtp(
  email: string,
  code: string,
  pepper: string,
): Promise<string> {
  return await hmacSha256Hex(pepper, `recovery-otp:${normalizeEmail(email)}:${code.trim()}`);
}

function isValidEmail(email: string): boolean {
  return email.length > 0 && email.length <= MAX_EMAIL_LENGTH && EMAIL_REGEX.test(email);
}

export interface VerifyRecoveryDeps {
  getEnv?: (key: string) => string | undefined;
  createAdminClient?: (url: string, serviceRoleKey: string) => {
    rpc: (
      fn: string,
      params: Record<string, unknown>,
    ) => Promise<{ data: unknown; error: { code?: string } | null }>;
    from: (table: string) => {
      select: (columns: string) => {
        eq: (column: string, value: string) => {
          maybeSingle: () => Promise<{ data: { status?: string } | null; error: { code?: string } | null }>;
        };
      };
    };
    auth: {
      admin: {
        generateLink: (params: { type: "recovery"; email: string }) => Promise<{
          data: {
            properties?: { hashed_token?: string };
            user?: { id?: string };
          } | null;
          error: { status?: number; code?: string } | null;
        }>;
      };
    };
  };
  fetchImpl?: typeof fetch;
}

export async function handleVerifyRecoveryOtp(
  req: Request,
  deps: VerifyRecoveryDeps = {},
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonNoStore({ error: "Method not allowed" }, 405);
  }

  const getEnv = deps.getEnv ?? ((k: string) => Deno.env.get(k));
  const supabaseUrl = getEnv("SUPABASE_URL");
  const serviceRoleKey = getEnv("SUPABASE_SERVICE_ROLE_KEY");
  const anonKey = getEnv("SUPABASE_ANON_KEY");
  const pepper = getEnv("RECOVERY_OTP_PEPPER");

  if (
    !supabaseUrl ||
    !serviceRoleKey ||
    !anonKey ||
    !pepper ||
    pepper.length < MIN_PEPPER_LENGTH
  ) {
    return jsonNoStore({ error: "Server configuration error" }, 500);
  }

  let rawPayload: unknown;
  try {
    rawPayload = await req.json();
  } catch {
    return jsonNoStore({ error: GENERIC_INVALID_MESSAGE }, 400);
  }

  if (
    !isPlainObject(rawPayload) ||
    typeof rawPayload.email !== "string" ||
    typeof rawPayload.code !== "string"
  ) {
    return jsonNoStore({ error: GENERIC_INVALID_MESSAGE }, 400);
  }

  const email = normalizeEmail(rawPayload.email);
  const code = rawPayload.code.trim();

  if (!isValidEmail(email) || !/^\d{6}$/.test(code)) {
    return jsonNoStore({ error: GENERIC_INVALID_MESSAGE }, 400);
  }

  const candidateHash = await hashRecoveryOtp(email, code, pepper);

  const admin = deps.createAdminClient
    ? deps.createAdminClient(supabaseUrl, serviceRoleKey)
    : createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

  // Atomic attempt increment & consumption (max 5 attempts, 10-min TTL, constant-time compare).
  const { data: consumeResult, error: consumeError } = await admin.rpc(
    "consume_recovery_otp_attempt",
    {
      p_email: email,
      p_code_hash: candidateHash,
    },
  );

  if (consumeError || !isPlainObject(consumeResult)) {
    console.error("recovery_otp_consume_rpc_error", consumeError?.code ?? "unknown");
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  if (consumeResult.ok !== true) {
    // Anti-enumeration: ALL failure states return the exact same 400 response.
    return jsonNoStore({ error: GENERIC_INVALID_MESSAGE }, 400);
  }

  const verifiedUserId =
    typeof consumeResult.user_id === "string" ? consumeResult.user_id : "";
  if (!verifiedUserId) {
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  // Re-check profile rejection right before minting a recovery token to close the post-consume race window.
  const { data: profileRow, error: profileErr } = await admin
    .from("profiles")
    .select("status")
    .eq("id", verifiedUserId)
    .maybeSingle();
  if (profileErr) {
    console.error("recovery_otp_profile_recheck_error", profileErr.code ?? "unknown");
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }
  if (profileRow?.status === "rejected") {
    return jsonNoStore({ error: GENERIC_INVALID_MESSAGE }, 400);
  }

  // Mint a single-use GoTrue recovery token_hash without sending an email, then exchange server-side.
  const { data: linkData, error: linkError } = await admin.auth.admin.generateLink({
    type: "recovery",
    email,
  });

  const hashedToken = linkData?.properties?.hashed_token;
  const linkedUserId = linkData?.user?.id;
  if (
    linkError ||
    typeof hashedToken !== "string" ||
    !hashedToken ||
    linkedUserId !== verifiedUserId
  ) {
    console.error("recovery_otp_generate_link_error", linkError?.status ?? "mismatch");
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  const fetchImpl = deps.fetchImpl ?? fetch;
  let verifyRes: Response;
  try {
    verifyRes = await fetchImpl(`${supabaseUrl}/auth/v1/verify`, {
      method: "POST",
      headers: {
        apikey: anonKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        token_hash: hashedToken,
        type: "recovery",
      }),
    });
  } catch {
    console.error("recovery_otp_exchange_network_error");
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  if (!verifyRes.ok) {
    console.error("recovery_otp_exchange_http_error", verifyRes.status);
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  const verifyBody = await verifyRes.json().catch(() => null);
  const accessToken =
    isPlainObject(verifyBody) && typeof verifyBody.access_token === "string"
      ? verifyBody.access_token
      : "";
  const exchangedUserId =
    isPlainObject(verifyBody) &&
      isPlainObject(verifyBody.user) &&
      typeof verifyBody.user.id === "string"
      ? verifyBody.user.id
      : null;

  if (!accessToken || exchangedUserId !== verifiedUserId) {
    console.error("recovery_otp_exchange_invalid_payload");
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  // Return ONLY the short-lived access_token (omit refresh_token).
  return jsonNoStore({ ok: true, access_token: accessToken }, 200);
}
