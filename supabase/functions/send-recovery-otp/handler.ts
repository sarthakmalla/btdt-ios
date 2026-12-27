import { createClient } from "@supabase/supabase-js";
import {
  corsHeaders,
  generateSixDigitOtp,
  isPlainObject,
  normalizeEmail,
} from "../_shared/edu-otp.ts";

const OTP_TTL_MINUTES = 10;
const MIN_PEPPER_LENGTH = 16;
const MAX_EMAIL_LENGTH = 320;
const TARGET_MIN_DURATION_MS = 650;
const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

export const GENERIC_SUCCESS_MESSAGE =
  "If an account exists for that email, a 6-digit code has been sent.";
export const GENERIC_RATE_LIMIT_MESSAGE =
  "Too many attempts. Please wait a moment and try again.";
export const GENERIC_FAILURE_MESSAGE =
  "Unable to process your request right now. Please try again.";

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

export async function hashClientIp(ip: string, pepper: string): Promise<string> {
  return await hmacSha256Hex(pepper, `recovery-ip:${ip.trim().toLowerCase()}`);
}

// Defense-in-depth IP extraction behind authoritative per-email 60s/3hr and 5-attempt caps.
// Prefer proxy-overwritten x-real-ip, else the rightmost proxy-appended x-forwarded-for hop
// (avoiding client-spoofable leftmost x-forwarded-for entries and unstripped cf-connecting-ip).
function extractClientIp(req: Request): string | null {
  const realIp = req.headers.get("x-real-ip")?.trim();
  if (realIp && realIp.length <= 128) return realIp;

  const forwarded = req.headers.get("x-forwarded-for");
  if (forwarded) {
    const parts = forwarded.split(",").map((p) => p.trim()).filter(Boolean);
    const rightmost = parts[parts.length - 1];
    if (rightmost && rightmost.length <= 128) return rightmost;
  }

  return null;
}

function isValidEmail(email: string): boolean {
  return email.length > 0 && email.length <= MAX_EMAIL_LENGTH && EMAIL_REGEX.test(email);
}

function defaultFloorWithJitterMs(): number {
  const buf = new Uint32Array(1);
  crypto.getRandomValues(buf);
  return TARGET_MIN_DURATION_MS + (buf[0] % 51); // 650..700ms floor applied to BOTH real & dummy paths
}

async function padToFloor(
  startedAtMs: number,
  nowFn: () => number,
  sleepFn: (ms: number) => Promise<void>,
): Promise<void> {
  const targetMs = defaultFloorWithJitterMs();
  const elapsed = Math.max(0, nowFn() - startedAtMs);
  const remaining = targetMs - elapsed;
  if (remaining > 0) {
    await sleepFn(remaining);
  }
}

export interface SendRecoveryDeps {
  getEnv?: (key: string) => string | undefined;
  createAdminClient?: (url: string, serviceRoleKey: string) => {
    rpc: (
      fn: string,
      params: Record<string, unknown>,
    ) => Promise<{ data: unknown; error: { code?: string } | null }>;
    from: (table: string) => {
      update: (values: Record<string, unknown>) => {
        eq: (column: string, value: string) => Promise<{ error: { code?: string } | null }>;
      };
    };
  };
  fetchImpl?: typeof fetch;
  generateOtp?: () => string;
  sleep?: (ms: number) => Promise<void>;
  now?: () => number;
}

