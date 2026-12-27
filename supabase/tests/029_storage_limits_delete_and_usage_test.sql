-- Migration 029: Storage bucket limits, UPDATE WITH CHECKs, owner/admin DELETE policies,
-- and service-role-only per-user storage usage view (F-15 / B-08).
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
-- Update pfyswwiwbzbzkiuignxw.supabase.co below if testing against a different Supabase project host.
--
-- FAIL -> PASS workflow on staging:
--   1. BEFORE applying Migration 029: run Section 1 -> expects FAIL on policy allowlist /
--      owner DELETE / missing view public.storage_usage_by_user.
--   2. Apply docs/migrations/029_storage_limits_delete_and_usage.sql on staging.
--   3. AFTER applying Migration 029: run Section 0 (catalog inspection) and Section 1 ->
--      expects "029 PASS (all writes rolled back) | ...".
--   4. Optional HTTP smoke test (Section 2): verify Storage API rejects wrong MIME / oversize
--      and returns 400/403/404 for anon GET against mentor-ids.

-- =====================================================================
-- 0. Read-only: inspect bucket limits/MIME lists, storage.objects policies,
--    and public.storage_usage_by_user security_invoker + privileges
-- =====================================================================
select
  id,
  public,
  file_size_limit,
  allowed_mime_types
from storage.buckets
where id in ('mentor-ids', 'chat-attachments', 'avatars')
order by id;
-- Expected:
--   avatars          | true  | 5242880  | {image/jpeg,image/png,image/webp}
--   chat-attachments | false | 15728640 | {image/jpeg,image/png,image/webp,image/heic,application/pdf}
--   mentor-ids       | false | 10485760 | {image/jpeg,image/png,image/webp,image/heic}

-- Inspect all storage.objects policies across all commands (Section 1 asserts exact UPDATE/DELETE/ALL allowlist)
select
  policyname,
  cmd,
  roles,
  (qual is not null) as has_using,
  (with_check is not null) as has_with_check
from pg_policies
where schemaname = 'storage'
  and tablename = 'objects'
order by cmd, policyname;

-- Confirm public.storage_usage_by_user uses security_invoker = true and is service_role-only
select
  c.relname as view_name,
  c.reloptions,
  has_table_privilege('public', 'public.storage_usage_by_user', 'SELECT') as public_select,
  has_table_privilege('anon', 'public.storage_usage_by_user', 'SELECT') as anon_select,
  has_table_privilege('authenticated', 'public.storage_usage_by_user', 'SELECT') as authenticated_select,
  has_table_privilege('service_role', 'public.storage_usage_by_user', 'SELECT') as service_role_select
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname = 'storage_usage_by_user';
-- Expected:
--   reloptions = {security_invoker=true}
--   public_select=false, anon_select=false, authenticated_select=false, service_role_select=true


