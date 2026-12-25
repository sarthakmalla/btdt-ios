-- B-036 Test Suite: Migration 036 avatars storage.objects SELECT restriction (no UUID listing)
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
--
-- FAIL -> PASS workflow on staging (requires Migration 035 already applied):
--   1. BEFORE applying Migration 036: run Section 1 -> FAILS on policy allowlist and
--      anon / non-owner SELECT returning other users' avatar rows.
--   2. Apply docs/migrations/036_restrict_avatars_select_policy.sql on staging.
--   3. AFTER applying Migration 036: run Section 0 (catalog inspection) and Section 1 ->
--      raises "B-036 PASS (all writes rolled back) | ...".
--   4. Run Section 2 HTTP checks against staging to verify public /object/public/avatars/<uid>.jpg
--      delivery still returns 200 OK while POST /storage/v1/object/list/avatars returns 0 other-user rows.

-- =====================================================================
-- 0. Read-only: verify avatars bucket remains public & SELECT policy is scoped
-- =====================================================================
select
  id,
  public,
  file_size_limit,
  allowed_mime_types
from storage.buckets
where id = 'avatars';
-- Expected:
--   avatars | true | 5242880 | {image/jpeg,image/png,image/webp}

select
  policyname,
  cmd,
  roles,
  qual
from pg_policies
where schemaname = 'storage'
  and tablename = 'objects'
  and cmd in ('ALL', 'SELECT')
order by cmd, policyname;
-- Expected (3 SELECT policies, 0 ALL policies, NO "Anyone reads avatars"):
--   Authenticated users read chat attachments | SELECT | {authenticated} | ...
--   Users read own avatar, admins read all    | SELECT | {authenticated} | ...
--   Users upload own mentor ID, admins read all | SELECT | {authenticated} | ...


-- =====================================================================
-- 1. End-to-End B-036 Avatars SELECT / Listing Isolation Suite (rolled back)
-- =====================================================================
do $test$
declare
  v_owner_approved  uuid := '33333333-3333-4333-8333-333333333301';
  v_other_approved  uuid := '33333333-3333-4333-8333-333333333302';
  v_owner_pending   uuid := '33333333-3333-4333-8333-333333333303';
  v_owner_rejected  uuid := '33333333-3333-4333-8333-333333333304';
  v_admin_approved  uuid := '33333333-3333-4333-8333-333333333305';
  v_admin_pending   uuid := '33333333-3333-4333-8333-333333333306';
  v_admin_rejected  uuid := '33333333-3333-4333-8333-333333333307';
  v_seeded_names    text[];
  v_actual_policies text[];
  v_roles           name[];
  v_count           bigint;
  v_affected        int;
  v_log             text := '';
