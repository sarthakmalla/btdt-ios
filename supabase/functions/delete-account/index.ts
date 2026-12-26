import { createClient } from "npm:@supabase/supabase-js@2";
import {
  corsHeaders,
  deleteAccountHandler,
  type DeleteProfileRpcResult,
} from "./handler.ts";

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !serviceRoleKey) {
    return new Response(
      JSON.stringify({ error: "Server configuration error" }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  return await deleteAccountHandler(req, {
    getUser: async (token: string) => {
      const { data, error } = await admin.auth.getUser(token);
      return {
        user: data?.user ? { id: data.user.id } : null,
        error,
      };
    },
    deleteProfileRpc: async (userId: string) => {
      const { data, error } = await admin.rpc("delete_user_account", {
        p_user_id: userId,
      });
      return {
        data: (data as DeleteProfileRpcResult | null) ?? null,
        error: error ? { code: error.code, message: error.message } : null,
      };
    },
    removeStorageObjects: async (bucket, paths) => {
      if (paths.length === 0) return { error: null };
      const { error } = await admin.storage.from(bucket).remove(paths);
      return { error };
    },
    deleteAuthUser: async (userId: string) => {
      // shouldSoftDelete = false (hard delete), freeing email for B-17 re-registration.
      const { error } = await admin.auth.admin.deleteUser(userId, false);
      return { error };
    },
    finalizeDeletionRpc: async (userId: string) => {
      const { error } = await admin.rpc("finalize_user_account_deletion", {
        p_user_id: userId,
      });
      return {
        error: error ? { code: error.code, message: error.message } : null,
      };
    },
    revokeUserSessions: async (token: string) => {
      await admin.auth.admin.signOut(token, "global");
    },
  });
});