-- =====================================================================
-- 1. End-to-End B-08 + Allowlist + Storage DELETE / UPDATE / Usage View Suite (rolled back)
-- =====================================================================
do $test$
declare
  v_chat_url_prefix constant text := 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/';
  v_owner_approved  uuid := '11111111-1111-4111-8111-111111111101';
  v_other_approved  uuid := '11111111-1111-4111-8111-111111111102';
  v_owner_pending   uuid := '11111111-1111-4111-8111-111111111103';
  v_owner_rejected  uuid := '11111111-1111-4111-8111-111111111104';
  v_admin_approved  uuid := '11111111-1111-4111-8111-111111111105';
  v_admin_pending   uuid := '11111111-1111-4111-8111-111111111106';
  v_admin_rejected  uuid := '11111111-1111-4111-8111-111111111107';
  v_thread_id       uuid := '22222222-2222-4222-8222-222222222201';
  v_actual_policies text[];
  v_bad_update      int;
  v_deleted         int;
  v_updated         int;
  v_count           bigint;
  v_bytes           bigint;
  v_denied          boolean;
  v_log             text := '';
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('storage.allow_delete_query', 'true', true);

  -- 1.0 Hard policy allowlist assertions on storage.objects (catches permissive-OR drift before prod)
  select coalesce(array_agg(policyname order by policyname), array[]::text[])
    into v_actual_policies
  from pg_policies
  where schemaname = 'storage' and tablename = 'objects' and cmd = 'ALL';
  if array_length(v_actual_policies, 1) is not null then
    raise exception 'FAIL: unexpected FOR ALL policies on storage.objects: %', v_actual_policies;
  end if;

  select coalesce(array_agg(policyname order by policyname), array[]::text[])
    into v_actual_policies
  from pg_policies
  where schemaname = 'storage' and tablename = 'objects' and cmd = 'SELECT';
  if v_actual_policies <> array[
    'Authenticated users read chat attachments',
    'Users read own avatar, admins read all',
    'Users upload own mentor ID, admins read all'
  ] then
    raise exception 'FAIL: storage.objects SELECT policy drift (got: %)', v_actual_policies;
  end if;

  select coalesce(array_agg(policyname order by policyname), array[]::text[])
    into v_actual_policies
  from pg_policies
  where schemaname = 'storage' and tablename = 'objects' and cmd = 'UPDATE';
  if v_actual_policies <> array['Users update own avatar', 'Users update own mentor ID'] then
    raise exception 'FAIL: storage.objects UPDATE policy drift (got: %)', v_actual_policies;
  end if;

  select count(*) into v_bad_update
  from pg_policies
  where schemaname = 'storage' and tablename = 'objects' and cmd = 'UPDATE'
    and (qual is null or with_check is null);
  if v_bad_update <> 0 then
    raise exception 'FAIL: % storage.objects UPDATE policy missing USING or WITH CHECK', v_bad_update;
  end if;

  select coalesce(array_agg(policyname order by policyname), array[]::text[])
    into v_actual_policies
  from pg_policies
  where schemaname = 'storage' and tablename = 'objects' and cmd = 'DELETE';
  if v_actual_policies <> array[
    'Approved owners delete own chat attachments, admins delete any',
    'Users delete own avatar, admins delete any',
    'Users delete own mentor ID, admins delete any'
  ] then
    raise exception 'FAIL: storage.objects DELETE policy drift (got: %)', v_actual_policies;
  end if;
  v_log := v_log || ' | policy-allowlist PASS';

  -- Assert bucket limits & MIME lists are codified
  if not exists (
    select 1 from storage.buckets
    where id = 'mentor-ids' and public = false and file_size_limit = 10485760
      and allowed_mime_types @> array['image/jpeg', 'image/png', 'image/webp', 'image/heic']
      and not (allowed_mime_types && array['text/html', 'image/svg+xml', 'application/pdf'])
  ) then
    raise exception 'FAIL: B-08 mentor-ids bucket configuration mismatch';
  end if;

  if not exists (
    select 1 from storage.buckets
    where id = 'chat-attachments' and public = false and file_size_limit = 15728640
      and allowed_mime_types @> array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf']
      and not (allowed_mime_types && array['text/html', 'image/svg+xml'])
  ) then
    raise exception 'FAIL: B-08 chat-attachments bucket configuration mismatch';
  end if;

  if not exists (
    select 1 from storage.buckets
    where id = 'avatars' and public = true and file_size_limit = 5242880
      and allowed_mime_types @> array['image/jpeg', 'image/png', 'image/webp']
      and not (allowed_mime_types && array['text/html', 'image/svg+xml', 'application/pdf'])
  ) then
    raise exception 'FAIL: B-08 avatars bucket configuration mismatch';
  end if;
  v_log := v_log || ' | buckets PASS';

  -- Seed ephemeral auth.users + public.profiles (rolled back by final RAISE EXCEPTION)
  insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values
    (v_owner_approved, 'authenticated', 'authenticated', 'f15-owner@test.local',     '{}', '{}', now(), now()),
    (v_other_approved, 'authenticated', 'authenticated', 'f15-other@test.local',     '{}', '{}', now(), now()),
    (v_owner_pending,  'authenticated', 'authenticated', 'f15-pend@test.local',      '{}', '{}', now(), now()),
    (v_owner_rejected, 'authenticated', 'authenticated', 'f15-rej@test.local',       '{}', '{}', now(), now()),
    (v_admin_approved, 'authenticated', 'authenticated', 'f15-admin@test.local',     '{}', '{}', now(), now()),
    (v_admin_pending,  'authenticated', 'authenticated', 'f15-admin-p@test.local',   '{}', '{}', now(), now()),
    (v_admin_rejected, 'authenticated', 'authenticated', 'f15-admin-r@test.local',   '{}', '{}', now(), now())
  on conflict (id) do nothing;

  insert into public.profiles (id, email, full_name, role, status)
  values
    (v_owner_approved, 'f15-owner@test.local',   'Owner Approved', 'student', 'approved'),
    (v_other_approved, 'f15-other@test.local',   'Other Approved', 'mentor',  'approved'),
    (v_owner_pending,  'f15-pend@test.local',    'Owner Pending',  'mentor',  'pending'),
    (v_owner_rejected, 'f15-rej@test.local',     'Owner Rejected', 'mentor',  'rejected'),
    (v_admin_approved, 'f15-admin@test.local',   'Admin Approved', 'admin',   'approved'),
    (v_admin_pending,  'f15-admin-p@test.local', 'Admin Pending',  'admin',   'pending'),
    (v_admin_rejected, 'f15-admin-r@test.local', 'Admin Rejected', 'admin',   'rejected')
  on conflict (id) do update set
    role = excluded.role,
    status = excluded.status;

  -- Seed ephemeral storage.objects across all 3 buckets (including a referenced chat image and a >19-digit size edge case)
  insert into storage.objects (bucket_id, name, owner, metadata)
  values
    ('avatars',          v_owner_approved::text || '.jpg',             v_owner_approved, '{"size": 12000, "mimetype": "image/jpeg"}'::jsonb),
    ('mentor-ids',       v_owner_approved::text || '.jpg',             v_owner_approved, '{"size": 45000, "mimetype": "image/jpeg"}'::jsonb),
    ('chat-attachments', v_owner_approved::text || '/orphan_1.jpg',    v_owner_approved, '{"size": 80000, "mimetype": "image/jpeg"}'::jsonb),
    ('chat-attachments', v_owner_approved::text || '/referenced_1.jpg',v_owner_approved, '{"size": 50000, "mimetype": "image/jpeg"}'::jsonb),
    ('chat-attachments', v_owner_approved::text || '/overflow_sz.jpg', v_owner_approved, '{"size": "99999999999999999999999", "mimetype": "image/jpeg"}'::jsonb),
    ('avatars',          v_owner_pending::text  || '.jpg',             v_owner_pending,  '{"size": 10000, "mimetype": "image/jpeg"}'::jsonb),
    ('mentor-ids',       v_owner_pending::text  || '.jpg',             v_owner_pending,  '{"size": 30000, "mimetype": "image/jpeg"}'::jsonb),
    ('chat-attachments', v_owner_pending::text  || '/photo_2.jpg',     v_owner_pending,  '{"size": 20000, "mimetype": "image/jpeg"}'::jsonb),
    ('avatars',          v_owner_rejected::text || '.jpg',             v_owner_rejected, '{"size": 11000, "mimetype": "image/jpeg"}'::jsonb),
    ('mentor-ids',       v_owner_rejected::text || '.jpg',             v_owner_rejected, '{"size": 25000, "mimetype": "image/jpeg"}'::jsonb),
    ('chat-attachments', v_owner_rejected::text || '/photo_3.jpg',     v_owner_rejected, '{"size": 15000, "mimetype": "image/jpeg"}'::jsonb),
    ('avatars',          v_other_approved::text || '.jpg',             v_other_approved, '{"size": 9000,  "mimetype": "image/jpeg"}'::jsonb),
    ('mentor-ids',       v_other_approved::text || '.jpg',             v_other_approved, '{"size": 22000, "mimetype": "image/jpeg"}'::jsonb),
    ('chat-attachments', v_other_approved::text || '/photo_4.jpg',     v_other_approved, '{"size": 33000, "mimetype": "image/jpeg"}'::jsonb);

  -- Reference `referenced_1.jpg` from an ephemeral chat_messages row to test evidence preservation (F2)
  insert into public.chat_threads (id, student_id, mentor_id)
  values (v_thread_id, v_owner_approved, v_other_approved)
  on conflict (id) do nothing;

  insert into public.chat_messages (thread_id, sender_id, text, image_url)
  values (v_thread_id, v_owner_approved, '', v_chat_url_prefix || v_owner_approved::text || '/referenced_1.jpg');

  -- 1a. service_role usage view totals BEFORE deletes (and >19-digit size does NOT overflow bigint)
  set local role service_role;
  select object_count, total_bytes into v_count, v_bytes
  from public.storage_usage_by_user
  where user_id = v_owner_approved and bucket_id = 'chat-attachments';
  if coalesce(v_count, 0) <> 3 or coalesce(v_bytes, 0) <> 130000 then
    raise exception 'FAIL: storage_usage_by_user mismatch for owner chat-attachments (got count=%, bytes=%)', v_count, v_bytes;
  end if;
  v_log := v_log || ' | usage-view-service-role PASS';

  -- 1b. ANON cannot read mentor-ids / chat-attachments, cannot delete any bucket, cannot query usage view
  reset role;
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  set local role anon;

  select count(*) into v_count from storage.objects where bucket_id in ('mentor-ids', 'chat-attachments');
  if v_count <> 0 then
    raise exception 'FAIL: B-08 anon can SELECT % private storage objects', v_count;
  end if;

  delete from storage.objects where bucket_id in ('avatars', 'mentor-ids', 'chat-attachments');
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: B-08 anon deleted % storage objects', v_deleted;
  end if;

  v_denied := false;
  begin
    perform * from public.storage_usage_by_user limit 1;
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'FAIL: anon could SELECT public.storage_usage_by_user';
  end if;
  v_log := v_log || ' | anon-blocked PASS';

  -- 1c. APPROVED NON-OWNER cannot delete owner's objects, cannot rename own mentor-id to another key, nor query usage view
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_other_approved::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
  where (bucket_id = 'avatars' and name = v_owner_approved::text || '.jpg')
     or (bucket_id = 'mentor-ids' and name = v_owner_approved::text || '.jpg')
     or (bucket_id = 'chat-attachments' and name = v_owner_approved::text || '/orphan_1.jpg');
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: B-08 non-owner deleted % objects belonging to another user', v_deleted;
  end if;

  v_denied := false;
  begin
    update storage.objects
       set name = '33333333-3333-4333-8333-333333333333.jpg'
     where bucket_id = 'mentor-ids'
       and name = v_other_approved::text || '.jpg';
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'FAIL: B-08 UPDATE WITH CHECK did not block cross-user rename in mentor-ids';
  end if;

  v_denied := false;
  begin
    perform * from public.storage_usage_by_user limit 1;
  exception when insufficient_privilege then
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'FAIL: authenticated user could SELECT public.storage_usage_by_user';
  end if;
  v_log := v_log || ' | non-owner-blocked PASS';

  -- 1d. REJECTED OWNER cannot delete even their own objects in any bucket
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_rejected::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
  where (bucket_id = 'avatars' and name = v_owner_rejected::text || '.jpg')
     or (bucket_id = 'mentor-ids' and name = v_owner_rejected::text || '.jpg')
     or (bucket_id = 'chat-attachments' and name = v_owner_rejected::text || '/photo_3.jpg');
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: B-08 rejected user deleted % storage objects', v_deleted;
  end if;
  v_log := v_log || ' | rejected-blocked PASS';

  -- 1e. PENDING OWNER can delete own avatar & mentor-id, CANNOT delete chat-attachments
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_pending::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
  where bucket_id = 'chat-attachments' and name = v_owner_pending::text || '/photo_2.jpg';
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: pending user deleted chat-attachments object';
  end if;

  delete from storage.objects
  where bucket_id in ('avatars', 'mentor-ids') and name = v_owner_pending::text || '.jpg';
  get diagnostics v_deleted = row_count;
  if v_deleted <> 2 then
    raise exception 'FAIL: pending owner could not delete own avatar and mentor-id (deleted=%)', v_deleted;
  end if;
  v_log := v_log || ' | pending-scoped-delete PASS';

  -- 1f. APPROVED OWNER: cannot UPDATE chat-attachments (immutable), cannot DELETE referenced chat-attachment (evidence),
  --     CAN delete own avatar, mentor-id, and unreferenced chat-attachment
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_approved::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  update storage.objects
     set metadata = '{"size": 1, "mimetype": "image/jpeg"}'::jsonb
   where bucket_id = 'chat-attachments'
     and name = v_owner_approved::text || '/referenced_1.jpg';
  get diagnostics v_updated = row_count;
  if v_updated <> 0 then
    raise exception 'FAIL: B-08 approved owner UPDATEd chat-attachments object (immutability violated)';
  end if;

  delete from storage.objects
  where bucket_id = 'chat-attachments'
    and name = v_owner_approved::text || '/referenced_1.jpg';
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: B-08 approved owner deleted referenced chat-attachments evidence';
  end if;

  delete from storage.objects
  where (bucket_id in ('avatars', 'mentor-ids') and name = v_owner_approved::text || '.jpg')
     or (bucket_id = 'chat-attachments' and name = v_owner_approved::text || '/orphan_1.jpg');
  get diagnostics v_deleted = row_count;
  if v_deleted <> 3 then
    raise exception 'FAIL: approved owner could not delete own avatar, mentor-id, and orphan chat-attachment (deleted=%)', v_deleted;
  end if;
  v_log := v_log || ' | approved-owner-delete-and-immutability PASS';

  -- 1g. PENDING ADMIN and REJECTED ADMIN cannot delete another user's objects (is_admin() requires status='approved')
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin_pending::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
  where (bucket_id in ('avatars', 'mentor-ids') and name = v_other_approved::text || '.jpg')
     or (bucket_id = 'chat-attachments' and name = v_other_approved::text || '/photo_4.jpg');
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: pending admin deleted % objects belonging to another user', v_deleted;
  end if;

  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin_rejected::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
  where (bucket_id in ('avatars', 'mentor-ids') and name = v_other_approved::text || '.jpg')
     or (bucket_id = 'chat-attachments' and name = v_other_approved::text || '/photo_4.jpg');
  get diagnostics v_deleted = row_count;
  if v_deleted <> 0 then
    raise exception 'FAIL: rejected admin deleted % objects belonging to another user', v_deleted;
  end if;
  v_log := v_log || ' | unapproved-admin-blocked PASS';

  -- 1h. APPROVED ADMIN can delete another user's objects across all 3 buckets AND referenced chat-attachments
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin_approved::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
  where (bucket_id in ('avatars', 'mentor-ids') and name = v_other_approved::text || '.jpg')
     or (bucket_id = 'chat-attachments' and name in (
          v_other_approved::text || '/photo_4.jpg',
          v_owner_approved::text || '/referenced_1.jpg'
        ));
  get diagnostics v_deleted = row_count;
  if v_deleted <> 4 then
    raise exception 'FAIL: approved admin could not delete other user + referenced objects (deleted=%)', v_deleted;
  end if;
  v_log := v_log || ' | admin-delete PASS';

  reset role;
  raise exception '029 PASS (all writes rolled back)%', v_log;
end;
$test$;

-- =====================================================================
-- 2. Optional HTTP-layer Storage API smoke checks (run in shell, NEVER prod):
-- =====================================================================
-- # (a) Anon read of private mentor-ids object must return 400/403/404:
-- curl -i "https://<PROJECT_REF>.supabase.co/storage/v1/object/public/mentor-ids/<TEST_UID>.jpg"
--
-- # (b) Wrong MIME (text/plain) upload to avatars must be rejected (400/415):
-- curl -i -X POST "https://<PROJECT_REF>.supabase.co/storage/v1/object/avatars/<USER_UID>.jpg" \
--   -H "Authorization: Bearer <USER_JWT>" -H "apikey: <ANON_KEY>" \
--   -H "Content-Type: text/plain" --data-binary "not an image"
--
-- # (c) Oversized (>5 MB) upload to avatars must be rejected (413):
-- dd if=/dev/zero bs=1m count=6 | curl -i -X POST \
--   "https://<PROJECT_REF>.supabase.co/storage/v1/object/avatars/<USER_UID>.jpg" \
--   -H "Authorization: Bearer <USER_JWT>" -H "apikey: <ANON_KEY>" \
--   -H "Content-Type: image/jpeg" --data-binary @-