begin
  perform set_config('request.jwt.claims', '', true);
  perform set_config('storage.allow_delete_query', 'true', true);

  v_seeded_names := array[
    lower(v_owner_approved::text) || '.jpg',
    lower(v_other_approved::text) || '.jpg',
    lower(v_owner_pending::text)  || '.jpg',
    lower(v_owner_rejected::text) || '.jpg'
  ];

  -- 1.0 Hard policy allowlist on storage.objects (catches leftover "Anyone reads avatars" or permissive-OR drift)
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

  select roles into v_roles
  from pg_policies
  where schemaname = 'storage'
    and tablename = 'objects'
    and cmd = 'SELECT'
    and policyname = 'Users read own avatar, admins read all';
  if v_roles <> array['authenticated'::name] then
    raise exception 'FAIL: avatars SELECT policy must target TO authenticated only (got: %)', v_roles;
  end if;
  v_log := v_log || 'policy-allowlist PASS';

  -- 1.1 Happy-path invariant: avatars bucket remains public = true for direct /object/public/avatars/<uid>.jpg delivery
  if not exists (
    select 1
    from storage.buckets
    where id = 'avatars'
      and public = true
      and file_size_limit = 5242880
      and allowed_mime_types @> array['image/jpeg', 'image/png', 'image/webp']
  ) then
    raise exception 'FAIL: avatars bucket public flag or limits changed unexpectedly';
  end if;
  v_log := v_log || ' | public-bucket PASS';

  -- Seed ephemeral auth.users + public.profiles + storage.objects rows (rolled back at end)
  insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  values
    (v_owner_approved, 'authenticated', 'authenticated', 'b036-owner@test.local',   '{}', '{}', now(), now()),
    (v_other_approved, 'authenticated', 'authenticated', 'b036-other@test.local',   '{}', '{}', now(), now()),
    (v_owner_pending,  'authenticated', 'authenticated', 'b036-pend@test.local',    '{}', '{}', now(), now()),
    (v_owner_rejected, 'authenticated', 'authenticated', 'b036-rej@test.local',     '{}', '{}', now(), now()),
    (v_admin_approved, 'authenticated', 'authenticated', 'b036-admin@test.local',   '{}', '{}', now(), now()),
    (v_admin_pending,  'authenticated', 'authenticated', 'b036-admin-p@test.local', '{}', '{}', now(), now()),
    (v_admin_rejected, 'authenticated', 'authenticated', 'b036-admin-r@test.local', '{}', '{}', now(), now())
  on conflict (id) do nothing;

  insert into public.profiles (id, email, full_name, role, status)
  values
    (v_owner_approved, 'b036-owner@test.local',   'B036 Owner Approved', 'student', 'approved'),
    (v_other_approved, 'b036-other@test.local',   'B036 Other Approved', 'mentor',  'approved'),
    (v_owner_pending,  'b036-pend@test.local',    'B036 Owner Pending',  'mentor',  'pending'),
    (v_owner_rejected, 'b036-rej@test.local',     'B036 Owner Rejected', 'mentor',  'rejected'),
    (v_admin_approved, 'b036-admin@test.local',   'B036 Admin Approved', 'admin',   'approved'),
    (v_admin_pending,  'b036-admin-p@test.local', 'B036 Admin Pending',  'admin',   'pending'),
    (v_admin_rejected, 'b036-admin-r@test.local', 'B036 Admin Rejected', 'admin',   'rejected')
  on conflict (id) do update set
    role = excluded.role,
    status = excluded.status;

  insert into storage.objects (bucket_id, name, owner, metadata)
  values
    ('avatars', lower(v_owner_approved::text) || '.jpg', v_owner_approved, '{"size": 12000, "mimetype": "image/jpeg"}'::jsonb),
    ('avatars', lower(v_other_approved::text) || '.jpg', v_other_approved, '{"size": 11000, "mimetype": "image/jpeg"}'::jsonb),
    ('avatars', lower(v_owner_pending::text)  || '.jpg', v_owner_pending,  '{"size": 10000, "mimetype": "image/jpeg"}'::jsonb),
    ('avatars', lower(v_owner_rejected::text) || '.jpg', v_owner_rejected, '{"size":  9000, "mimetype": "image/jpeg"}'::jsonb);

  -- 1.2 ANON: SELECT on avatars returns 0 rows
  reset role;
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  set local role anon;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars';
  if v_count <> 0 then
    raise exception 'FAIL: anon SELECT on avatars returned % rows (expected 0)', v_count;
  end if;
  v_log := v_log || ' | anon-0-rows PASS';

  -- 1.3 APPROVED owner: sees own avatar (1), 0 other-user avatars; own UPDATE (upsert) works; other UPDATE affects 0
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_approved::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars'
    and name <> lower(v_owner_approved::text) || '.jpg';
  if v_count <> 0 then
    raise exception 'FAIL: approved user saw % other-user avatar rows (expected 0)', v_count;
  end if;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars'
    and name = lower(v_owner_approved::text) || '.jpg';
  if v_count <> 1 then
    raise exception 'FAIL: approved owner saw % own avatar rows (expected 1)', v_count;
  end if;

  update storage.objects
     set metadata = '{"size": 12345, "mimetype": "image/jpeg"}'::jsonb
   where bucket_id = 'avatars'
     and name = lower(v_owner_approved::text) || '.jpg';
  get diagnostics v_affected = row_count;
  if v_affected <> 1 then
    raise exception 'FAIL: approved owner UPDATE (upsert) on own avatar affected % rows (expected 1)', v_affected;
  end if;

  update storage.objects
     set metadata = '{"size": 99999, "mimetype": "image/jpeg"}'::jsonb
   where bucket_id = 'avatars'
     and name = lower(v_other_approved::text) || '.jpg';
  get diagnostics v_affected = row_count;
  if v_affected <> 0 then
    raise exception 'FAIL: non-owner UPDATE on other avatar affected % rows (expected 0)', v_affected;
  end if;
  v_log := v_log || ' | approved-owner-only PASS';

  -- 1.4 PENDING user: sees own avatar (1) for onboarding upsert, 0 other-user avatars
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_pending::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars'
    and name <> lower(v_owner_pending::text) || '.jpg';
  if v_count <> 0 then
    raise exception 'FAIL: pending user saw % other-user avatar rows (expected 0)', v_count;
  end if;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars'
    and name = lower(v_owner_pending::text) || '.jpg';
  if v_count <> 1 then
    raise exception 'FAIL: pending owner saw % own avatar rows (expected 1)', v_count;
  end if;

  update storage.objects
     set metadata = '{"size": 10200, "mimetype": "image/jpeg"}'::jsonb
   where bucket_id = 'avatars'
     and name = lower(v_owner_pending::text) || '.jpg';
  get diagnostics v_affected = row_count;
  if v_affected <> 1 then
    raise exception 'FAIL: pending owner UPDATE (upsert) on own avatar affected % rows (expected 1)', v_affected;
  end if;
  v_log := v_log || ' | pending-owner-only PASS';

  -- 1.5 REJECTED user: sees 0 rows (neither own nor other-user avatars)
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_rejected::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars';
  if v_count <> 0 then
    raise exception 'FAIL: rejected user saw % avatar rows (expected 0)', v_count;
  end if;
  v_log := v_log || ' | rejected-0-rows PASS';

  -- 1.6 PENDING / REJECTED admin: is_admin() is false -> sees 0 other-user rows
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin_pending::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars'
    and name = any(v_seeded_names);
  if v_count <> 0 then
    raise exception 'FAIL: pending admin saw % other-user avatar rows (expected 0)', v_count;
  end if;

  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin_rejected::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars';
  if v_count <> 0 then
    raise exception 'FAIL: rejected admin saw % avatar rows (expected 0)', v_count;
  end if;
  v_log := v_log || ' | unapproved-admin-0-rows PASS';

  -- 1.7 APPROVED admin: sees all seeded avatars (4) and can DELETE a user's avatar
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin_approved::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_count
  from storage.objects
  where bucket_id = 'avatars'
    and name = any(v_seeded_names);
  if v_count <> 4 then
    raise exception 'FAIL: approved admin saw % of 4 seeded avatar rows (expected 4)', v_count;
  end if;

  delete from storage.objects
   where bucket_id = 'avatars'
     and name = lower(v_owner_rejected::text) || '.jpg';
  get diagnostics v_affected = row_count;
  if v_affected <> 1 then
    raise exception 'FAIL: approved admin DELETE on rejected user avatar affected % rows (expected 1)', v_affected;
  end if;
  v_log := v_log || ' | approved-admin-all PASS';

  -- 1.8 OWNER DELETE still works for approved owner
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', v_owner_approved::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from storage.objects
   where bucket_id = 'avatars'
     and name = lower(v_owner_approved::text) || '.jpg';
  get diagnostics v_affected = row_count;
  if v_affected <> 1 then
    raise exception 'FAIL: approved owner DELETE on own avatar affected % rows (expected 1)', v_affected;
  end if;
  v_log := v_log || ' | owner-delete PASS';

  -- Roll back all ephemeral test data
  raise exception 'B-036 PASS (all writes rolled back) | %', v_log;
