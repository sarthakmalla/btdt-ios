-- Migration 013: Fix prevent_role_status_escalation() bypass caused by current_user
-- inside a SECURITY DEFINER function, and reset edu_verified on edu_email change.
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- Why the previous check was broken:
-- Because prevent_role_status_escalation() is declared SECURITY DEFINER and owned by
-- `postgres`, PostgreSQL sets `current_user` to the function owner ('postgres') for
-- the entire body of the function regardless of who executed the UPDATE. As a result,
-- `current_user not in ('postgres', 'service_role')` always evaluated to FALSE,
-- silently disabling all role/status/verification/aura escalation guards for every
-- authenticated user.
--
-- Fix:
-- Check `auth.role()` (from the PostgREST JWT context: 'authenticated', 'anon',
-- 'service_role', or NULL in direct SQL sessions) and `pg_trigger_depth() > 1`
-- (to allow nested internal triggers such as sync_mentor_aura_from_reviews()).
-- Also reset `edu_verified` to false whenever a non-admin modifies `edu_email`.

create or replace function public.prevent_role_status_escalation()
returns trigger as $$
declare
  jwt_role text := coalesce(auth.role(), '');
begin
  -- Allow trusted server, admin, and nested internal trigger callers:
  -- 1. Nested internal triggers (e.g. sync_mentor_aura_from_reviews): pg_trigger_depth() > 1
  -- 2. Direct SQL/migrations (auth.role() is null) or Edge Functions (auth.role() = 'service_role')
  -- 3. Authenticated admins (public.is_admin())
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role')
     or public.is_admin() then
    return new;
  end if;

  if new.status is distinct from old.status then
    raise exception 'Only admins can change status';
  end if;
  if new.edu_verified is distinct from old.edu_verified then
    raise exception 'Only admins can verify academic status';
  end if;
  if new.aura is distinct from old.aura then
    raise exception 'Only admins or system can modify aura';
  end if;
  if new.edu_email is distinct from old.edu_email then
    new.edu_verified := false;
  end if;
  if new.role is distinct from old.role then
    if old.status = 'rejected' then
      raise exception 'Rejected accounts cannot change role';
    end if;
    if new.role not in ('student', 'mentor') then
      raise exception 'Only admins can assign admin role';
    end if;
    if new.role = 'mentor' then
      new.status := 'pending';
    end if;
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

-- Ensure the escalation guard trigger is attached and enabled.
drop trigger if exists trg_prevent_role_status_escalation on public.profiles;
create trigger trg_prevent_role_status_escalation
  before update on public.profiles
  for each row execute function public.prevent_role_status_escalation();
