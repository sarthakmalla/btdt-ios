-- Migration 034: Admin ID-verification audit columns, object-version binding & server-side verification gate (F-16 / B-16)
-- Run in Supabase Dashboard -> SQL Editor AFTER Migration 033.
-- Rollback script: docs/migrations/rollbacks/034_profile_admin_verification_audit_rollback.sql
--
-- What this migration enforces:
--   1. Adds id_verified_by_admin, student_id_verified_version, reviewed_by, and reviewed_at
--      columns to public.profiles (plus a partial index on reviewed_by for FK maintenance).
--   2. Adds SECURITY DEFINER helpers:
--        - public.can_write_own_mentor_id(): allows mentor-ids storage writes only when the
--          caller is not rejected AND id_verified_by_admin = false (prevents post-verification
--          photo swaps or deletions).
--        - public.current_mentor_id_version(uuid): internal helper reading the timezone-
--          independent eTag + epoch version token of mentor-ids/<uid>.jpg from storage.objects.
--        - public.lock_and_get_mentor_id_version(uuid): internal VOLATILE helper locking the
--          storage.objects row FOR SHARE inside verification triggers to prevent TOCTOU races.
--        - public.admin_get_mentor_id_version(uuid): approved-admin RPC returning the live
--          version token so AdminView binds visual review to the exact rendered object version.
--   3. Locks down mentor-ids storage.objects INSERT, UPDATE, and DELETE policies using
--      public.can_write_own_mentor_id() AND adds BEFORE INSERT OR UPDATE OR DELETE trigger
--      trg_lock_verified_mentor_id_object on storage.objects locking public.profiles FOR SHARE
--      so concurrent uploads or deletes cannot race with verification or orphan verified IDs.
--   4. Redacts reviewed_by from public.get_my_private_profile() for non-admins so reviewer
--      admin UUIDs are not exposed to reviewed users.
--   4. Updates profiles_edu_verified_requires_email_chk to allow ID-only verified mentors
--      (id_verified_by_admin = true without edu_email) and adds
--      profiles_id_verified_requires_student_id_chk requiring non-empty student_id_url and
--      student_id_verified_version whenever id_verified_by_admin = true.
--   5. Extends authenticated column-level UPDATE grant on public.profiles to include
--      id_verified_by_admin and student_id_verified_version ONLY (reviewed_by and
--      reviewed_at remain ungrantable to clients and are stamped strictly server-side).
--   6. Hardens "Users can insert own profile" INSERT RLS policy and adds BEFORE INSERT
--      trigger trg_enforce_profile_insert_integrity so neither non-admins nor admins can
--      forge reviewed_by/reviewed_at or bypass ID/version checks on INSERT.
--   7. Hardens public.prevent_role_status_escalation() (BEFORE UPDATE) so:
--        - Non-admins cannot modify id_verified_by_admin, student_id_verified_version,
--          reviewed_by, or reviewed_at; switching back to role = 'mentor' forces status =
--          'pending' and clears prior admin ID verification for re-review.
--        - submit_student_id() cannot overwrite student_id_url once id_verified_by_admin = true.
--        - No authenticated caller (including admins) can spoof reviewed_by / reviewed_at.
--        - Admins cannot flip edu_verified false -> true unless id_verified_by_admin = true,
--          student_id_url is non-empty, and student_id_verified_version matches the live
--          storage.objects version token.
--        - Clearing edu_verified or id_verified_by_admin clears student_id_verified_version.
--        - Admin changes to status, role, edu_verified, or id_verified_by_admin stamp
--          reviewed_by = (select auth.uid()) and reviewed_at = now() server-side.

begin;

-- 1. Audit & admin visual-ID verification columns on public.profiles
alter table public.profiles
  add column if not exists id_verified_by_admin boolean not null default false;
alter table public.profiles
  add column if not exists student_id_verified_version text;
alter table public.profiles
  add column if not exists reviewed_by uuid references public.profiles(id) on delete set null;
alter table public.profiles
  add column if not exists reviewed_at timestamptz;

create index if not exists idx_profiles_reviewed_by
  on public.profiles (reviewed_by)
  where reviewed_by is not null;

-- 2. Storage-lock & object-version helpers
create or replace function public.can_write_own_mentor_id()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.status <> 'rejected'
      and p.id_verified_by_admin = false
  );
$$;

