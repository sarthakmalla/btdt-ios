-- Rollback for Migration 034 (docs/migrations/034_profile_admin_verification_audit.sql)
-- Located under docs/migrations/rollbacks/ so alphabetical migration runners never execute it.
-- WARNING: Dropping id_verified_by_admin, student_id_verified_version, reviewed_by, and
-- reviewed_at permanently removes those audit values. Run ONLY if reverting Migration 034.
--
-- Safe ordering (prevents temporary privilege escalation and CHECK 23514 breakage):
--   1. Revoke authenticated UPDATE on id_verified_by_admin / student_id_verified_version FIRST
--      before restoring the pre-034 trigger so no client can self-write those columns.
--   2. Drop Migration 034 BEFORE INSERT trigger and restore Migration 030 BEFORE UPDATE trigger.
--   3. Restore Migration 023 / 029 mentor-ids storage.objects policies and drop 034 helpers.
--   4. Reset ID-only verified rows (edu_verified = true with empty edu_email) to
--      edu_verified = false BEFORE restoring Migration 021's email-required CHECK constraint,
--      preventing 23514 failures on subsequent profile updates (e.g. online heartbeat).
--   5. Restore Migration 030 INSERT policy and drop 034 constraints, index, and columns.

begin;

-- 1. Revoke 034 column UPDATE grants FIRST (restore exact Migration 023 grant list)
revoke update on public.profiles from public, anon, authenticated;
grant update (
  full_name,
  role,
  status,
  home_country,
  target_country,
  target_university,
  degree,
  year,
  bio,
  languages,
  aura,
  is_online,
  last_online_at,
  reply_minutes,
  edu_verified,
  student_stage,
  accept_async,
  accept_calls,
  accept_pickup,
  available_days,
  available_start,
  available_end,
  available_tz,
  calendar_connected
) on public.profiles to authenticated;

-- 2. Drop 034 INSERT trigger and restore Migration 030 prevent_role_status_escalation()
drop trigger if exists trg_enforce_profile_insert_integrity on public.profiles;
drop function if exists public.enforce_profile_insert_integrity();

create or replace function public.prevent_role_status_escalation()
returns trigger as $$
declare
  jwt_role text := coalesce(auth.role(), '');
  rpc_ctx  text := coalesce(current_setting('btdt.rpc_context', true), '');
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role') then
    return new;
  end if;

  if new.id is distinct from old.id
     or new.created_at is distinct from old.created_at then
    raise exception 'Immutable profile fields cannot be modified' using errcode = '42501';
  end if;

  if new.email is distinct from old.email then
    raise exception 'email cannot be modified directly' using errcode = '42501';
  end if;

  if new.edu_email is distinct from old.edu_email then
    raise exception 'edu_email can only be modified via verification service' using errcode = '42501';
  end if;

  if new.student_id_url is distinct from old.student_id_url then
    if rpc_ctx <> 'submit_student_id' then
      raise exception 'student_id_url can only be updated via submit_student_id()' using errcode = '42501';
    end if;
  end if;

  if new.avatar_url is distinct from old.avatar_url then
    if rpc_ctx <> 'set_my_avatar_url' then
      raise exception 'avatar_url can only be updated via set_my_avatar_url()' using errcode = '42501';
    end if;
  end if;

  if public.is_admin() then
    return new;
  end if;

  if new.status is distinct from old.status then
    raise exception 'Only admins can change status' using errcode = '42501';
  end if;
  if new.edu_verified is distinct from old.edu_verified then
    raise exception 'Only admins can verify academic status' using errcode = '42501';
  end if;
  if new.aura is distinct from old.aura then
    raise exception 'Only admins or system can modify aura' using errcode = '42501';
  end if;
  if new.role is distinct from old.role then
    if old.status = 'rejected' then
      raise exception 'Rejected accounts cannot change role' using errcode = '42501';
    end if;
    if new.role not in ('student', 'mentor') then
      raise exception 'Only admins can assign admin role' using errcode = '42501';
    end if;
    if new.role = 'mentor' then
      new.status := 'pending';
    end if;
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;

-- 3. Restore Migration 018 get_my_private_profile() and Migration 023 / 029 mentor-ids storage policies
drop trigger if exists trg_lock_verified_mentor_id_object on storage.objects;
drop function if exists public.lock_verified_mentor_id_object();

create or replace function public.get_my_private_profile()
returns setof public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := (select auth.uid());
begin
  if caller_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  return query
  select p.*
  from public.profiles p
  where p.id = caller_id;
end;
$$;

revoke execute on function public.get_my_private_profile() from public, anon;
grant execute on function public.get_my_private_profile() to authenticated, service_role;

drop policy if exists "Users insert own mentor ID" on storage.objects;
create policy "Users insert own mentor ID"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'mentor-ids'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

drop policy if exists "Users update own mentor ID" on storage.objects;
create policy "Users update own mentor ID"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  )
  with check (
    bucket_id = 'mentor-ids'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

drop policy if exists "Users delete own mentor ID, admins delete any" on storage.objects;
create policy "Users delete own mentor ID, admins delete any"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      public.is_admin()
      or (
        public.is_not_rejected()
        and name = lower((select auth.uid())::text) || '.jpg'
      )
    )
  );

drop function if exists public.admin_get_mentor_id_version(uuid);
drop function if exists public.lock_and_get_mentor_id_version(uuid);
drop function if exists public.current_mentor_id_version(uuid);
drop function if exists public.can_write_own_mentor_id();

-- 4. Clean ID-only verified rows BEFORE restoring Migration 021's email-only CHECK constraint
update public.profiles
   set edu_verified = false
 where edu_verified = true
   and char_length(trim(coalesce(edu_email, ''))) = 0;

alter table public.profiles
  drop constraint if exists profiles_id_verified_requires_student_id_chk;

alter table public.profiles
  drop constraint if exists profiles_edu_verified_requires_email_chk;
alter table public.profiles
  add constraint profiles_edu_verified_requires_email_chk
  check (not edu_verified or char_length(trim(coalesce(edu_email, ''))) > 0) not valid;

-- 5. Restore Migration 030 INSERT policy and drop 034 index/columns
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  to authenticated
  with check (
    (
      id = (select auth.uid())
      and role = 'student'
      and status = 'approved'
      and edu_verified = false
      and aura = 0
      and coalesce(edu_email, '') = ''
      and student_id_url is null
      and avatar_url is null
    )
    or public.is_admin()
  );

drop index if exists public.idx_profiles_reviewed_by;

alter table public.profiles drop column if exists student_id_verified_version;
alter table public.profiles drop column if exists id_verified_by_admin;
alter table public.profiles drop column if exists reviewed_by;
alter table public.profiles drop column if exists reviewed_at;

commit;
