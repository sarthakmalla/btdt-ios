import { createClient } from "@supabase/supabase-js";
import {
  purgeMentorIdsHandler,
  type FinalizePurgeResult,
  type RetentionDueRow,
} from "./handler.ts";

Deno.serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !serviceRoleKey) {
    return new Response(
      JSON.stringify({ error: "Server configuration error" }),
      {
        status: 500,
        headers: {
          "Content-Type": "application/json",
          "Cache-Control": "no-store",
        },
      },
    );
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  return await purgeMentorIdsHandler(req, {
    getPurgeSecret: () => Deno.env.get("MENTOR_ID_PURGE_SECRET"),
    listDueObjects: async (limit: number) => {
      const { data, error } = await admin
        .from("mentor_id_retention_due")
        .select("object_name, user_id, profile_status, decision_at")
        .order("decision_at", { ascending: true })
        .limit(limit);
      return {
        data: (data as RetentionDueRow[] | null) ?? null,
        error: error ? { message: error.message } : null,
      };
    },
    removeStorageObject: async (objectName: string) => {
      const { error } = await admin.storage
        .from("mentor-ids")
        .remove([objectName]);
      return { error: error ? { message: error.message } : null };
    },
    finalizePurgeRpc: async (row: RetentionDueRow) => {
      const { data, error } = await admin.rpc(
        "finalize_mentor_id_retention_purge",
        {
          p_object_name: row.object_name,
          p_user_id: row.user_id,
          p_profile_status: row.profile_status,
          p_decision_at: row.decision_at,
        },
      );
      return {
        data: (data as FinalizePurgeResult | null) ?? null,
        error: error ? { code: error.code, message: error.message } : null,
      };
    },
  });
});
