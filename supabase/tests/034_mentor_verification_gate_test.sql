-- B-16 Test Suite: Migration 034 mentor verification, object-version binding & admin audit gate
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
--
-- FAIL -> PASS workflow on staging (requires Migration 019 already applied):
--   1. BEFORE applying Migration 034: Section 1 FAILS (missing columns / admin edu_verified shortcut allowed).
--   2. Apply docs/migrations/034_profile_admin_verification_audit.sql on staging.
--   3. AFTER applying Migration 034: Section 0 confirms catalog/ACL invariants and Section 1 raises
--      "B-16 PASS (all writes rolled back) | ...".

-- =====================================================================
-- 0. Read-only: verify new columns, column privileges, RPC ACLs, constraints & triggers
-- =====================================================================
select
  column_name,
  data_type,
  is_nullable,
  column_default
from information_schema.columns
where table_schema = 'public'
  and table_name = 'profiles'
  and column_name in ('id_verified_by_admin', 'student_id_verified_version', 'reviewed_by', 'reviewed_at')
order by column_name;
-- Expected: 4 rows

select
  'profiles' as table_name,
  has_column_privilege('authenticated', 'public.profiles', 'id_verified_by_admin', 'UPDATE') as auth_upd_id_verified,
  has_column_privilege('authenticated', 'public.profiles', 'student_id_verified_version', 'UPDATE') as auth_upd_id_ver,
  has_column_privilege('authenticated', 'public.profiles', 'reviewed_by', 'UPDATE') as auth_upd_reviewed_by,
  has_column_privilege('authenticated', 'public.profiles', 'reviewed_at', 'UPDATE') as auth_upd_reviewed_at,
  has_column_privilege('authenticated', 'public.profiles', 'id_verified_by_admin', 'SELECT') as auth_sel_id_verified,
  has_column_privilege('authenticated', 'public.profiles', 'student_id_verified_version', 'SELECT') as auth_sel_id_ver,
  has_column_privilege('authenticated', 'public.profiles', 'reviewed_by', 'SELECT') as auth_sel_reviewed_by,
  has_column_privilege('authenticated', 'public.profiles', 'reviewed_at', 'SELECT') as auth_sel_reviewed_at;
-- Expected: auth_upd_id_verified=true, auth_upd_id_ver=true; all other 6 columns=false

select
  p.proname,
  has_function_privilege('anon', p.oid, 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') as auth_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') as svc_exec
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in (
    'can_write_own_mentor_id',
    'current_mentor_id_version',
    'lock_and_get_mentor_id_version',
    'admin_get_mentor_id_version',
    'lock_verified_mentor_id_object',
    'enforce_profile_insert_integrity',
    'prevent_role_status_escalation'
  )
order by p.proname;
-- Expected:
--   admin_get_mentor_id_version:      anon=false, auth=true,  svc=true
--   can_write_own_mentor_id:          anon=false, auth=true,  svc=true
--   current_mentor_id_version:        anon=false, auth=false, svc=true
--   enforce_profile_insert_integrity: anon=false, auth=false, svc=true
--   lock_and_get_mentor_id_version:   anon=false, auth=false, svc=true
--   lock_verified_mentor_id_object:   anon=false, auth=false, svc=true
--   prevent_role_status_escalation:   anon=false, auth=false, svc=true

select conname, pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid = 'public.profiles'::regclass
  and conname in (
    'profiles_edu_verified_requires_email_chk',
    'profiles_id_verified_requires_student_id_chk'
  )
order by conname;
-- Expected: 2 rows

select n.nspname, c.relname, t.tgname, t.tgenabled
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where not t.tgisinternal
  and (
    (n.nspname = 'public' and c.relname = 'profiles'
      and t.tgname in ('trg_enforce_profile_insert_integrity', 'trg_prevent_role_status_escalation'))
    or (n.nspname = 'storage' and c.relname = 'objects'
      and t.tgname = 'trg_lock_verified_mentor_id_object')
  )
order by n.nspname, c.relname, t.tgname;
-- Expected: 3 rows, all enabled ('O')

-- Audit ALL storage.objects policies (N4): confirm zero rogue catch-all policies and that
-- every mentor-ids write policy uses can_write_own_mentor_id().
select policyname, cmd, roles, qual, with_check
from pg_policies
where schemaname = 'storage'
  and tablename = 'objects'
