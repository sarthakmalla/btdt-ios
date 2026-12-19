import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  extractBearerToken,
  generateSixDigitOtp,
  hashOtp,
  hasValidOtpPepper,
  isAcademicEmail,
  isPlainObject,
  jsonResponse,
  normalizeEmail,
} from "../_shared/edu-otp.ts";

const OTP_TTL_MINUTES = 10;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const resendApiKey = Deno.env.get("RESEND_API_KEY");
  const fromEmail = Deno.env.get("EDU_OTP_FROM_EMAIL");

  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse({ error: "Server configuration error" }, 500);
  }
  if (!hasValidOtpPepper()) {
    return jsonResponse({ error: "Server configuration error" }, 500);
  }
  if (!resendApiKey || !fromEmail) {
    return jsonResponse(
      { error: "Email delivery is not configured (missing RESEND_API_KEY or EDU_OTP_FROM_EMAIL)." },
      500,
    );
  }

  const token = extractBearerToken(req);
  if (!token) {
    return jsonResponse({ error: "Missing authorization token." }, 401);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: authData, error: authError } = await admin.auth.getUser(token);
  if (authError || !authData?.user) {
    return jsonResponse({ error: "Invalid or expired session." }, 401);
  }
  const userId = authData.user.id;

  let rawPayload: unknown;
  try {
    rawPayload = await req.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON body." }, 400);
  }

  if (!isPlainObject(rawPayload) || typeof rawPayload.edu_email !== "string") {
    return jsonResponse({ error: "Invalid request payload: edu_email must be a string." }, 400);
  }

  const eduEmail = normalizeEmail(rawPayload.edu_email);
  if (!isAcademicEmail(eduEmail)) {
    return jsonResponse(
      {
        error:
          "Please enter a valid university email (.edu, .ac.*, or a supported university domain), or upload your Student ID for manual review.",
      },
      400,
    );
  }

  const code = generateSixDigitOtp();
  let codeHash: string;
  try {
    codeHash = await hashOtp(userId, eduEmail, code);
  } catch {
    return jsonResponse({ error: "Server configuration error" }, 500);
  }
  const expiresAt = new Date(Date.now() + OTP_TTL_MINUTES * 60 * 1000).toISOString();

  // Atomic rate-limit check (60s cooldown, 5/hr per user, 3/hr per edu_email) + single active code
  const { data: issueResult, error: issueError } = await admin.rpc("issue_edu_otp_code", {
    p_user_id: userId,
    p_edu_email: eduEmail,
    p_code_hash: codeHash,
    p_expires_at: expiresAt,
  });

  if (issueError || !isPlainObject(issueResult)) {
    console.error("issue_edu_otp_code RPC error:", issueError);
    return jsonResponse({ error: "Could not process verification request." }, 500);
  }

  if (issueResult.ok !== true) {
    const status = typeof issueResult.status === "string" ? issueResult.status : "";
    if (status === "account_rejected") {
      return jsonResponse({ error: "Your account cannot perform verification." }, 403);
    }
    if (status === "cooldown") {
      const waitSec =
        typeof issueResult.retry_after_seconds === "number"
          ? issueResult.retry_after_seconds
          : 60;
      return jsonResponse(
        { error: `Please wait ${waitSec}s before requesting another code.` },
        429,
      );
    }
    if (status === "user_rate_limit") {
      return jsonResponse(
        { error: "Too many verification codes requested. Please try again in an hour." },
        429,
      );
    }
    if (status === "email_rate_limit") {
      return jsonResponse(
        { error: "Too many verification codes requested for this email. Please try again later." },
        429,
      );
    }
    return jsonResponse({ error: "Could not create verification code." }, 500);
  }

  const insertedId = typeof issueResult.id === "string" ? issueResult.id : null;
  if (!insertedId) {
    return jsonResponse({ error: "Could not create verification code." }, 500);
  }

  // Send OTP via Resend HTTP API
  const emailRes = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${resendApiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: fromEmail,
      to: [eduEmail],
      subject: "Your BTDT university verification code",
      html: `
        <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; max-width: 480px; margin: 0 auto; padding: 24px;">
          <h2 style="margin: 0 0 12px; color: #111827;">Verify your university email</h2>
          <p style="margin: 0 0 20px; color: #374151; font-size: 15px; line-height: 1.5;">
            Enter this 6-digit code in the BTDT app to verify your university email address:
          </p>
          <div style="font-size: 32px; font-weight: 700; letter-spacing: 6px; text-align: center; padding: 16px; background: #F3F4F6; border-radius: 12px; color: #111827;">
            ${code}
          </div>
          <p style="margin: 20px 0 0; color: #6B7280; font-size: 13px;">
            This code expires in ${OTP_TTL_MINUTES} minutes. If you did not request this, you can safely ignore this email.
          </p>
        </div>
      `,
      text: `Your BTDT university verification code is: ${code}\n\nThis code expires in ${OTP_TTL_MINUTES} minutes.`,
    }),
  });

  if (!emailRes.ok) {
    const errText = await emailRes.text().catch(() => "");
    console.error("Resend API error:", emailRes.status, errText);
    // Consume (do NOT delete) failed OTP so it cannot be verified AND rate limits remain enforced.
    const { error: invalidateError } = await admin
      .from("edu_otp_codes")
      .update({ consumed_at: new Date().toISOString() })
      .eq("id", insertedId);
    if (invalidateError) {
      console.error("edu_otp_codes invalidate-on-failure error:", invalidateError);
    }
    return jsonResponse(
      { error: "Failed to send verification email. Please check the address and try again." },
      502,
    );
  }

  return jsonResponse({
    ok: true,
    edu_email: eduEmail,
    expires_in_seconds: OTP_TTL_MINUTES * 60,
  });
});
