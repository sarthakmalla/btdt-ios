import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  extractBearerToken,
  hashOtp,
  hasValidOtpPepper,
  isAcademicEmail,
  isPlainObject,
  jsonResponse,
  normalizeEmail,
} from "../_shared/edu-otp.ts";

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
  if (!hasValidOtpPepper()) {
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

  let rawPayload: unknown;
  try {
    rawPayload = await req.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON body." }, 400);
  }

  if (
    !isPlainObject(rawPayload) ||
    typeof rawPayload.edu_email !== "string" ||
    typeof rawPayload.code !== "string"
  ) {
    return jsonResponse(
      { error: "Invalid request payload: edu_email and code must be strings." },
      400,
    );
  }

  const eduEmail = normalizeEmail(rawPayload.edu_email);
  const code = rawPayload.code.trim();

  if (!isAcademicEmail(eduEmail)) {
    return jsonResponse({ error: "Invalid university email address." }, 400);
  }
  if (!/^\d{6}$/.test(code)) {
    return jsonResponse({ error: "Please enter the 6-digit verification code." }, 400);
  }

  let candidateHash: string;
  try {
    candidateHash = await hashOtp(userId, eduEmail, code);
  } catch {
    return jsonResponse({ error: "Server configuration error" }, 500);
  }

  // Pre-check verified-email uniqueness before consuming (also enforced atomically inside RPC).
  const { data: existingVerified, error: dupCheckError } = await admin
    .from("profiles")
    .select("id")
    .eq("edu_verified", true)
    .eq("edu_email", eduEmail)
    .neq("id", userId)
    .maybeSingle();

  if (dupCheckError) {
    console.error("profiles edu_email uniqueness check error:", dupCheckError);
    return jsonResponse({ error: "Could not verify code. Please try again." }, 500);
  }
  if (existingVerified) {
    return jsonResponse(
      { error: "This university email is already verified by another account." },
      409,
    );
  }

  // Atomic attempt increment & consumption via SQL RPC
  const { data: consumeResult, error: consumeError } = await admin.rpc("consume_otp_attempt", {
    p_user_id: userId,
    p_edu_email: eduEmail,
    p_code_hash: candidateHash,
  });

  if (consumeError || !isPlainObject(consumeResult)) {
    console.error("consume_otp_attempt RPC error:", consumeError);
    return jsonResponse({ error: "Could not verify code. Please try again." }, 500);
  }

  if (consumeResult.ok !== true) {
    const status = typeof consumeResult.status === "string" ? consumeResult.status : "";
    if (status === "account_rejected") {
      return jsonResponse({ error: "Your account cannot perform verification." }, 403);
    }
    if (status === "email_already_verified") {
      return jsonResponse(
        { error: "This university email is already verified by another account." },
        409,
      );
    }
    if (status === "expired") {
      return jsonResponse(
        { error: "This verification code has expired. Please request a new one." },
        400,
      );
    }
    if (status === "too_many_attempts") {
      return jsonResponse(
        { error: "Too many incorrect attempts. Please request a new verification code." },
        400,
      );
    }
    if (status === "invalid_code") {
      const remaining =
        typeof consumeResult.attempts_remaining === "number"
          ? Math.max(0, consumeResult.attempts_remaining)
          : 0;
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
    return jsonResponse(
      { error: "No active verification code found. Please request a new code." },
      400,
    );
  }

  // Profile update (edu_verified = true, edu_email) committed atomically inside consume_otp_attempt.
  return jsonResponse({
    ok: true,
    edu_email: eduEmail,
    edu_verified: true,
  });
});