revoke execute on function public.can_write_own_mentor_id() from public, anon;
grant execute on function public.can_write_own_mentor_id() to authenticated, service_role;

create or replace function public.current_mentor_id_version(p_profile_id uuid)
returns text
language sql
stable
security definer
set search_path = public, storage
as $$
  select
    coalesce(nullif(o.metadata->>'eTag', ''), '')
    || ':'
    || coalesce(extract(epoch from coalesce(o.updated_at, o.created_at))::text, '')
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
    and o.name = lower(p_profile_id::text) || '.jpg'
    and o.metadata->>'mimetype' = 'image/jpeg'
  order by o.updated_at desc nulls last, o.created_at desc nulls last
  limit 1;
$$;

revoke execute on function public.current_mentor_id_version(uuid) from public, anon, authenticated;
grant execute on function public.current_mentor_id_version(uuid) to service_role;

create or replace function public.lock_and_get_mentor_id_version(p_profile_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = public, storage
as $$
declare
  v_token text;
begin
  select
    coalesce(nullif(o.metadata->>'eTag', ''), '')
    || ':'
    || coalesce(extract(epoch from coalesce(o.updated_at, o.created_at))::text, '')
  into v_token
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
    and o.name = lower(p_profile_id::text) || '.jpg'
    and o.metadata->>'mimetype' = 'image/jpeg'
  order by o.updated_at desc nulls last, o.created_at desc nulls last
  limit 1
  for share;

  return v_token;
end;
$$;

revoke execute on function public.lock_and_get_mentor_id_version(uuid) from public, anon, authenticated;
grant execute on function public.lock_and_get_mentor_id_version(uuid) to service_role;

create or replace function public.admin_get_mentor_id_version(p_profile_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;
  return public.current_mentor_id_version(p_profile_id);
end;
$$;

revoke execute on function public.admin_get_mentor_id_version(uuid) from public, anon;
grant execute on function public.admin_get_mentor_id_version(uuid) to authenticated, service_role;

-- Serialize mentor-ids storage mutations against profile verification using FOR SHARE lock (N1/N5)
create or replace function public.lock_verified_mentor_id_object()
returns trigger as $$
declare
  jwt_role   text := coalesce(auth.role(), '');
  v_bucket   text := coalesce(case when tg_op = 'DELETE' then old.bucket_id else new.bucket_id end, '');
  v_name     text := coalesce(case when tg_op = 'DELETE' then old.name else new.name end, '');
  v_uid      uuid;
  v_verified boolean;
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role') then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if v_bucket <> 'mentor-ids' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if v_name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$' then
    v_uid := lower(left(v_name, 36))::uuid;
    select p.id_verified_by_admin
      into v_verified
      from public.profiles p
     where p.id = v_uid
       for share;

    if v_verified = true then
      raise exception 'Cannot modify or delete Student ID while id_verified_by_admin is true' using errcode = '42501';
    end if;
  end if;

  return case when tg_op = 'DELETE' then old else new end;
end;
$$ language plpgsql security definer set search_path = public, storage;

revoke execute on function public.lock_verified_mentor_id_object() from public, anon, authenticated;

drop trigger if exists trg_lock_verified_mentor_id_object on storage.objects;
create trigger trg_lock_verified_mentor_id_object
  before insert or update or delete on storage.objects
  for each row execute function public.lock_verified_mentor_id_object();

-- Redact internal admin reviewer UUID from non-admin self-profile reads (N3)
create or replace function public.get_my_private_profile()
returns setof public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := (select auth.uid());
  v_row     public.profiles;
begin
  if caller_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  for v_row in
    select p.*
    from public.profiles p
    where p.id = caller_id
  loop
    if not public.is_admin() then
      v_row.reviewed_by := null;
    end if;
    return next v_row;
  end loop;
end;
$$;

revoke execute on function public.get_my_private_profile() from public, anon;
grant execute on function public.get_my_private_profile() to authenticated, service_role;

-- 3. Lock mentor-ids storage writes (INSERT / UPDATE / DELETE) once id_verified_by_admin = true
drop policy if exists "Users insert own mentor ID" on storage.objects;
create policy "Users insert own mentor ID"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'mentor-ids'
    and public.can_write_own_mentor_id()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

drop policy if exists "Users update own mentor ID" on storage.objects;
create policy "Users update own mentor ID"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and public.can_write_own_mentor_id()
    and name = lower((select auth.uid())::text) || '.jpg'
  )
  with check (
    bucket_id = 'mentor-ids'
    and public.can_write_own_mentor_id()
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
        public.can_write_own_mentor_id()
        and name = lower((select auth.uid())::text) || '.jpg'
      )
    )
  );