end;
$test$;


-- =====================================================================
-- 2. Staging HTTP Smoke Checks (run from terminal against STAGING only)
-- =====================================================================
-- 1) Anon listing returns [] (0 rows):
--    curl -sS -X POST "https://<STAGING_REF>.supabase.co/storage/v1/object/list/avatars" \
--      -H "apikey: <STAGING_ANON_KEY>" \
--      -H "Authorization: Bearer <STAGING_ANON_KEY>" \
--      -H "Content-Type: application/json" \
--      -d '{"prefix":"","limit":100,"offset":0}'
--    Expected: []
--
-- 2) Non-owner authenticated listing returns at most the caller's own `<uid>.jpg` (0 other-user rows):
--    curl -sS -X POST "https://<STAGING_REF>.supabase.co/storage/v1/object/list/avatars" \
--      -H "apikey: <STAGING_ANON_KEY>" \
--      -H "Authorization: Bearer <USER_JWT>" \
--      -H "Content-Type: application/json" \
--      -d '{"prefix":"","limit":100,"offset":0}'
--    Expected: [] or only [{"name":"<caller-uid>.jpg", ...}]
--
-- 3) Happy path — direct public avatar URL still works without auth:
--    curl -sS -o /dev/null -w "%{http_code}\n" \
--      "https://<STAGING_REF>.supabase.co/storage/v1/object/public/avatars/<EXISTING_UID>.jpg"
--    Expected: 200
