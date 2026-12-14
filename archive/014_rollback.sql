-- ============================================================================
-- DO NOT APPLY — ARCHIVED HISTORICAL ROLLBACK ONLY
-- ============================================================================
-- NEVER execute this file against production, staging, or automated DB resets.
-- Running this script reintroduces critical security regressions:
--   1. Restores the broken 007 `current_user` trigger (bypasses booking guards).
--   2. Weakens the profiles self-insert RLS policy.
--   3. Drops the unique verified edu_email index.
--   4. Re-grants EXECUTE on security-critical functions to public/anon/authenticated.
-- Kept under archive/ solely for historical audit traceability.
-- ============================================================================
--
-- Original header (archived rollback for former Migration 014, now 015):
-- WARNING: step 1 restores the 007 trigger, which contains the known `current_user`
-- bypass (booking guards do not apply to app users). Only roll back if 014 breaks the app.

-- 1. Restore enforce_booking_integrity() exactly as in migration 007.
create or replace function public.enforce_booking_integrity()
returns trigger as $$
begin
  if tg_op = 'INSERT' then
    if new.tier not in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge') then
      raise exception 'Unsupported booking tier';
    end if;
    if not public.is_admin() and current_user not in ('postgres', 'service_role') then
      new.price_eur := 0;
      new.status := 'pending';
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
    end if;
  elsif tg_op = 'UPDATE' then
    if not public.is_admin() and current_user not in ('postgres', 'service_role') then
      if new.student_id is distinct from old.student_id
         or new.mentor_id is distinct from old.mentor_id
         or new.tier is distinct from old.tier
         or new.price_eur is distinct from old.price_eur
         or new.scheduled_at is distinct from old.scheduled_at
         or new.slot_label is distinct from old.slot_label
         or new.notes is distinct from old.notes then
        raise exception 'Booking parties, schedule, topic, tier, and price cannot be modified';
      end if;
      if new.status is distinct from old.status then
        if auth.uid() = old.student_id then
          if old.status not in ('pending', 'confirmed') or new.status <> 'cancelled' then
            raise exception 'Students may only cancel pending or confirmed bookings';
          end if;
        elsif auth.uid() = old.mentor_id then
          if old.status = 'pending' and new.status not in ('confirmed', 'cancelled') then
            raise exception 'Pending bookings may only be confirmed or cancelled';
          elsif old.status = 'confirmed' and new.status not in ('completed', 'cancelled') then
            raise exception 'Confirmed bookings may only be completed or cancelled';
          elsif old.status in ('completed', 'cancelled') then
            raise exception 'Finalized bookings cannot transition to %', new.status;
          end if;
        end if;
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

-- 2. Restore the migration 009 profile insert policy.
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  with check (
    (id = auth.uid() and role = 'student' and status = 'pending')
    or public.is_admin()
  );

-- 3. Drop the verified edu_email unique index.
drop index if exists public.uq_profiles_verified_edu_email;

-- 4. Restore Supabase-default function EXECUTE grants.
grant execute on function public.is_admin() to public, anon, authenticated, service_role;
grant execute on function public.is_approved_group_member(uuid) to anon, service_role;  -- 004 had revoked PUBLIC
grant execute on function public.enforce_booking_integrity() to public, anon, authenticated;
grant execute on function public.prevent_role_status_escalation() to public, anon, authenticated;
grant execute on function public.handle_new_user() to public, anon, authenticated;
grant execute on function public.sync_mentor_aura_from_reviews() to anon, authenticated;  -- 005 had revoked PUBLIC

-- 5. mentor_busy_slots grants are intentionally NOT revoked: the app needs them, and
--    before 014 they most likely already existed via Supabase default privileges.
--    Only if you are sure they did not exist before, uncomment:
-- revoke select, insert, delete on public.mentor_busy_slots from authenticated;
