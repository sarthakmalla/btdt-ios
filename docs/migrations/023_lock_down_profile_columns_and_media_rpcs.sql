-- Migration 023: Lock down owner-writable sensitive profile columns and add media RPCs (F-13)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
-- Update pfyswwiwbzbzkiuignxw.supabase.co below if deploying against a different Supabase project host.
--
-- IMPORTANT ROLLOUT NOTE:
-- Revoking authenticated UPDATE on student_id_url and avatar_url causes legacy iOS clients
-- that PATCH /rest/v1/profiles directly for avatar or student ID updates to receive 42501.
-- Deploy this migration together with Commit 2 (iOS RPC routing via submit_student_id / set_my_avatar_url).
--
-- ============================================================================
-- PRE-FLIGHT AUDIT (run manually BEFORE applying if external legacy URLs exist)
-- ============================================================================
-- Step 0A: Inspect any legacy rows that cannot be automatically normalized below
--          (e.g. external hosts or non-UUID filenames). Because Postgres evaluates
--          even NOT VALID CHECK constraints on subsequent UPDATEs to an existing row,
--          null or fix any non-Supabase legacy URLs first so unrelated profile updates
--          (such as is_online / last_online_at) do not fail:
-- select id, student_id_url, avatar_url
-- from public.profiles
-- where (
--   student_id_url is not null
--   and btrim(student_id_url) <> ''
--   and student_id_url !~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/(public|authenticated)/mentor-ids/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$'
-- ) or (
--   avatar_url is not null
--   and btrim(avatar_url) <> ''
--   and avatar_url !~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/avatars/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg(\?t=[0-9]+)?$'
-- );
--
-- Step 0B: Inspect any uppercase or non-canonical storage.objects keys in mentor-ids / avatars:
-- select bucket_id, name, metadata->>'mimetype' as mimetype
-- from storage.objects
-- where bucket_id in ('mentor-ids', 'avatars')
--   and name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$';
--
-- What this migration enforces:
--   1. Column-level UPDATE restriction on public.profiles for authenticated (excludes id, email,
--      edu_email, student_id_url, avatar_url, created_at); service_role retains full table UPDATE
--      so OTP verification Edge Functions can write edu_email + edu_verified.
--   2. Hardened "Users can insert own profile" WITH CHECK preventing insert-time spoofing of
--      edu_email, student_id_url, or avatar_url.
--   3. Legacy URL normalization ('' -> NULL, /public/mentor-ids/ -> /authenticated/mentor-ids/,
--      uppercase UUIDs -> lowercase) BEFORE adding lowercase-only NOT VALID CHECK constraints.
--   4. Extended public.prevent_role_status_escalation() trigger as defense in depth blocking
--      direct updates to id, created_at, email, edu_email, student_id_url, and avatar_url
--      outside service_role / nested triggers / the scoped media RPCs.
--   5. Helper public.is_not_rejected() and hardened storage.objects RLS for mentor-ids and avatars
--      enforcing exact lowercase `<uid>.jpg` object names and blocking rejected users.
--   6. SECURITY DEFINER RPCs public.submit_student_id(key text) and public.set_my_avatar_url()
--      with FOR UPDATE locking, exact lowercase key/object match, image/jpeg MIME check,
--      and `and status <> 'rejected'` guard on UPDATE.

-- 1. Restrict authenticated UPDATE on public.profiles to non-sensitive owner/admin-mutable columns.
--    Excludes: id, email, edu_email, student_id_url, avatar_url, created_at.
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

-- 2. Harden INSERT policy so non-admins cannot spoof edu_email, student_id_url, or avatar_url on insert.
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  to authenticated
  with check (
    (
      id = (select auth.uid())
      and role = 'student'
      and status = 'pending'
      and edu_verified = false
      and aura = 0
      and coalesce(edu_email, '') = ''
      and student_id_url is null
      and avatar_url is null
    )
    or public.is_admin()
  );