order by cmd, policyname;

-- =====================================================================
-- 1. End-to-End B-16 Negative + Happy Path Suite (fully rolled back)
-- =====================================================================
do $test$
declare
  v_admin           uuid;
  v_pending_mentor  uuid;
  v_other_user      uuid;
  v_insert_uid      uuid := gen_random_uuid();
  v_dummy_id_url    text;
  v_live_ver        text;
  v_ver_tokyo       text;
  v_self_row        public.profiles;
  v_rows_affected   integer;
  v_row             public.profiles;
  v_log             text := '';
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('storage.allow_delete_query', 'true', true);

  -- Pick 3 distinct existing profiles for rollback-safe ephemeral fixtures
  select id into v_admin
  from public.profiles
  order by case when role = 'admin' and status = 'approved' then 0 else 1 end, created_at asc
  limit 1;

  select id into v_pending_mentor
  from public.profiles
  where id <> v_admin
  order by created_at asc
  limit 1;

  select id into v_other_user
  from public.profiles
  where id not in (v_admin, v_pending_mentor)
  order by created_at asc
  limit 1;

  if v_admin is null or v_pending_mentor is null or v_other_user is null then
    raise exception 'PRECONDITION: need at least 3 rows in public.profiles on staging';
  end if;

  -- Derive canonical student_id_url matching existing project ref check constraint (if any)
  select
    coalesce(
      (
        select regexp_replace(student_id_url, '/mentor-ids/[^/]+$', '/mentor-ids/' || lower(v_pending_mentor::text) || '.jpg')
        from public.profiles
        where student_id_url ~ '^https://[^/]+\.supabase\.co/storage/v1/object/authenticated/mentor-ids/'
        limit 1
      ),
      'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/mentor-ids/' || lower(v_pending_mentor::text) || '.jpg'
    )
  into v_dummy_id_url;

  -- Setup ephemeral fixture states as superuser/service_role (rolled back at end)
  update public.profiles
     set role = 'admin',
         status = 'approved'
   where id = v_admin;

  update public.profiles
     set role = 'mentor',
         status = 'pending',
         edu_verified = false,
         id_verified_by_admin = false,
         student_id_verified_version = null,
         edu_email = 'unverified@tum.de',
         student_id_url = null,
         reviewed_by = null,
         reviewed_at = null
   where id = v_pending_mentor;

  update public.profiles
     set role = 'mentor',
         status = 'approved'
   where id = v_other_user;

  -- Seed a synthetic mentor-ids storage object for v_pending_mentor
  delete from storage.objects
   where bucket_id = 'mentor-ids'
     and name = lower(v_pending_mentor::text) || '.jpg';

  insert into storage.objects (bucket_id, name, owner, metadata)
  values (
    'mentor-ids',
    lower(v_pending_mentor::text) || '.jpg',
    v_pending_mentor,
    '{"size": 30000, "mimetype": "image/jpeg", "eTag": "b16-etag-v1"}'::jsonb
  );

  -- -------------------------------------------------------------------
  -- B-16a: Pending mentor Tier-2 API writes denied (F-05 server gate)
  -- -------------------------------------------------------------------
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_pending_mentor::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_mentor, 'role', 'authenticated')::text, true);

  begin
    insert into public.mentor_busy_slots (mentor_id, start_at, end_at)
    values (v_pending_mentor, now() + interval '1 day', now() + interval '1 day 1 hour');
    raise exception 'FAIL B-16a: pending mentor inserted mentor_busy_slots';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16a(busy_slot)=DENIED; ';
  end;

  begin
    insert into public.chat_threads (student_id, mentor_id)
    values (v_pending_mentor, v_other_user);
    raise exception 'FAIL B-16a: pending mentor created chat_thread';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16a(thread)=DENIED; ';
  end;

  begin
    insert into public.kit_tasks (user_id, phase, title, is_done)
    values (v_pending_mentor, 'Pre-Arrival', 'B-16 test', false);
    raise exception 'FAIL B-16a: pending mentor inserted kit_task';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16a(kit)=DENIED; ';
  end;

  -- -------------------------------------------------------------------
  -- B-16b: Non-admin escalation & version RPC blocked
  -- -------------------------------------------------------------------
  begin
    update public.profiles set edu_verified = true where id = v_pending_mentor;
    raise exception 'FAIL B-16b: pending mentor self-verified edu_verified';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16b(edu)=DENIED; ';
  end;

  begin
    update public.profiles set id_verified_by_admin = true where id = v_pending_mentor;
    raise exception 'FAIL B-16b: pending mentor self-set id_verified_by_admin';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16b(id_chk)=DENIED; ';
  end;

  begin
    update public.profiles set student_id_verified_version = 'fake' where id = v_pending_mentor;
    raise exception 'FAIL B-16b: pending mentor self-set student_id_verified_version';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16b(ver)=DENIED; ';
  end;

  begin
    update public.profiles set reviewed_by = v_admin where id = v_pending_mentor;
    raise exception 'FAIL B-16b: pending mentor wrote reviewed_by';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16b(rev)=DENIED; ';
  end;

  begin
    perform public.admin_get_mentor_id_version(v_pending_mentor);
    raise exception 'FAIL B-16b: non-admin called admin_get_mentor_id_version';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16b(rpc)=DENIED; ';
  end;

  -- Switch to approved admin JWT
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  -- -------------------------------------------------------------------
  -- B-16d: Admin cannot flip edu_verified=true without id_verified_by_admin=true
  -- -------------------------------------------------------------------
  begin
    update public.profiles
       set status = 'approved',
           edu_verified = true
     where id = v_pending_mentor;
    raise exception 'FAIL B-16d: admin set edu_verified=true without id_verified_by_admin';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16d(shortcut)=DENIED; ';
  end;

  -- -------------------------------------------------------------------
  -- B-16e: Admin cannot set id_verified_by_admin=true when student_id_url is NULL
  -- -------------------------------------------------------------------
  begin
    update public.profiles
       set id_verified_by_admin = true,
           edu_verified = true,
           student_id_verified_version = public.admin_get_mentor_id_version(v_pending_mentor)
     where id = v_pending_mentor;
    raise exception 'FAIL B-16e: admin set id_verified_by_admin without student_id_url';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16e(no_id_url)=DENIED; ';
  end;

  -- -------------------------------------------------------------------
  -- B-16f: Admin cannot spoof reviewed_by / reviewed_at directly on UPDATE
  -- -------------------------------------------------------------------
  begin
    update public.profiles
       set reviewed_by = v_other_user
     where id = v_pending_mentor;
    raise exception 'FAIL B-16f: admin directly wrote reviewed_by';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16f(spoof_rev)=DENIED; ';
  end;

  -- -------------------------------------------------------------------
  -- B-16c: Admin approves WITHOUT OTP and WITHOUT ID checkbox (omitting edu_verified)
  --        -> edu_verified stays false
  -- -------------------------------------------------------------------
  update public.profiles
     set status = 'approved'
   where id = v_pending_mentor;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  select * into v_row from public.profiles where id = v_pending_mentor;
  if v_row.status <> 'approved'
     or v_row.edu_verified is not false
     or v_row.id_verified_by_admin is not false
     or v_row.reviewed_by <> v_admin
     or v_row.reviewed_at is null then
    raise exception 'FAIL B-16c: unexpected row state status=% edu=% id_chk=% rev_by=% rev_at=%',
      v_row.status, v_row.edu_verified, v_row.id_verified_by_admin, v_row.reviewed_by, v_row.reviewed_at;
  end if;
  v_log := v_log || 'B-16c(approve_unverified)=PASS; ';

  -- -------------------------------------------------------------------
  -- B-16g & B-16h (F1): TOCTOU version mismatch DENIED; matching version PASS;
  --                      post-verification mentor-ids overwrite/delete LOCKED
  -- -------------------------------------------------------------------
  update public.profiles
     set status = 'pending',
         edu_verified = false,
         id_verified_by_admin = false,
         student_id_verified_version = null,
         edu_email = '',
         student_id_url = v_dummy_id_url,
         reviewed_by = null,
         reviewed_at = null
   where id = v_pending_mentor;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  -- B-16g: Stale/swapped object version rejected
  begin
    update public.profiles
       set status = 'approved',
           edu_verified = true,
           id_verified_by_admin = true,
           student_id_verified_version = 'stale-etag:1970-01-01'
     where id = v_pending_mentor;
    raise exception 'FAIL B-16g: accepted stale student_id_verified_version';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16g(toctou_ver)=DENIED; ';
  end;

  -- B-16h: Exact live object version is timezone-independent (N2) and accepted even with empty edu_email
  execute 'set local time zone ''UTC''';
  v_live_ver := public.admin_get_mentor_id_version(v_pending_mentor);
  execute 'set local time zone ''Asia/Tokyo''';
  v_ver_tokyo := public.admin_get_mentor_id_version(v_pending_mentor);
  execute 'set local time zone ''UTC''';
  if v_live_ver is null or char_length(trim(v_live_ver)) = 0 or v_live_ver <> v_ver_tokyo then
    raise exception 'FAIL B-16h(N2): version token unstable across timezones utc=% tokyo=%', v_live_ver, v_ver_tokyo;
  end if;

  update public.profiles
     set status = 'approved',
         edu_verified = true,
         id_verified_by_admin = true,
         student_id_verified_version = v_live_ver
   where id = v_pending_mentor;

  -- N1/N5: Even an admin cannot delete a verified mentor's ID object while id_verified_by_admin = true
  begin
    delete from storage.objects
     where bucket_id = 'mentor-ids'
       and name = lower(v_pending_mentor::text) || '.jpg';
    raise exception 'FAIL B-16h(N5): admin deleted verified mentor-ids storage object';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16h(admin_del_locked)=DENIED; ';
  end;

  -- Verify post-verification mentor cannot overwrite/delete mentor-ids/<uid>.jpg AND reviewed_by is redacted (N3)
  perform set_config('request.jwt.claim.sub', v_pending_mentor::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_mentor, 'role', 'authenticated')::text, true);

  select * into v_self_row from public.get_my_private_profile() limit 1;
  if v_self_row.reviewed_by is not null then
    raise exception 'FAIL B-16h(N3): get_my_private_profile exposed reviewed_by=% to non-admin', v_self_row.reviewed_by;
  end if;
  v_log := v_log || 'B-16h(N3_redacted)=PASS; ';

  if public.can_write_own_mentor_id() is not false then
    raise exception 'FAIL B-16h: can_write_own_mentor_id() still true after verification';
  end if;

  update storage.objects
     set metadata = '{"size": 99999, "mimetype": "image/jpeg", "eTag": "swapped"}'::jsonb
   where bucket_id = 'mentor-ids'
     and name = lower(v_pending_mentor::text) || '.jpg';
  get diagnostics v_rows_affected = row_count;
  if v_rows_affected <> 0 then
    raise exception 'FAIL B-16h: verified mentor overwrote storage.objects row';
  end if;

  delete from storage.objects
   where bucket_id = 'mentor-ids'
     and name = lower(v_pending_mentor::text) || '.jpg';
  get diagnostics v_rows_affected = row_count;
  if v_rows_affected <> 0 then
    raise exception 'FAIL B-16h: verified mentor deleted storage.objects row';
  end if;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  select * into v_row from public.profiles where id = v_pending_mentor;
  if v_row.status <> 'approved'
     or v_row.edu_verified is not true
     or v_row.id_verified_by_admin is not true
     or v_row.student_id_verified_version <> v_live_ver
     or v_row.reviewed_by <> v_admin
     or v_row.reviewed_at is null then
    raise exception 'FAIL B-16h: ID-only verification failed state=%', v_row;
  end if;
  v_log := v_log || 'B-16h(id_verified+locked)=PASS; ';

  -- -------------------------------------------------------------------
  -- B-16i (F2): Stale admin approval (omitting edu_verified) preserves concurrent OTP
  -- -------------------------------------------------------------------
  update public.profiles
     set status = 'pending',
         edu_verified = true,
         id_verified_by_admin = false,
         student_id_verified_version = null,
         edu_email = 'otp-' || substr(md5(gen_random_uuid()::text), 1, 8) || '@tum.de',
         student_id_url = null,
         reviewed_by = null,
         reviewed_at = null
   where id = v_pending_mentor;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  update public.profiles
     set status = 'approved'
   where id = v_pending_mentor;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  select * into v_row from public.profiles where id = v_pending_mentor;
  if v_row.status <> 'approved'
     or v_row.edu_verified is not true
     or v_row.id_verified_by_admin is not false
     or v_row.reviewed_by <> v_admin then
    raise exception 'FAIL B-16i: stale admin approve wiped OTP edu_verified';
  end if;
  v_log := v_log || 'B-16i(otp_preserved)=PASS; ';

  -- -------------------------------------------------------------------
  -- B-16j: verifyStudentID does NOT un-reject a rejected profile
  -- -------------------------------------------------------------------
  update public.profiles
     set status = 'rejected',
         edu_verified = false,
         id_verified_by_admin = false,
         student_id_verified_version = null,
         edu_email = '',
         student_id_url = v_dummy_id_url
   where id = v_pending_mentor;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  v_live_ver := public.admin_get_mentor_id_version(v_pending_mentor);
  update public.profiles
     set edu_verified = true,
         id_verified_by_admin = true,
         student_id_verified_version = v_live_ver
   where id = v_pending_mentor;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  select * into v_row from public.profiles where id = v_pending_mentor;
  if v_row.status <> 'rejected' or v_row.edu_verified is not true or v_row.id_verified_by_admin is not true then
    raise exception 'FAIL B-16j: verifyStudentID mutated rejected status=%', v_row.status;
  end if;
  v_log := v_log || 'B-16j(no_unreject)=PASS; ';

  -- -------------------------------------------------------------------
  -- B-16k: Demoting clears id_verified_by_admin and student_id_verified_version
  -- -------------------------------------------------------------------
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  update public.profiles
     set role = 'student',
         status = 'approved',
         edu_verified = false
   where id = v_pending_mentor;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  select * into v_row from public.profiles where id = v_pending_mentor;
  if v_row.id_verified_by_admin is not false
     or v_row.edu_verified is not false
     or v_row.student_id_verified_version is not null then
    raise exception 'FAIL B-16k: clearing edu_verified did not clear id verification fields';
  end if;
  v_log := v_log || 'B-16k(demote_clears)=PASS; ';

  -- -------------------------------------------------------------------
  -- B-16l (F3): Admin INSERT cannot forge reviewed_by/reviewed_at or unbacked edu_verified
  -- -------------------------------------------------------------------
  insert into auth.users (id, email)
  values (v_insert_uid, 'b16-ins-' || substr(v_insert_uid::text, 1, 8) || '@example.com');
  -- handle_new_user() trigger auto-inserts profile; remove it to test admin INSERT directly
  delete from public.profiles where id = v_insert_uid;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  begin
    insert into public.profiles (id, email, full_name, role, status, reviewed_by, reviewed_at)
    values (v_insert_uid, 'b16-ins@example.com', 'Forged', 'mentor', 'approved', v_other_user, '2020-01-01T00:00:00Z');
    raise exception 'FAIL B-16l: admin INSERT forged reviewed_by/reviewed_at';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16l(ins_rev)=DENIED; ';
  end;

  begin
    insert into public.profiles (id, email, full_name, role, status, edu_verified, id_verified_by_admin)
    values (v_insert_uid, 'b16-ins@example.com', 'Unbacked', 'mentor', 'approved', true, false);
    raise exception 'FAIL B-16l: admin INSERT set unbacked edu_verified=true';
  exception when insufficient_privilege then
    v_log := v_log || 'B-16l(ins_edu)=DENIED; ';
  end;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  -- -------------------------------------------------------------------
  -- B-16m (F6): Switching back to mentor forces pending & resets admin ID verification
  -- -------------------------------------------------------------------
  update public.profiles
     set role = 'student',
         status = 'approved',
         edu_verified = true,
         id_verified_by_admin = true,
         student_id_verified_version = v_live_ver,
         edu_email = '',
         student_id_url = v_dummy_id_url
   where id = v_pending_mentor;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', v_pending_mentor::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_mentor, 'role', 'authenticated')::text, true);

  update public.profiles
     set role = 'mentor'
   where id = v_pending_mentor;

  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  select * into v_row from public.profiles where id = v_pending_mentor;
  if v_row.status <> 'pending'
     or v_row.id_verified_by_admin is not false
     or v_row.student_id_verified_version is not null
     or v_row.edu_verified is not false then
    raise exception 'FAIL B-16m: role switch to mentor kept prior admin ID verification';
  end if;
  v_log := v_log || 'B-16m(role_switch_resets)=PASS';

  -- Roll back all ephemeral fixture mutations
  raise exception 'B-16 PASS (all writes rolled back) | %', v_log;
end;
$test$;
