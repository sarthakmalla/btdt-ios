import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  extractBearerToken,
  generateSixDigitOtp,
  hashOtp,
  isAcademicEmail,
  jsonResponse,
  normalizeEmail,
} from "../_shared/edu-otp.ts";

const OTP_TTL_MINUTES = 10;
const COOLDOWN_SECONDS = 60;
const MAX_PER_HOUR = 5;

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

  let payload: { edu_email?: string };
  try {
    payload = await req.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON body." }, 400);
  }

  const eduEmail = normalizeEmail(payload.edu_email ?? "");
  if (!isAcademicEmail(eduEmail)) {
    return jsonResponse(
      {
        error:
          "Please enter a valid university email (.edu, .ac.*, or a supported university domain), or upload your Student ID for manual review.",
      },
      400,
    );
  }

  // Rate limiting: 1 code per 60s, max 5 codes per hour per user
  const oneHourAgo = new Date(Date.now() - 60 * 60 * 1000).toISOString();
  const { data: recentCodes, error: rateError } = await admin
    .from("edu_otp_codes")
    .select("id, created_at")
    .eq("user_id", userId)
    .gte("created_at", oneHourAgo)
    .order("created_at", { ascending: false });

  if (rateError) {
    console.error("edu_otp_codes rate check error:", rateError);
    return jsonResponse({ error: "Could not process verification request." }, 500);
  }

  if (recentCodes && recentCodes.length > 0) {
    const latestTs = new Date(recentCodes[0].created_at).getTime();
    const elapsedSec = Math.floor((Date.now() - latestTs) / 1000);
    if (elapsedSec < COOLDOWN_SECONDS) {
      const waitSec = COOLDOWN_SECONDS - elapsedSec;
      return jsonResponse(
        { error: `Please wait ${waitSec}s before requesting another code.` },
        429,
      );
    }
    if (recentCodes.length >= MAX_PER_HOUR) {
      return jsonResponse(
        { error: "Too many verification codes requested. Please try again in an hour." },
        429,
      );
    }
  }

  const code = generateSixDigitOtp();
  const codeHash = await hashOtp(userId, eduEmail, code);
  const expiresAt = new Date(Date.now() + OTP_TTL_MINUTES * 60 * 1000).toISOString();

  // Invalidate any prior unconsumed codes for this user + email
  await admin
    .from("edu_otp_codes")
    .update({ consumed_at: new Date().toISOString() })
    .eq("user_id", userId)
    .eq("edu_email", eduEmail)
    .is("consumed_at", null);

  const { data: inserted, error: insertError } = await admin
    .from("edu_otp_codes")
    .insert({
      user_id: userId,
      edu_email: eduEmail,
      code_hash: codeHash,
      expires_at: expiresAt,
    })
    .select("id")
    .single();

  if (insertError || !inserted) {
    console.error("edu_otp_codes insert error:", insertError);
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
            Enter this 6-digit code in the BTDT app to verify <strong>${eduEmail}</strong>:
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
    // Clean up inserted OTP so the user isn't blocked by cooldown on delivery failure
    await admin.from("edu_otp_codes").delete().eq("id", inserted.id);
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