-- 3. Normalize legacy student_id_url and avatar_url rows BEFORE adding CHECK constraints
--    so existing rows with '', /public/mentor-ids/, or uppercase UUIDs do not break unrelated
--    profile UPDATEs (e.g. is_online, last_online_at) after migration apply.
update public.profiles
   set student_id_url = null
 where student_id_url is not null
   and btrim(student_id_url) = '';

update public.profiles
   set avatar_url = null
 where avatar_url is not null
   and btrim(avatar_url) = '';

update public.profiles
   set student_id_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/mentor-ids/'
                        || lower(substring(student_id_url from '/mentor-ids/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg)$'))
 where student_id_url is not null
   and student_id_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/(public|authenticated)/mentor-ids/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$'
   and student_id_url !~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/mentor-ids/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$';

update public.profiles
   set avatar_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/public/avatars/'
                    || lower(substring(avatar_url from '/avatars/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg)$'))
 where avatar_url is not null
   and avatar_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/avatars/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$'
   and avatar_url !~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$';

update public.profiles
   set avatar_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/public/avatars/'
                    || lower(substring(avatar_url from '/avatars/([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg)\?t=[0-9]+$'))
                    || substring(avatar_url from '(\?t=[0-9]+)$')
 where avatar_url is not null
   and avatar_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/avatars/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg\?t=[0-9]+$'
   and avatar_url !~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg\?t=[0-9]+$';

-- 4. Add lowercase-only NOT VALID Supabase Storage URL CHECK constraints on student_id_url and avatar_url.
alter table public.profiles
  drop constraint if exists profiles_student_id_url_supabase_https_chk;
alter table public.profiles
  add constraint profiles_student_id_url_supabase_https_chk
  check (
    student_id_url is null
    or (
      student_id_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/mentor-ids/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and position('..' in student_id_url) = 0
    )
  ) not valid;

alter table public.profiles
  drop constraint if exists profiles_avatar_url_supabase_https_chk;
alter table public.profiles
  add constraint profiles_avatar_url_supabase_https_chk
  check (
    avatar_url is null
    or (
      avatar_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg(\?t=[0-9]+)?$'
      and position('..' in avatar_url) = 0
    )
  ) not valid;

-- 5. Extend BEFORE UPDATE trigger as defense in depth against direct mutation of sensitive columns.
--    Note: Do NOT check `current_user` here — inside a SECURITY DEFINER function owned by
--    `postgres`, `current_user` always resolves to `'postgres'` regardless of the caller.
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

drop trigger if exists trg_prevent_role_status_escalation on public.profiles;
create trigger trg_prevent_role_status_escalation
  before update on public.profiles
  for each row execute function public.prevent_role_status_escalation();

revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;

-- 6. Helper: check whether the authenticated caller has a non-rejected profile (no params -> no cross-user oracle).
create or replace function public.is_not_rejected()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = (select auth.uid())
      and status <> 'rejected'
  );
$$;

revoke all on function public.is_not_rejected() from public, anon;
grant execute on function public.is_not_rejected() to authenticated, service_role;

-- 7. Tighten storage.objects RLS for mentor-ids and avatars:
--    Exact lowercase `<uid>.jpg` object names and non-rejected caller required on INSERT/UPDATE.
drop policy if exists "Users upload own mentor ID, admins read all" on storage.objects;
create policy "Users upload own mentor ID, admins read all"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      name = lower((select auth.uid())::text) || '.jpg'
      or public.is_admin()
    )
  );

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

drop policy if exists "Users upload own avatar" on storage.objects;
create policy "Users upload own avatar"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'avatars'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

