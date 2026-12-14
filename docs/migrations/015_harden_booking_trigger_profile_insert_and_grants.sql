-- Migration 015 (supersedes retired 014): Harden enforce_booking_integrity(),
-- profile self-insert RLS, one verified edu_email per account, function EXECUTE
-- privileges, and explicit mentor_busy_slots grants.
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- PREREQUISITE: run the duplicate check in supabase/tests/014_checks_and_tests.sql (section 0) first.
-- This migration aborts (and changes nothing) if duplicate verified edu_emails exist.
-- Historical rollback archived (DO NOT APPLY): archive/014_rollback.sql

-- 0. Safety guard: abort the whole migration if duplicate verified edu_emails exist.
do $$
declare
  dup_count integer;
begin
  select count(*) into dup_count
  from (
    select lower(edu_email)
    from public.profiles
    where edu_verified = true
    group by lower(edu_email)
    having count(*) > 1
  ) d;
  if dup_count > 0 then
    raise exception 'Migration 015 aborted: % duplicate verified edu_email value(s). Resolve them first (see supabase/tests/014_checks_and_tests.sql section 0).', dup_count;
  end if;
end;
$$;

-- 1. enforce_booking_integrity(): replace the broken `current_user` check.
--    Inside a SECURITY DEFINER function owned by postgres, `current_user` is always
--    'postgres', so the old guard never applied to app users (same bug fixed in 013).
--    Restricted callers = top-level trigger, untrusted JWT role (not '' or 'service_role'), not admin.
--    Behaviour change: a restricted INSERT with price_eur <> 0 now RAISES instead of
--    being silently coerced to 0 (Free Beta). Status is still forced to 'pending'.
create or replace function public.enforce_booking_integrity()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
begin
  if tg_op = 'INSERT' then
    if new.tier not in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge') then
      raise exception 'Unsupported booking tier';
    end if;
    if restricted then
      -- Free Beta: no payment is collected, so client bookings must record 0 EUR
      if coalesce(new.price_eur, 0) <> 0 then
        raise exception 'Free Beta: bookings must be created with price_eur = 0';
      end if;
      new.price_eur := 0;
      new.status := 'pending';
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
    end if;
  elsif tg_op = 'UPDATE' then
    if restricted then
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
        else
          raise exception 'Only booking participants may change booking status';
        end if;
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

-- 2. Profiles self-insert: non-admins may only create their own unverified,
--    zero-aura, pending student row.
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  with check (
    (id = auth.uid() and role = 'student' and status = 'pending' and edu_verified = false and aura = 0)
    or public.is_admin()
  );

-- 3. One verified edu_email per account (case-insensitive).
create unique index if not exists uq_profiles_verified_edu_email
  on public.profiles (lower(edu_email))
  where edu_verified = true;

-- 4. Function EXECUTE privileges.
--    Supabase default privileges grant EXECUTE to anon/authenticated/service_role on new
--    functions, so revoking from PUBLIC alone is not enough.
--    RLS helpers (called from policies; caller needs EXECUTE):
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;

revoke execute on function public.is_approved_group_member(uuid) from public, anon;
grant execute on function public.is_approved_group_member(uuid) to authenticated, service_role;

--    Trigger-only functions (EXECUTE is not checked when a trigger fires; nobody needs
--    to call these directly):
revoke execute on function public.enforce_booking_integrity() from public, anon, authenticated;
revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.sync_mentor_aura_from_reviews() from public, anon, authenticated;

-- 5. mentor_busy_slots: migration 006 enabled RLS + policies but never granted table
--    privileges explicitly (it relied on Supabase default privileges).
grant select, insert, delete on public.mentor_busy_slots to authenticated;

-- 6. Ensure the booking integrity trigger is attached. It was found missing on the live
--    database (only defined in supabase_schema.sql), so the function above never fired.
drop trigger if exists trg_enforce_booking_integrity on public.bookings;
create trigger trg_enforce_booking_integrity
  before insert or update on public.bookings
  for each row execute function public.enforce_booking_integrity();
