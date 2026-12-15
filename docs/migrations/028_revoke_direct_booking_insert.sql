-- Migration 028: Revoke direct INSERT on public.bookings (Phase E2 of moderated booking write-proxy)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- PRE-REQUISITES (DO NOT APPLY OUT OF ORDER):
--   1. Phase E2 iOS app build (routing booking creation through create-booking)
--      must already be live with verified adoption (e.g. >=95% active sessions on
--      Phase E2, or zero active pre-E2 TestFlight/prod builds) — earlier builds
--      posting directly to PostgREST (/rest/v1/bookings) or calling public.create_booking(...)
--      will fail with SQLSTATE 42501 (permission denied for table bookings) once
--      this migration runs.
--   2. Migration 027 (docs/migrations/027_mod_create_booking_rpc.sql) must already
--      be applied (enforced by the prerequisite guard below).
--   3. Edge Function supabase/functions/create-booking must be deployed and verified.
--
-- What this migration enforces:
--   1. Verifies public.mod_create_booking(...) from Migration 027 exists before
--      removing direct INSERT paths (fail-closed guard against accidental out-of-order apply).
--   2. Drops the direct INSERT RLS policy "Students can create bookings" on public.bookings.
--   3. Revokes table INSERT privilege on public.bookings from public, anon, and authenticated.
--   4. Preserves SELECT and UPDATE policies/grants on public.bookings, Realtime replication,
--      public.create_booking(...) and public.mod_create_booking(...) EXECUTE grants (note:
--      because create_booking is SECURITY INVOKER, authenticated calls fail closed with 42501
--      once table INSERT is revoked), trg_enforce_booking_integrity / enforce_booking_integrity(),
--      and service_role privileges untouched.

-- ==========================================
-- 1. PREREQUISITE GUARD (MIGRATION 027 RPC)
-- ==========================================
do $$
begin
  if to_regprocedure('public.mod_create_booking(uuid,uuid,text,timestamptz,text,text,integer)') is null then
    raise exception 'Migration 028 prerequisite missing: apply Migration 027 (public.mod_create_booking) before revoking direct bookings INSERT';
  end if;
end;
$$;

-- ==========================================
-- 2. DROP DIRECT INSERT RLS POLICY
-- ==========================================
drop policy if exists "Students can create bookings" on public.bookings;

-- ==========================================
-- 3. REVOKE DIRECT INSERT PRIVILEGES
-- ==========================================
revoke insert on public.bookings
  from public, anon, authenticated;

-- ==========================================
-- 4. EMERGENCY ROLLBACK RUNBOOK (COMMENTED OUT — MANUAL BREAK-GLASS ONLY)
-- ==========================================
-- WARNING: Restoring direct INSERT reopens the unmoderated PostgREST / create_booking write path
-- (bypassing Edge Function moderation and the mod_create_booking hourly rate limit).
-- Only run manually if create-booking / mod_create_booking suffers a prod outage or an
-- unexpected pre-E2 client population is blocked. Re-apply Migration 028 as soon as the
-- incident is resolved.
--
--   grant insert on public.bookings to authenticated;
--
--   drop policy if exists "Students can create bookings" on public.bookings;
--   create policy "Students can create bookings"
--     on public.bookings for insert
--     to authenticated
--     with check (
--       public.is_approved((select auth.uid()))
--       and student_id = (select auth.uid())
--       and student_id <> mentor_id
--       and exists (
--         select 1
--         from public.profiles mp
--         where mp.id = mentor_id
--           and mp.role = 'mentor'
--           and mp.status = 'approved'
--       )
--     );