drop policy if exists "Users update own avatar" on storage.objects;
create policy "Users update own avatar"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'avatars'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  )
  with check (
    bucket_id = 'avatars'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

-- 8. Self-service RPC: register caller's uploaded student ID object (<uid>.jpg) in mentor-ids.
create or replace function public.submit_student_id(key text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller       uuid := (select auth.uid());
  v_status       text;
  v_expected_key text;
  v_object_name  text;
  v_url          text;
begin
  if v_caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select p.status
    into v_status
    from public.profiles p
   where p.id = v_caller
     for update;

  if v_status is null then
    raise exception 'Profile not found' using errcode = 'P0002';
  end if;

  if v_status = 'rejected' then
    raise exception 'Rejected accounts cannot submit student ID' using errcode = '42501';
  end if;

  if key is null
     or key <> btrim(key)
     or position('/' in key) > 0
     or position('\' in key) > 0
     or position('..' in key) > 0
     or position('%' in key) > 0 then
    raise exception 'Invalid student ID object key format' using errcode = '22023';
  end if;

  v_expected_key := lower(v_caller::text) || '.jpg';
  if key <> v_expected_key then
    raise exception 'Student ID key must match caller lowercase UUID' using errcode = '42501';
  end if;

  select o.name
    into v_object_name
    from storage.objects o
   where o.bucket_id = 'mentor-ids'
     and o.name = v_expected_key
     and o.metadata->>'mimetype' = 'image/jpeg'
   order by o.updated_at desc nulls last, o.created_at desc nulls last
   limit 1;

  if v_object_name is null then
    raise exception 'Uploaded JPEG student ID object not found in mentor-ids bucket' using errcode = '23503';
  end if;

  v_url := 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/mentor-ids/' || v_object_name;

  perform set_config('btdt.rpc_context', 'submit_student_id', true);
  update public.profiles
     set student_id_url = v_url
   where id = v_caller
     and status <> 'rejected';
  if not found then
    perform set_config('btdt.rpc_context', '', true);
    raise exception 'Rejected accounts cannot submit student ID' using errcode = '42501';
  end if;
  perform set_config('btdt.rpc_context', '', true);

  return v_url;
end;
$$;

revoke all on function public.submit_student_id(text) from public, anon;
grant execute on function public.submit_student_id(text) to authenticated, service_role;

-- 9. Self-service RPC: register caller's uploaded avatar (<uid>.jpg) in avatars with cache-busting timestamp.
create or replace function public.set_my_avatar_url()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller       uuid := (select auth.uid());
  v_status       text;
  v_expected_key text;
  v_object_name  text;
  v_url          text;
begin
  if v_caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select p.status
    into v_status
    from public.profiles p
   where p.id = v_caller
     for update;

  if v_status is null then
    raise exception 'Profile not found' using errcode = 'P0002';
  end if;

  if v_status = 'rejected' then
    raise exception 'Rejected accounts cannot update avatar' using errcode = '42501';
  end if;

  v_expected_key := lower(v_caller::text) || '.jpg';

  select o.name
    into v_object_name
    from storage.objects o
   where o.bucket_id = 'avatars'
     and o.name = v_expected_key
     and o.metadata->>'mimetype' = 'image/jpeg'
   order by o.updated_at desc nulls last, o.created_at desc nulls last
   limit 1;

  if v_object_name is null then
    raise exception 'Uploaded JPEG avatar object not found in avatars bucket' using errcode = '23503';
  end if;

  v_url := 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/public/avatars/'
           || v_object_name
           || '?t=' || (extract(epoch from now())::bigint)::text;

  perform set_config('btdt.rpc_context', 'set_my_avatar_url', true);
  update public.profiles
     set avatar_url = v_url
   where id = v_caller
     and status <> 'rejected';
  if not found then
    perform set_config('btdt.rpc_context', '', true);
    raise exception 'Rejected accounts cannot update avatar' using errcode = '42501';
  end if;
  perform set_config('btdt.rpc_context', '', true);

  return v_url;
end;
$$;

revoke all on function public.set_my_avatar_url() from public, anon;
grant execute on function public.set_my_avatar_url() to authenticated, service_role;

-- ============================================================================
-- POST-APPLY CONSTRAINT VALIDATION (run manually after confirming Step 0A = 0 rows)
-- ============================================================================
-- alter table public.profiles validate constraint profiles_student_id_url_supabase_https_chk;
-- alter table public.profiles validate constraint profiles_avatar_url_supabase_https_chk;
