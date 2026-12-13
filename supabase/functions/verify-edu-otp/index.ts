import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  extractBearerToken,
  hashOtp,
  isAcademicEmail,
  jsonResponse,
  normalizeEmail,
  timingSafeEqualHex,
} from "../_shared/edu-otp.ts";

const MAX_ATTEMPTS = 5;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method not allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse({ error: "Server configuration error" }, 500);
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

  let payload: { edu_email?: string; code?: string };
  try {
    payload = await req.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON body." }, 400);
  }

  const eduEmail = normalizeEmail(payload.edu_email ?? "");
  const code = (payload.code ?? "").trim();

  if (!isAcademicEmail(eduEmail)) {
    return jsonResponse({ error: "Invalid university email address." }, 400);
  }
  if (!/^\d{6}$/.test(code)) {
    return jsonResponse({ error: "Please enter the 6-digit verification code." }, 400);
  }

  const { data: otpRow, error: fetchError } = await admin
    .from("edu_otp_codes")
    .select("id, code_hash, expires_at, attempts")
    .eq("user_id", userId)
    .eq("edu_email", eduEmail)
    .is("consumed_at", null)
    .order("created_at", { ascending: false })
    .limit(1)
    .maybeSingle();

  if (fetchError) {
    console.error("edu_otp_codes lookup error:", fetchError);
    return jsonResponse({ error: "Could not verify code. Please try again." }, 500);
  }

  if (!otpRow) {
    return jsonResponse(
      { error: "No active verification code found. Please request a new code." },
      400,
    );
  }

  if (new Date(otpRow.expires_at).getTime() <= Date.now()) {
    await admin
      .from("edu_otp_codes")
      .update({ consumed_at: new Date().toISOString() })
      .eq("id", otpRow.id);
    return jsonResponse(
      { error: "This verification code has expired. Please request a new one." },
      400,
    );
  }

  if (otpRow.attempts >= MAX_ATTEMPTS) {
    await admin
      .from("edu_otp_codes")
      .update({ consumed_at: new Date().toISOString() })
      .eq("id", otpRow.id);
    return jsonResponse(
      { error: "Too many incorrect attempts. Please request a new verification code." },
      400,
    );
  }

  const candidateHash = await hashOtp(userId, eduEmail, code);
  if (!timingSafeEqualHex(candidateHash, otpRow.code_hash)) {
    const nextAttempts = otpRow.attempts + 1;
    await admin
      .from("edu_otp_codes")
      .update({
        attempts: nextAttempts,
        ...(nextAttempts >= MAX_ATTEMPTS ? { consumed_at: new Date().toISOString() } : {}),
      })
      .eq("id", otpRow.id);

    const remaining = Math.max(0, MAX_ATTEMPTS - nextAttempts);
    return jsonResponse(
      {
        error:
          remaining > 0
            ? `Incorrect code. ${remaining} attempt${remaining === 1 ? "" : "s"} remaining.`
            : "Too many incorrect attempts. Please request a new verification code.",
      },
      400,
    );
  }

  // Mark OTP consumed
  const { error: consumeError } = await admin
    .from("edu_otp_codes")
    .update({ consumed_at: new Date().toISOString() })
    .eq("id", otpRow.id);

  if (consumeError) {
    console.error("edu_otp_codes consume error:", consumeError);
    return jsonResponse({ error: "Could not complete verification." }, 500);
  }

  // Update profiles.edu_verified = true and profiles.edu_email (allowed for service_role by trigger)
  const { error: profileError } = await admin
    .from("profiles")
    .update({
      edu_verified: true,
      edu_email: eduEmail,
    })
    .eq("id", userId);

  if (profileError) {
    console.error("profiles edu_verified update error:", profileError);
    return jsonResponse({ error: "Verified code, but failed to update profile." }, 500);
  }

  return jsonResponse({
    ok: true,
    edu_email: eduEmail,
    edu_verified: true,
  });
});
