import { createClient } from "@supabase/supabase-js";
import {
  moderateLayer1,
  moderateWithOpenAi,
  parseCsvSecret,
} from "../_shared/moderation.ts";
import {
  checkBookingBurstLimit,
  createBookingHandler,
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

  return await createBookingHandler(req, {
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
        .select("status")
        .eq("id", studentId)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return data?.status === "approved";
    },
    checkBurstLimit: (studentId: string) => checkBookingBurstLimit(studentId),
    checkBookingEligibility: async (studentId: string, mentorId: string) => {
      const oneHourAgoIso = new Date(Date.now() - 60 * 60 * 1000).toISOString();
      const [mentorRes, countRes] = await Promise.all([
        admin
          .from("profiles")
          .select("id")
          .eq("id", mentorId)
          .eq("role", "mentor")
          .eq("status", "approved")
          .maybeSingle(),
        admin
          .from("bookings")
          .select("id", { count: "exact", head: true })
          .eq("student_id", studentId)
          .gte("created_at", oneHourAgoIso),
      ]);
      if (mentorRes.error) throw mentorRes.error;
      if (countRes.error) throw countRes.error;
      if ((countRes.count ?? 0) >= 10) return "rate_limited";
      if (!mentorRes.data) return "invalid_mentor";
      return "ok";
    },
    moderate: moderateLayer1,
    moderateLayer2: moderateWithOpenAi,
    moderationOptions: {
      blockedDomains,
      blockedTerms,
      openAiApiKey,
    },
    createBooking: async (params) => {
      const { data, error } = await admin.rpc("mod_create_booking", params);
      return {
        data: (data as Record<string, unknown> | null) ?? null,
        error: error ? { code: error.code, message: error.message } : null,
      };
    },
  });
});
