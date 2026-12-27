-- Migration 041: Automated 30-Day Mentor Student ID Retention Purge (Gate #3 / F-23)
-- Supports the scheduled `purge-mentor-ids` Edge Function backed by `public.mentor_id_retention_due` (Migration 038):
--   1. Adds server-managed `public.profiles.student_id_purged_at` (excluded from authenticated
--      column-level SELECT/UPDATE grants from Migration 018; locked against direct user/admin
--      writes in `enforce_profile_insert_integrity` and `prevent_role_status_escalation`).
--   2. Relaxes `profiles_id_verified_requires_student_id_chk` so already-verified mentors remain
--      valid when `student_id_url` is cleared after >30-day retention purge (`student_id_purged_at`
--      IS NOT NULL), while still requiring `student_id_verified_version` and still requiring a live
--      `student_id_url` + live Storage object version whenever `id_verified_by_admin` is newly granted.
--   3. Clears `student_id_purged_at` automatically inside `prevent_role_status_escalation()` if an
--      unverified user uploads a fresh Student ID via `submit_student_id()`.
--   4. Adds `service_role`-only `public.mentor_id_purge_log` (RLS enabled, zero anon/authenticated
--      grants) and `service_role`-only RPC `public.finalize_mentor_id_retention_purge(...)` which
--      acquires a per-object advisory lock, verifies the object is absent from `storage.objects`,
--      clears matching `profiles.student_id_url` while stamping `student_id_purged_at = now()`,
--      and writes an audit log entry.

-- =====================================================================
-- 1. Add server-managed retention purge timestamp column on profiles
-- =====================================================================
alter table public.profiles
  add column if not exists student_id_purged_at timestamptz;

alter table public.profiles
  drop constraint if exists profiles_id_verified_requires_student_id_chk;

alter table public.profiles
  add constraint profiles_id_verified_requires_student_id_chk
  check (
    not id_verified_by_admin
    or (
      student_id_verified_version is not null
      and char_length(trim(student_id_verified_version)) > 0
      and (
        (student_id_url is not null and char_length(trim(student_id_url)) > 0)
        or student_id_purged_at is not null
      )
    )
  ) not valid;

-- =====================================================================
-- 2. Protect student_id_purged_at in profile INSERT / UPDATE triggers
-- =====================================================================
create or replace function public.enforce_profile_insert_integrity()
returns trigger as $$
declare
  jwt_role       text := coalesce(auth.role(), '');
  v_live_version text;
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role') then
    return new;
  end if;

  if new.reviewed_by is not null
     or new.reviewed_at is not null
     or new.student_id_purged_at is not null then
    raise exception 'reviewed_by, reviewed_at, and student_id_purged_at are server-managed' using errcode = '42501';
  end if;

  if public.is_admin() then
    if new.edu_verified = true and coalesce(new.id_verified_by_admin, false) is not true then
      raise exception 'Admin edu_verified requires explicit id_verified_by_admin = true' using errcode = '42501';
    end if;

    if new.id_verified_by_admin = true then
      if new.student_id_url is null or char_length(trim(new.student_id_url)) = 0 then
        raise exception 'Cannot set id_verified_by_admin without an uploaded student_id_url' using errcode = '42501';
      end if;
      v_live_version := public.lock_and_get_mentor_id_version(new.id);
      if v_live_version is null
         or new.student_id_verified_version is null
         or new.student_id_verified_version <> v_live_version then
        raise exception 'Student ID object version mismatch or missing; reload ID card and re-verify' using errcode = '42501';
      end if;
    elsif new.student_id_verified_version is not null then
      raise exception 'student_id_verified_version requires id_verified_by_admin = true' using errcode = '42501';
    end if;

    if new.status <> 'pending'
       or new.role <> 'student'
       or new.edu_verified = true
       or new.id_verified_by_admin = true then
      new.reviewed_by := (select auth.uid());
      new.reviewed_at := now();
    end if;

    return new;
  end if;

  if new.id_verified_by_admin = true
     or new.edu_verified = true
     or new.student_id_verified_version is not null
     or new.role <> 'student'
     or new.status <> 'approved' then
    raise exception 'Unauthorized profile insert fields' using errcode = '42501';
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.enforce_profile_insert_integrity() from public, anon, authenticated;

create or replace function public.prevent_role_status_escalation()
returns trigger as $$
declare
  jwt_role       text := coalesce(auth.role(), '');
  rpc_ctx        text := coalesce(current_setting('btdt.rpc_context', true), '');
  v_live_version text;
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

  if new.reviewed_by is distinct from old.reviewed_by
     or new.reviewed_at is distinct from old.reviewed_at
     or new.student_id_purged_at is distinct from old.student_id_purged_at then
    raise exception 'reviewed_by, reviewed_at, and student_id_purged_at are server-managed' using errcode = '42501';
  end if;

  if new.student_id_url is distinct from old.student_id_url then
    if rpc_ctx <> 'submit_student_id' then
      raise exception 'student_id_url can only be updated via submit_student_id()' using errcode = '42501';
    end if;
    if old.id_verified_by_admin = true then
      raise exception 'Cannot modify student_id_url after admin visual verification' using errcode = '42501';
    end if;
    new.student_id_purged_at := null;
  end if;

  if new.avatar_url is distinct from old.avatar_url then
    if rpc_ctx <> 'set_my_avatar_url' then
      raise exception 'avatar_url can only be updated via set_my_avatar_url()' using errcode = '42501';
    end if;
  end if;

  if public.is_admin() then
    if new.edu_verified = false and old.edu_verified = true then
      new.id_verified_by_admin := false;
      new.student_id_verified_version := null;
    end if;

    if new.id_verified_by_admin = false and old.id_verified_by_admin = true then
      new.student_id_verified_version := null;
    end if;

    if coalesce(new.id_verified_by_admin, false) is not true
       and new.student_id_verified_version is not null
       and new.student_id_verified_version is distinct from old.student_id_verified_version then
      raise exception 'student_id_verified_version requires id_verified_by_admin = true' using errcode = '42501';
    end if;

    if new.edu_verified = true and old.edu_verified = false then
      if coalesce(new.id_verified_by_admin, false) is not true then
        raise exception 'Admin edu_verified requires explicit id_verified_by_admin = true' using errcode = '42501';
      end if;
    end if;

    if new.id_verified_by_admin = true
       and (
         old.id_verified_by_admin is not true
         or (new.edu_verified = true and old.edu_verified = false)
         or new.student_id_verified_version is distinct from old.student_id_verified_version
       ) then
      if new.student_id_url is null or char_length(trim(new.student_id_url)) = 0 then
        raise exception 'Cannot set id_verified_by_admin without an uploaded student_id_url' using errcode = '42501';
      end if;
      v_live_version := public.lock_and_get_mentor_id_version(new.id);
      if v_live_version is null
         or new.student_id_verified_version is null
         or new.student_id_verified_version <> v_live_version then
        raise exception 'Student ID object version mismatch or missing; reload ID card and re-verify' using errcode = '42501';
      end if;
    end if;

    if new.status is distinct from old.status
       or new.role is distinct from old.role
       or new.edu_verified is distinct from old.edu_verified
       or new.id_verified_by_admin is distinct from old.id_verified_by_admin then
      new.reviewed_by := (select auth.uid());
      new.reviewed_at := now();
    end if;

    return new;
  end if;

  if new.status is distinct from old.status then
    raise exception 'Only admins can change status' using errcode = '42501';
  end if;
  if new.edu_verified is distinct from old.edu_verified then
    raise exception 'Only admins can verify academic status' using errcode = '42501';
  end if;
  if new.id_verified_by_admin is distinct from old.id_verified_by_admin then
    raise exception 'Only admins can verify Student ID' using errcode = '42501';
  end if;
  if new.student_id_verified_version is distinct from old.student_id_verified_version then
    raise exception 'Only admins can set student_id_verified_version' using errcode = '42501';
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
      if old.id_verified_by_admin = true then
        new.id_verified_by_admin := false;
        new.student_id_verified_version := null;
        if char_length(trim(coalesce(old.edu_email, ''))) = 0 then
          new.edu_verified := false;
        end if;
      end if;
    end if;
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;

-- =====================================================================
-- 3. Service-role-only retention purge audit log & finalizer RPC
-- =====================================================================
create table if not exists public.mentor_id_purge_log (
  id uuid primary key default gen_random_uuid(),
  object_name text not null,
  user_id uuid references public.profiles(id) on delete set null,
  profile_status text not null,
  decision_at timestamptz not null,
  profile_cleared boolean not null default false,
  purged_at timestamptz not null default now()
);

create index if not exists idx_mentor_id_purge_log_purged_at
  on public.mentor_id_purge_log (purged_at desc);

create index if not exists idx_mentor_id_purge_log_user_id
  on public.mentor_id_purge_log (user_id)
  where user_id is not null;

alter table public.mentor_id_purge_log enable row level security;

revoke all on public.mentor_id_purge_log from public, anon, authenticated;
grant select, insert on public.mentor_id_purge_log to service_role;

create or replace function public.finalize_mentor_id_retention_purge(
  p_object_name text,
  p_user_id uuid default null,
  p_profile_status text default 'orphaned',
  p_decision_at timestamptz default now()
)
returns jsonb
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_object_exists   boolean;
  v_profile_cleared boolean := false;
  v_effective_uid   uuid := p_user_id;
  v_profile_exists  boolean := false;
  v_lower_name      text;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    raise exception 'finalize_mentor_id_retention_purge requires service_role' using errcode = '42501';
  end if;

  if p_object_name is null
     or char_length(btrim(p_object_name)) = 0
     or p_object_name <> btrim(p_object_name)
     or position('..' in p_object_name) > 0 then
    raise exception 'Invalid object_name' using errcode = '22023';
  end if;

  v_lower_name := lower(p_object_name);

  perform pg_advisory_xact_lock(hashtext('btdt_mentor_id_purge:' || v_lower_name));

  -- Never clear profile URL or log purge if the object still exists (e.g., concurrent re-upload).
  select exists(
    select 1
      from storage.objects o
     where o.bucket_id = 'mentor-ids'
       and o.name = p_object_name
  ) into v_object_exists;

  if v_object_exists then
    return jsonb_build_object(
      'object_name', p_object_name,
      'status', 'skipped_object_still_present',
      'profile_cleared', false
    );
  end if;

  if v_effective_uid is null
     and p_object_name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$' then
    v_effective_uid := lower(left(p_object_name, 36))::uuid;
  end if;

  if v_effective_uid is not null then
    select exists(select 1 from public.profiles where id = v_effective_uid)
      into v_profile_exists;

    if v_profile_exists then
      -- Clear student_id_url only when it references this exact purged object (no LIKE wildcard traps)
      -- or stamp student_id_purged_at when the canonical <uid>.jpg object is removed.
      -- Preserves id_verified_by_admin, edu_verified, student_id_verified_version, reviewed_by, reviewed_at.
      update public.profiles
         set student_id_url = case
               when student_id_url is not null
                    and split_part(lower(student_id_url), '/storage/v1/object/authenticated/mentor-ids/', 2) = v_lower_name
                 then null
               else student_id_url
             end,
             student_id_purged_at = now()
       where id = v_effective_uid
         and (
           (
             student_id_url is not null
             and split_part(lower(student_id_url), '/storage/v1/object/authenticated/mentor-ids/', 2) = v_lower_name
           )
           or (
             student_id_url is null
             and v_lower_name = lower(v_effective_uid::text) || '.jpg'
           )
         );
      v_profile_cleared := found;
    end if;
  end if;

  insert into public.mentor_id_purge_log (
    object_name,
    user_id,
    profile_status,
    decision_at,
    profile_cleared,
    purged_at
  ) values (
    p_object_name,
    case when v_profile_exists then v_effective_uid else null end,
    coalesce(nullif(btrim(p_profile_status), ''), 'orphaned'),
    coalesce(p_decision_at, now()),
    v_profile_cleared,
    now()
  );

  return jsonb_build_object(
    'object_name', p_object_name,
    'status', 'purged',
    'profile_cleared', v_profile_cleared
  );
end;
$$;

revoke all on function public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz) to service_role;

-- Break-glass rollback notes (DO NOT run automatically; unschedule pg_cron job and undeploy
-- purge-mentor-ids before rolling back):
--   drop function if exists public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz);
--   drop table if exists public.mentor_id_purge_log;
--   -- Only drop student_id_purged_at after ensuring no id_verified_by_admin rows have NULL student_id_url.