export async function handleSendRecoveryOtp(
  req: Request,
  deps: SendRecoveryDeps = {},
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
  const pepper = getEnv("RECOVERY_OTP_PEPPER");
  const resendApiKey = getEnv("RESEND_API_KEY");
  const fromEmail = getEnv("RECOVERY_OTP_FROM_EMAIL") || getEnv("EDU_OTP_FROM_EMAIL");

  if (
    !supabaseUrl ||
    !serviceRoleKey ||
    !pepper ||
    pepper.length < MIN_PEPPER_LENGTH ||
    !resendApiKey ||
    !fromEmail
  ) {
    return jsonNoStore({ error: "Server configuration error" }, 500);
  }

  let rawPayload: unknown;
  try {
    rawPayload = await req.json();
  } catch {
    return jsonNoStore({ error: "Enter a valid email address." }, 400);
  }

  if (!isPlainObject(rawPayload) || typeof rawPayload.email !== "string") {
    return jsonNoStore({ error: "Enter a valid email address." }, 400);
  }

  const email = normalizeEmail(rawPayload.email);
  if (!isValidEmail(email)) {
    return jsonNoStore({ error: "Enter a valid email address." }, 400);
  }

  const generateOtp = deps.generateOtp ?? generateSixDigitOtp;
  const nowFn = deps.now ?? Date.now;
  const sleepFn = deps.sleep ?? ((ms: number) => new Promise((r) => setTimeout(r, ms)));
  const requestStartedAt = nowFn();
  const code = generateOtp();
  const codeHash = await hashRecoveryOtp(email, code, pepper);
  const expiresAt = new Date(requestStartedAt + OTP_TTL_MINUTES * 60 * 1000).toISOString();

  const clientIp = extractClientIp(req);
  const ipHash = clientIp ? await hashClientIp(clientIp, pepper) : null;

  const admin = deps.createAdminClient
    ? deps.createAdminClient(supabaseUrl, serviceRoleKey)
    : createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

  const { data: issueResult, error: issueError } = await admin.rpc("issue_recovery_otp_code", {
    p_email: email,
    p_code_hash: codeHash,
    p_expires_at: expiresAt,
    p_ip_hash: ipHash,
  });

  if (issueError || !isPlainObject(issueResult)) {
    console.error("recovery_otp_issue_rpc_error", issueError?.code ?? "unknown");
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  if (issueResult.ok !== true) {
    const status = typeof issueResult.status === "string" ? issueResult.status : "";
    if (status === "cooldown" || status === "email_rate_limit" || status === "ip_rate_limit") {
      return jsonNoStore({ error: GENERIC_RATE_LIMIT_MESSAGE }, 429);
    }
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  // Unknown, deleted, banned, or rejected accounts: do NOT send email; pad to fixed floor & return identical 200 OK.
  if (issueResult.should_send !== true) {
    await padToFloor(requestStartedAt, nowFn, sleepFn);
    return jsonNoStore({ ok: true, message: GENERIC_SUCCESS_MESSAGE }, 200);
  }

  const insertedId = typeof issueResult.id === "string" ? issueResult.id : null;
  if (!insertedId) {
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 500);
  }

  const fetchImpl = deps.fetchImpl ?? fetch;
  let emailRes: Response;
  try {
    emailRes = await fetchImpl("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: fromEmail,
        to: [email],
        subject: "Reset your BTDT password",
        html: `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <meta name="color-scheme" content="light" />
  <meta name="supported-color-schemes" content="light" />
  <title>Reset your BTDT password</title>
</head>
<body style="margin:0;padding:0;background-color:#F6F4EF;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;color:#1C1917;-webkit-font-smoothing:antialiased;">
  <div style="display:none;max-height:0;overflow:hidden;opacity:0;mso-hide:all;">
    Your 6-digit BTDT password reset code (expires in ${OTP_TTL_MINUTES} minutes).
  </div>
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background-color:#F6F4EF;padding:36px 16px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="max-width:520px;background-color:#FFFFFF;border-radius:20px;border:1px solid #EAE5DC;overflow:hidden;box-shadow:0 6px 24px rgba(28,25,23,0.06);">
          <tr>
            <td align="center" style="padding:36px 32px 20px 32px;">
              <img
                src="${supabaseUrl}/storage/v1/object/public/avatars/email-logo.png"
                alt="BTDT"
                width="56"
                height="56"
                style="display:block;width:56px;height:56px;border-radius:14px;margin:0 auto 12px auto;font-size:20px;font-weight:700;color:#1C1917;"
              />
              <div style="font-size:13px;font-weight:700;letter-spacing:1.6px;text-transform:uppercase;color:#E84A24;">
                BTDT
              </div>
            </td>
          </tr>
          <tr>
            <td style="padding:8px 36px 32px 36px;text-align:center;">
              <h1 style="margin:0 0 12px 0;font-size:24px;line-height:30px;font-weight:700;color:#1C1917;">
                Reset your password
              </h1>
              <p style="margin:0 0 24px 0;font-size:15px;line-height:23px;color:#57534E;">
                Enter this 6-digit verification code in the BTDT app to choose a new password:
              </p>
              <div style="margin:0 auto 24px auto;padding:18px 24px;background-color:#F6F4EF;border:1px solid #EAE5DC;border-radius:14px;font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;font-size:32px;line-height:38px;font-weight:700;letter-spacing:8px;color:#1C1917;text-align:center;">
                ${code}
              </div>
              <p style="margin:0;font-size:13px;line-height:20px;color:#78716C;">
                This code expires in ${OTP_TTL_MINUTES} minutes and can only be used once. If you didn&rsquo;t request a password reset, you can safely ignore this email &mdash; your password will stay unchanged.
              </p>
            </td>
          </tr>
        </table>
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="max-width:520px;">
          <tr>
            <td align="center" style="padding:20px 16px 8px 16px;font-size:12px;line-height:18px;color:#78716C;">
              <strong>BTDT</strong> &middot;
              <a href="https://btdt.study" style="color:#78716C;text-decoration:none;">btdt.study</a> &middot;
              <a href="mailto:support@btdt.study" style="color:#78716C;text-decoration:none;">support@btdt.study</a>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`,
        text: `Reset your BTDT password\n\nEnter this 6-digit verification code in the BTDT app to choose a new password: ${code}\n\nThis code expires in ${OTP_TTL_MINUTES} minutes and can only be used once. If you did not request a password reset, you can safely ignore this email — your password will stay unchanged.\n\nBTDT · https://btdt.study · support@btdt.study`,
      }),
    });
  } catch {
    emailRes = new Response(null, { status: 502 });
  }

  if (!emailRes.ok) {
    console.error("recovery_otp_resend_error", emailRes.status);
    // Consume (do NOT delete) failed OTP so it cannot be verified AND rate limits remain enforced.
    const { error: invalidateError } = await admin
      .from("recovery_otp_codes")
      .update({ consumed_at: new Date().toISOString() })
      .eq("id", insertedId);
    if (invalidateError) {
      console.error("recovery_otp_invalidate_error", invalidateError.code ?? "unknown");
    }
    return jsonNoStore({ error: GENERIC_FAILURE_MESSAGE }, 502);
  }

  // Pad real send path to the same total duration floor so registered vs unknown latency distributions align.
  await padToFloor(requestStartedAt, nowFn, sleepFn);
  return jsonNoStore({ ok: true, message: GENERIC_SUCCESS_MESSAGE }, 200);
}
