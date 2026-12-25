-- B-035 Test Suite: Migration 035 rejected/pending-user RLS hardening & is_approved(uuid) oracle closure
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
--
-- FAIL -> PASS workflow on staging (requires Migration 034 already applied):
--   1. BEFORE applying Migration 035: Section 1 FAILS (is_approved(other_uid) oracle succeeds,
--      rejected/pending users can INSERT/UPDATE group_memberships, read peer_group_messages,
--      UPDATE bookings/kit_tasks, or spoof reviewed_by on INSERT).
--   2. Apply docs/migrations/035_harden_rejected_pending_rls_and_is_approved.sql on staging.
--   3. AFTER applying Migration 035: Section 0 confirms catalog/ACL invariants and Section 1 raises
--      "B-035 PASS (all writes rolled back) | ...".

-- =====================================================================
-- 0. Read-only: verify function ACLs & hardened RLS policies
-- =====================================================================
select
  p.oid::regprocedure as signature,
  has_function_privilege('anon', p.oid, 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') as auth_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') as svc_exec
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('is_approved', 'is_approved_group_member')
order by p.oid::regprocedure::text;
-- Expected:
--   is_approved():                    anon=false, auth=true,  svc=true
--   is_approved(uuid):                anon=false, auth=false, svc=true
--   is_approved_group_member(uuid):   anon=false, auth=true,  svc=true

-- Confirm zero remaining policies still call is_approved((SELECT auth.uid()))
select schemaname, tablename, policyname, cmd, roles, qual, with_check
from pg_policies
where (coalesce(qual, '') ilike '%is_approved(%auth.uid%'
   or coalesce(with_check, '') ilike '%is_approved(%auth.uid%');
-- Expected: 0 rows

-- Confirm target policies are scoped TO authenticated and reference is_approved()
select schemaname, tablename, policyname, cmd, roles, qual, with_check
from pg_policies
where (schemaname = 'public' and tablename in ('group_memberships', 'bookings', 'kit_tasks')
       and cmd in ('INSERT', 'UPDATE', 'DELETE'))
   or (schemaname = 'storage' and tablename = 'objects'
       and policyname in (
         'Authenticated users upload chat attachments',
         'Authenticated users read chat attachments',
         'Approved owners delete own chat attachments, admins delete any'
       ))
order by schemaname, tablename, cmd, policyname;

-- =====================================================================
-- 1. End-to-End B-035 Negative + Happy Path Suite (fully rolled back)
-- =====================================================================
do $test$
declare
  v_admin            uuid;
  v_approved_student uuid;
  v_pending_user     uuid;
  v_rejected_user    uuid;
  v_approved_mentor  uuid;
  v_group_a          uuid;
  v_group_b          uuid;
  v_group_c          uuid;
  v_group_msg_id     uuid;
  v_booking_rej      uuid;
  v_booking_pend     uuid;
  v_booking_ok       uuid;
  v_task_rej         uuid;
  v_task_pend        uuid;
  v_task_ok          uuid;
  v_mem_rej_id       uuid;
  v_mem_pend_id      uuid;
  v_mem_ok_id        uuid;
  v_bool             boolean;
  v_cnt              integer;
  v_rows             integer;
  v_reviewed_by      uuid;
  v_status           text;
  v_log              text := '';