-- 4. CHECK constraints (NOT VALID so legacy rows do not abort apply; enforced on all writes)
alter table public.profiles
  drop constraint if exists profiles_edu_verified_requires_email_chk;
alter table public.profiles
  add constraint profiles_edu_verified_requires_email_chk
  check (
    not edu_verified
    or char_length(trim(coalesce(edu_email, ''))) > 0
    or id_verified_by_admin = true
  ) not valid;

alter table public.profiles
  drop constraint if exists profiles_id_verified_requires_student_id_chk;
alter table public.profiles
  add constraint profiles_id_verified_requires_student_id_chk
  check (
    not id_verified_by_admin
    or (
      student_id_url is not null
      and char_length(trim(student_id_url)) > 0
      and student_id_verified_version is not null
      and char_length(trim(student_id_verified_version)) > 0
    )
  ) not valid;

-- 5. Column-level UPDATE grant: add id_verified_by_admin & student_id_verified_version only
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
  id_verified_by_admin,
  student_id_verified_version,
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

-- 6. Harden self-insert policy & add BEFORE INSERT trigger covering admins and non-admins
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
      and id_verified_by_admin = false
      and student_id_verified_version is null
      and reviewed_by is null
      and reviewed_at is null
      and aura = 0
      and coalesce(edu_email, '') = ''
      and student_id_url is null
      and avatar_url is null
    )
    or public.is_admin()
  );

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
     or new.reviewed_at is not null then
    raise exception 'reviewed_by and reviewed_at are server-managed' using errcode = '42501';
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

drop trigger if exists trg_enforce_profile_insert_integrity on public.profiles;
create trigger trg_enforce_profile_insert_integrity
  before insert on public.profiles
  for each row execute function public.enforce_profile_insert_integrity();

-- 7. Server-side enforcement in prevent_role_status_escalation() (BEFORE UPDATE)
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

  if new.student_id_url is distinct from old.student_id_url then
    if rpc_ctx <> 'submit_student_id' then
      raise exception 'student_id_url can only be updated via submit_student_id()' using errcode = '42501';
    end if;
    if old.id_verified_by_admin = true then
      raise exception 'Cannot modify student_id_url after admin visual verification' using errcode = '42501';
    end if;
  end if;

  if new.avatar_url is distinct from old.avatar_url then
    if rpc_ctx <> 'set_my_avatar_url' then
      raise exception 'avatar_url can only be updated via set_my_avatar_url()' using errcode = '42501';
    end if;
  end if;

  if new.reviewed_by is distinct from old.reviewed_by
     or new.reviewed_at is distinct from old.reviewed_at then
    raise exception 'reviewed_by and reviewed_at are server-managed' using errcode = '42501';
  end if;

  if public.is_admin() then
    -- Clearing edu_verified also clears id_verified_by_admin and version token
    if new.edu_verified = false and old.edu_verified = true then
      new.id_verified_by_admin := false;
      new.student_id_verified_version := null;
    end if;

    -- Clearing id_verified_by_admin clears version token
    if new.id_verified_by_admin = false and old.id_verified_by_admin = true then
      new.student_id_verified_version := null;
    end if;

    -- Reject stray version token when id_verified_by_admin is false
    if coalesce(new.id_verified_by_admin, false) is not true
       and new.student_id_verified_version is not null
       and new.student_id_verified_version is distinct from old.student_id_verified_version then
      raise exception 'student_id_verified_version requires id_verified_by_admin = true' using errcode = '42501';
    end if;

    -- Admins may only flip edu_verified false -> true via explicit visual ID verification
    -- (OTP verification runs under service_role via consume_otp_attempt)
    if new.edu_verified = true and old.edu_verified = false then
      if coalesce(new.id_verified_by_admin, false) is not true then
        raise exception 'Admin edu_verified requires explicit id_verified_by_admin = true' using errcode = '42501';
      end if;
    end if;

    -- Whenever newly verifying ID (or changing version token while verified), bind to live storage object version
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

    -- Stamp review audit fields server-side on any admin moderation/verification change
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
      -- Require fresh admin ID review when re-applying as mentor (preserves OTP-verified edu_email)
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

commit;
