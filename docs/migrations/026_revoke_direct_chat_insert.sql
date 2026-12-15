-- Migration 026: Revoke direct INSERT on chat_messages and peer_group_messages
-- (Phase D of SafeChat write-proxy)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- PRE-REQUISITES (DO NOT APPLY OUT OF ORDER):
--   1. Phase C iOS app build (routing DM and group sends through send-chat-message)
--      must already be live with verified adoption (e.g. >=95% active sessions on
--      Phase C, or zero active pre-Phase-C TestFlight/prod builds) — earlier builds
--      posting directly to PostgREST will fail with SQLSTATE 42501 (permission denied)
--      once this migration runs.
--   2. Migration 025 (docs/migrations/025_mod_insert_chat_message_rpc.sql) must
--      already be applied (enforced by the prerequisite guard below).
--   3. Edge Function supabase/functions/send-chat-message must be deployed and verified.
--
-- What this migration enforces:
--   1. Verifies public.mod_insert_chat_message(...) from Migration 025 exists before
--      removing direct INSERT paths (fail-closed guard against accidental out-of-order apply).
--   2. Drops both direct INSERT RLS policies on public.chat_messages and
--      public.peer_group_messages.
--   3. Revokes table INSERT privilege on public.chat_messages and
--      public.peer_group_messages from public, anon, and authenticated.
--   4. Preserves SELECT policies/grants, Realtime replication, admin DELETE on
--      public.peer_group_messages, service_role privileges + mod_insert_chat_message,
--      and public.chat_reports / public.peer_group_message_reports untouched.

-- ==========================================
-- 1. PREREQUISITE GUARD (MIGRATION 025 RPC)
-- ==========================================
do $$
begin
  if to_regprocedure('public.mod_insert_chat_message(text,uuid,uuid,text,text,text,text)') is null then
    raise exception 'Migration 026 prerequisite missing: apply Migration 025 (public.mod_insert_chat_message) before revoking direct chat INSERT';
  end if;
end;
$$;

-- ==========================================
-- 2. DROP DIRECT INSERT RLS POLICIES
-- ==========================================
drop policy if exists "Thread participants can send messages" on public.chat_messages;
drop policy if exists "Approved group members can send group messages" on public.peer_group_messages;

-- ==========================================
-- 3. REVOKE DIRECT INSERT PRIVILEGES
-- ==========================================
revoke insert on public.chat_messages, public.peer_group_messages
  from public, anon, authenticated;

-- ==========================================
-- 4. EMERGENCY ROLLBACK RUNBOOK (COMMENTED OUT — MANUAL BREAK-GLASS ONLY)
-- ==========================================
-- WARNING: Restoring direct INSERT reopens the unmoderated PostgREST write path.
-- Only run manually if send-chat-message / mod_insert_chat_message suffers a prod
-- outage or an unexpected pre-Phase-C client population is blocked. Re-apply
-- Migration 026 as soon as the incident is resolved.
--
--   grant insert on public.chat_messages, public.peer_group_messages to authenticated;
--
--   drop policy if exists "Thread participants can send messages" on public.chat_messages;
--   create policy "Thread participants can send messages"
--     on public.chat_messages for insert
--     to authenticated
--     with check (
--       public.is_approved((select auth.uid()))
--       and sender_id = (select auth.uid())
--       and exists (
--         select 1 from public.chat_threads t
--         where t.id = thread_id and (t.student_id = (select auth.uid()) or t.mentor_id = (select auth.uid()))
--       )
--     );
--
--   drop policy if exists "Approved group members can send group messages" on public.peer_group_messages;
--   create policy "Approved group members can send group messages"
--     on public.peer_group_messages for insert
--     to authenticated
--     with check (
--       public.is_approved((select auth.uid()))
--       and sender_id = (select auth.uid())
--       and public.is_approved_group_member(group_id)
--     );