begin
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claims', '', true);

  -- Pick 5 distinct existing profiles for rollback-safe ephemeral fixtures
  select id into v_admin
  from public.profiles
  order by case when role = 'admin' and status = 'approved' then 0 else 1 end, created_at asc
  limit 1;

  select id into v_approved_student
  from public.profiles
  where id <> v_admin
  order by created_at asc
  limit 1;

  select id into v_pending_user
  from public.profiles
  where id not in (v_admin, v_approved_student)
  order by created_at asc
  limit 1;

  select id into v_rejected_user
  from public.profiles
  where id not in (v_admin, v_approved_student, v_pending_user)
  order by created_at asc
  limit 1;

  select id into v_approved_mentor
  from public.profiles
  where id not in (v_admin, v_approved_student, v_pending_user, v_rejected_user)
  order by created_at asc
  limit 1;

  if v_admin is null
     or v_approved_student is null
     or v_pending_user is null
     or v_rejected_user is null
     or v_approved_mentor is null then
    raise exception 'PRECONDITION: need at least 5 rows in public.profiles on staging';
  end if;

  -- Setup ephemeral profile states as superuser/postgres (all writes rolled back at end)
  update public.profiles set role = 'admin',   status = 'approved' where id = v_admin;
  update public.profiles set role = 'student', status = 'approved' where id = v_approved_student;
  update public.profiles set role = 'mentor',  status = 'pending'  where id = v_pending_user;
  update public.profiles set role = 'student', status = 'rejected' where id = v_rejected_user;
  update public.profiles
     set role = 'mentor',
         status = 'approved',
         accept_async = true,
         accept_calls = true,
         accept_pickup = true
   where id = v_approved_mentor;

  -- Isolate rejected_user <-> pending_user from any pre-existing staging bookings/threads (rolled back at end)
  delete from public.bookings
   where (student_id = v_rejected_user and mentor_id = v_pending_user)
      or (student_id = v_pending_user and mentor_id = v_rejected_user);
  delete from public.chat_threads
   where (student_id = v_rejected_user and mentor_id = v_pending_user)
      or (student_id = v_pending_user and mentor_id = v_rejected_user);

  -- Ephemeral peer groups
  insert into public.peer_groups (name, university, home_country)
  values ('B-035 Group A', 'TU Munich', 'India')
  returning id into v_group_a;

  insert into public.peer_groups (name, university, home_country)
  values ('B-035 Group B', 'RWTH Aachen', 'India')
  returning id into v_group_b;

  insert into public.peer_groups (name, university, home_country)
  values ('B-035 Group C', 'ETH Zurich', 'India')
  returning id into v_group_c;

  -- Group A memberships: approved_student + rejected_user (prior approved member!) + pending_user (prior approved!)
  insert into public.group_memberships (group_id, user_id, status, reviewed_by)
  values
    (v_group_a, v_approved_student, 'approved', v_admin),
    (v_group_a, v_rejected_user,    'approved', v_admin),
    (v_group_a, v_pending_user,     'approved', v_admin);

  -- Group A message (by approved_student)
  insert into public.peer_group_messages (group_id, sender_id, content)
  values (v_group_a, v_approved_student, 'Hello group members from B-035 fixture')
  returning id into v_group_msg_id;

  -- Group B rejected memberships for re-request tests
  insert into public.group_memberships (group_id, user_id, status, reviewed_by)
  values (v_group_b, v_rejected_user, 'rejected', v_admin)
  returning id into v_mem_rej_id;

  insert into public.group_memberships (group_id, user_id, status, reviewed_by)
  values (v_group_b, v_pending_user, 'rejected', v_admin)
  returning id into v_mem_pend_id;

  -- Ephemeral bookings
  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
  values (v_rejected_user, v_approved_mentor, 'Async Q&A', 0, 'pending', 'Async', 'rej booking')
  returning id into v_booking_rej;

  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
  values (v_approved_student, v_pending_user, 'Async Q&A', 0, 'pending', 'Async', 'pend mentor booking')
  returning id into v_booking_pend;

  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
  values (v_approved_student, v_approved_mentor, 'Async Q&A', 0, 'pending', 'Async', 'ok booking')
  returning id into v_booking_ok;

  -- Ephemeral kit_tasks
  insert into public.kit_tasks (user_id, mentor_id, phase, title)
  values (v_rejected_user, v_approved_mentor, 'Pre-Departure', 'Rej user task')
  returning id into v_task_rej;

  insert into public.kit_tasks (user_id, mentor_id, phase, title)
  values (v_pending_user, v_approved_mentor, 'Pre-Departure', 'Pend user task')
  returning id into v_task_pend;

  insert into public.kit_tasks (user_id, mentor_id, phase, title)
  values (v_approved_student, v_approved_mentor, 'Pre-Departure', 'Approved user task')
  returning id into v_task_ok;

  -- ===================================================================
  -- NEGATIVE B-TESTS (must FAIL before 035 -> PASS after 035)
  -- ===================================================================

  -- B-35.1: authenticated CANNOT call is_approved(other_uid) (status oracle revoked)
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('sub', v_approved_student::text, 'role', 'authenticated')::text, true);

  begin
    perform public.is_approved(v_pending_user);
    raise exception 'B-35.1 FAIL: authenticated could execute is_approved(other_uid) oracle';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.1a_oracle_revoked=OK; ';
  end;

  -- B-35.1b: anon CANNOT execute parameterless is_approved()
  execute 'set local role anon';
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);

  begin
    perform public.is_approved();
    raise exception 'B-35.1b FAIL: anon could execute is_approved()';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.1b_anon_revoked=OK; ';
  end;

  -- B-35.2a: rejected user CANNOT INSERT into group_memberships (fresh group C, no prior row)
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('sub', v_rejected_user::text, 'role', 'authenticated')::text, true);

  begin
    insert into public.group_memberships (group_id, user_id, status)
    values (v_group_c, v_rejected_user, 'pending');
    raise exception 'B-35.2a FAIL: rejected user inserted group_membership';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.2a_rej_gm_ins=BLOCKED; ';
  end;

  -- B-35.2b: pending user CANNOT INSERT into group_memberships (fresh group C, no prior row)
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_user::text, 'role', 'authenticated')::text, true);

  begin
    insert into public.group_memberships (group_id, user_id, status)
    values (v_group_c, v_pending_user, 'pending');
    raise exception 'B-35.2b FAIL: pending user inserted group_membership';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.2b_pend_gm_ins=BLOCKED; ';
  end;

  -- B-35.2c: approved user CANNOT spoof reviewed_by on INSERT (existing admin UUID)
  perform set_config('request.jwt.claims', json_build_object('sub', v_approved_student::text, 'role', 'authenticated')::text, true);

  begin
    insert into public.group_memberships (group_id, user_id, status, reviewed_by)
    values (v_group_c, v_approved_student, 'pending', v_admin);
    raise exception 'B-35.2c FAIL: approved user spoofed reviewed_by on group_memberships INSERT';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.2c_spoof_reviewed_by=BLOCKED; ';
  end;

  -- B-35.2d: approved user CANNOT probe profile UUIDs via reviewed_by FK oracle (must fail 42501 RLS, not 23503 FK)
  begin
    insert into public.group_memberships (group_id, user_id, status, reviewed_by)
    values (v_group_c, v_approved_student, 'pending', gen_random_uuid());
    raise exception 'B-35.2d FAIL: approved user inserted non-null fake reviewed_by';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.2d_fk_oracle=BLOCKED_42501; ';
    when foreign_key_violation then
      raise exception 'B-35.2d FAIL: hit FK 23503 instead of RLS 42501 (reviewed_by oracle leaked)';
  end;

  -- B-35.3a: rejected user CANNOT UPDATE rejected group_membership back to pending
  perform set_config('request.jwt.claims', json_build_object('sub', v_rejected_user::text, 'role', 'authenticated')::text, true);

  update public.group_memberships
     set status = 'pending'
   where id = v_mem_rej_id;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.3a FAIL: rejected user updated group_membership (% rows)', v_rows;
  end if;
  v_log := v_log || 'B-35.3a_rej_gm_upd=BLOCKED; ';

  -- B-35.3b: pending user CANNOT UPDATE rejected group_membership back to pending
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_user::text, 'role', 'authenticated')::text, true);

  update public.group_memberships
     set status = 'pending'
   where id = v_mem_pend_id;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.3b FAIL: pending user updated group_membership (% rows)', v_rows;
  end if;
  v_log := v_log || 'B-35.3b_pend_gm_upd=BLOCKED; ';

  -- B-35.4: rejected prior approved group member CANNOT read peer_group_messages, fellow members, or insert reports
  perform set_config('request.jwt.claims', json_build_object('sub', v_rejected_user::text, 'role', 'authenticated')::text, true);

  select public.is_approved_group_member(v_group_a) into v_bool;
  if v_bool is distinct from false then
    raise exception 'B-35.4a FAIL: is_approved_group_member returned % for rejected user', v_bool;
  end if;

  select count(*) into v_cnt
  from public.peer_group_messages
  where group_id = v_group_a;
  if v_cnt <> 0 then
    raise exception 'B-35.4b FAIL: rejected prior member read % peer_group_messages', v_cnt;
  end if;

  select count(*) into v_cnt
  from public.group_memberships
  where group_id = v_group_a
    and user_id <> v_rejected_user;
  if v_cnt <> 0 then
    raise exception 'B-35.4c FAIL: rejected prior member read % fellow group_memberships', v_cnt;
  end if;

  select count(*) into v_cnt
  from public.profiles
  where id = v_pending_user;
  if v_cnt <> 0 then
    raise exception 'B-35.4d0 FAIL: rejected prior member read non-approved fellow member profile via group policy';
  end if;

  begin
    insert into public.peer_group_message_reports (message_id, reporter_id, reason)
    values (v_group_msg_id, v_rejected_user, 'Attempt by rejected user');
    raise exception 'B-35.4d FAIL: rejected prior member inserted peer_group_message_report';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-35.4_rej_group_access=BLOCKED; ';
  end;

  -- B-35.4e: pending prior approved group member CANNOT read peer_group_messages
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_user::text, 'role', 'authenticated')::text, true);

  select count(*) into v_cnt
  from public.peer_group_messages
  where group_id = v_group_a;
  if v_cnt <> 0 then
    raise exception 'B-35.4e FAIL: pending prior member read % peer_group_messages', v_cnt;
  end if;
  v_log := v_log || 'B-35.4e_pend_group_msgs=BLOCKED; ';

  -- B-35.5a: rejected student CANNOT UPDATE own booking
  perform set_config('request.jwt.claims', json_build_object('sub', v_rejected_user::text, 'role', 'authenticated')::text, true);

  update public.bookings
     set status = 'cancelled'
   where id = v_booking_rej;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.5a FAIL: rejected student updated booking (% rows)', v_rows;
  end if;
  v_log := v_log || 'B-35.5a_rej_booking_upd=BLOCKED; ';

  -- B-35.5b: pending mentor CANNOT UPDATE own booking
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_user::text, 'role', 'authenticated')::text, true);

  update public.bookings
     set status = 'confirmed'
   where id = v_booking_pend;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.5b FAIL: pending mentor updated booking (% rows)', v_rows;
  end if;
  v_log := v_log || 'B-35.5b_pend_booking_upd=BLOCKED; ';

  -- B-35.6a/b: rejected user CANNOT UPDATE or DELETE own kit_tasks
  perform set_config('request.jwt.claims', json_build_object('sub', v_rejected_user::text, 'role', 'authenticated')::text, true);

  update public.kit_tasks set is_done = true where id = v_task_rej;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.6a FAIL: rejected user updated kit_task (% rows)', v_rows;
  end if;

  delete from public.kit_tasks where id = v_task_rej;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.6b FAIL: rejected user deleted kit_task (% rows)', v_rows;
  end if;

  -- B-35.6c/d: pending user CANNOT UPDATE or DELETE own kit_tasks
  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_user::text, 'role', 'authenticated')::text, true);

  update public.kit_tasks set is_done = true where id = v_task_pend;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.6c FAIL: pending user updated kit_task (% rows)', v_rows;
  end if;

  delete from public.kit_tasks where id = v_task_pend;
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'B-35.6d FAIL: pending user deleted kit_task (% rows)', v_rows;
  end if;
  v_log := v_log || 'B-35.6_rej_pend_kit_upd_del=BLOCKED; ';

  -- ===================================================================
  -- HAPPY PATHS (approved user + approved admin flows still PASS)
  -- ===================================================================

  -- HP-1: approved user calls is_approved()=true, inserts group_membership, admin rejects, user re-requests
  perform set_config('request.jwt.claims', json_build_object('sub', v_approved_student::text, 'role', 'authenticated')::text, true);

  select public.is_approved() into v_bool;
  if v_bool is distinct from true then
    raise exception 'HP-1a FAIL: is_approved() returned % for approved student', v_bool;
  end if;

  insert into public.group_memberships (group_id, user_id, status)
  values (v_group_c, v_approved_student, 'pending')
  returning id into v_mem_ok_id;

  -- Admin rejects that membership (setting reviewed_by)
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin::text, 'role', 'authenticated')::text, true);
  update public.group_memberships
     set status = 'rejected',
         reviewed_by = v_admin
   where id = v_mem_ok_id;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-1b FAIL: approved admin could not reject group_membership';
  end if;

  -- Approved student re-requests join (trigger clears reviewed_by -> NULL, passes WITH CHECK)
  perform set_config('request.jwt.claims', json_build_object('sub', v_approved_student::text, 'role', 'authenticated')::text, true);
  update public.group_memberships
     set status = 'pending'
   where id = v_mem_ok_id
  returning status, reviewed_by into v_status, v_reviewed_by;
  if v_status <> 'pending' or v_reviewed_by is not null then
    raise exception 'HP-1c FAIL: approved user re-request got status=%, reviewed_by=%', v_status, v_reviewed_by;
  end if;
  v_log := v_log || 'HP-1_gm_ins_rereq=OK; ';

  -- HP-2: approved group member reads peer_group_messages, sees fellow members, inserts report
  select public.is_approved_group_member(v_group_a) into v_bool;
  if v_bool is distinct from true then
    raise exception 'HP-2a FAIL: is_approved_group_member returned % for approved member', v_bool;
  end if;

  select count(*) into v_cnt from public.peer_group_messages where group_id = v_group_a;
  if v_cnt < 1 then
    raise exception 'HP-2b FAIL: approved member could not read peer_group_messages';
  end if;

  insert into public.peer_group_message_reports (message_id, reporter_id, reason)
  values (v_group_msg_id, v_approved_student, 'Happy path report check');
  v_log := v_log || 'HP-2_group_read_report=OK; ';

  -- HP-3: approved student updates own booking; approved user updates & deletes own kit_task + inserts new kit_task (migrated policy)
  update public.bookings set status = 'cancelled' where id = v_booking_ok;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-3a FAIL: approved student could not cancel own booking';
  end if;

  update public.kit_tasks set is_done = true where id = v_task_ok;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-3b FAIL: approved user could not update own kit_task';
  end if;

  delete from public.kit_tasks where id = v_task_ok;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-3c FAIL: approved user could not delete own kit_task';
  end if;

  insert into public.kit_tasks (user_id, phase, title)
  values (v_approved_student, 'Pre-Departure', 'HP-3d migrated insert check');
  v_log := v_log || 'HP-3_booking_kit_crud=OK; ';

  -- HP-4: approved admin reads peer_group_messages, updates booking, updates/deletes kit_task
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin::text, 'role', 'authenticated')::text, true);

  select count(*) into v_cnt from public.peer_group_messages where group_id = v_group_a;
  if v_cnt < 1 then
    raise exception 'HP-4a FAIL: approved admin could not read peer_group_messages';
  end if;

  update public.bookings set status = 'cancelled' where id = v_booking_rej;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-4b FAIL: approved admin could not update rejected user booking';
  end if;

  update public.kit_tasks set is_done = true where id = v_task_rej;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-4c FAIL: approved admin could not update rejected user kit_task';
  end if;

  delete from public.kit_tasks where id = v_task_rej;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'HP-4d FAIL: approved admin could not delete rejected user kit_task';
  end if;
  v_log := v_log || 'HP-4_admin_flows=OK; ';

  -- Roll back ALL ephemeral fixture mutations cleanly while reporting full pass log
  raise exception 'B-035 PASS (all writes rolled back) | %', v_log;
end;
$test$;
