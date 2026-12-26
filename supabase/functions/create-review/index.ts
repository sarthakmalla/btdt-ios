import { createClient } from "@supabase/supabase-js";
import {
  moderateLayer1,
  moderateWithOpenAi,
  parseCsvSecret,
} from "../_shared/moderation.ts";
import {
  checkReviewBurstLimit,
  createReviewHandler,
  corsHeaders,
} from "./handler.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !serviceRoleKey) {
    return new Response(JSON.stringify({ error: "Server configuration error" }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const blockedDomains = parseCsvSecret(Deno.env.get("MODERATION_BLOCKED_DOMAINS"));
  const blockedTerms = parseCsvSecret(Deno.env.get("MODERATION_BLOCKED_TERMS"));
  const openAiApiKey = Deno.env.get("OPENAI_API_KEY");

  return await createReviewHandler(req, {
    getUser: async (token: string) => {
      const { data, error } = await admin.auth.getUser(token);
      return {
        user: data?.user ? { id: data.user.id } : null,
        error,
      };
    },
    isApprovedStudent: async (studentId: string) => {
      const { data, error } = await admin
        .from("profiles")
        .select("role, status")
        .eq("id", studentId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return data?.role === "student" && data?.status === "approved";
    },
    checkBurstLimit: (studentId: string) => checkReviewBurstLimit(studentId),
    checkReviewEligibility: async (
      studentId: string,
      bookingId: string,
      mentorId: string,
    ) => {
      const [bookingRes, existingReviewRes] = await Promise.all([
        admin
          .from("bookings")
          .select("id")
          .eq("id", bookingId)
          .eq("student_id", studentId)
          .eq("mentor_id", mentorId)
          .eq("status", "completed")
          .maybeSingle(),
        admin
          .from("mentor_reviews")
          .select("id")
          .eq("booking_id", bookingId)
          .maybeSingle(),
      ]);
      if (bookingRes.error) throw bookingRes.error;
      if (existingReviewRes.error) throw existingReviewRes.error;
      if (!bookingRes.data) return "invalid_booking";
      if (existingReviewRes.data) return "already_reviewed";
      return "ok";
    },
    moderate: moderateLayer1,
    moderateLayer2: moderateWithOpenAi,
    moderationOptions: {
      blockedDomains,
      blockedTerms,
      openAiApiKey,
    },
    createReview: async (params) => {
      const { data, error } = await admin.rpc("mod_create_review", params);
      return {
        data: (data as Record<string, unknown> | null) ?? null,
        error: error ? { code: error.code, message: error.message } : null,
      };
    },
  });
});
