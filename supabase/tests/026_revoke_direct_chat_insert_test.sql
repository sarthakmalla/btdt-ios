-- Migration 026: Direct chat INSERT revocation (B-24), happy-path mod_insert_chat_message,
-- and preserved SELECT / DELETE / chat_reports / peer_group_message_reports tests.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
--
-- FAIL -> PASS workflow on staging:
--   1. BEFORE applying Migration 026: run Section 1 -> expects FAIL on B-24a
--      ("FAIL: B-24a authenticated direct INSERT into chat_messages succeeded").
--   2. Apply docs/migrations/026_revoke_direct_chat_insert.sql on staging.
--   3. AFTER applying Migration 026: run Section 0 (catalog assertions) and Section 1 ->
--      expects "026 PASS (all writes rolled back) | ...".

-- =====================================================================
-- 0. Read-only: verify revoked INSERT privileges, dropped INSERT policies,
--    preserved SELECT / DELETE / report privileges, and Realtime publication
-- =====================================================================
select
  t.table_name,
  has_table_privilege('public', format('public.%I', t.table_name), 'INSERT') as public_insert,
  has_table_privilege('anon', format('public.%I', t.table_name), 'INSERT') as anon_insert,
  has_table_privilege('authenticated', format('public.%I', t.table_name), 'INSERT') as authenticated_insert,
  has_table_privilege('service_role', format('public.%I', t.table_name), 'INSERT') as service_role_insert,
  has_table_privilege('authenticated', format('public.%I', t.table_name), 'SELECT') as authenticated_select,
  has_table_privilege('authenticated', format('public.%I', t.table_name), 'DELETE') as authenticated_delete
from (values ('chat_messages'), ('peer_group_messages')) as t(table_name)
order by t.table_name;
-- Expected after Migration 026:
--   chat_messages:       public_insert=false, anon_insert=false, authenticated_insert=false, service_role_insert=true, authenticated_select=true, authenticated_delete=false
--   peer_group_messages: public_insert=false, anon_insert=false, authenticated_insert=false, service_role_insert=true, authenticated_select=true, authenticated_delete=true

select
  t.table_name,
  has_table_privilege('authenticated', format('public.%I', t.table_name), 'SELECT') as authenticated_select,
  has_table_privilege('authenticated', format('public.%I', t.table_name), 'INSERT') as authenticated_insert,
  has_table_privilege('authenticated', format('public.%I', t.table_name), 'DELETE') as authenticated_delete
from (values ('chat_reports'), ('peer_group_message_reports')) as t(table_name)
order by t.table_name;
-- Expected: authenticated_select=true, authenticated_insert=true, authenticated_delete=true for both

-- Confirm ZERO INSERT or ALL policies remain on chat_messages or peer_group_messages
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename in ('chat_messages', 'peer_group_messages')
  and cmd in ('INSERT', 'ALL')
order by tablename, policyname;
-- Expected: 0 rows

-- Confirm SELECT policies (both tables) and admin DELETE policy (peer_group_messages) remain intact
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename in ('chat_messages', 'peer_group_messages')
order by tablename, cmd, policyname;
-- Expected: 3 rows
--   chat_messages       | Thread participants can view messages                      | SELECT
--   peer_group_messages | Admins can delete group messages                           | DELETE
--   peer_group_messages | Approved group members and admins can read group messages  | SELECT

-- Confirm Realtime publication entry on chat_messages is intact (when Realtime is enabled)
select pubname, schemaname, tablename
from pg_publication_tables
where pubname = 'supabase_realtime'
  and schemaname = 'public'
  and tablename in ('chat_messages', 'bookings')
order by tablename;

-- =====================================================================
-- 1. End-to-End B-24 (Direct INSERT Denied) + Happy Path & Preserved Features Suite (rolled back)
-- =====================================================================
do $test$
declare
  v_approved_ids  uuid[];
  v_student       uuid;
  v_mentor        uuid;
  v_admin_user    uuid;
  v_thread        uuid;
  v_group         uuid;
  v_res           jsonb;
  v_dm_msg_id     uuid;
  v_group_msg_id  uuid;
  v_found_count   integer;
  v_deleted       integer;
  v_log           text := '';
begin
  -- Auto-pick 3 distinct approved profiles and create/reuse ephemeral rolled-back fixtures
  perform set_config('request.jwt.claims', '', true);

  select array_agg(id)
    into v_approved_ids
  from (
    select id
    from public.profiles
    where status = 'approved'
    order by created_at asc
    limit 3
  ) p;

  if coalesce(array_length(v_approved_ids, 1), 0) < 3 then
    raise exception 'PRECONDITION: need at least 3 approved rows in public.profiles on staging';
  end if;

  v_student := v_approved_ids[1];
  v_mentor := v_approved_ids[2];
  v_admin_user := v_approved_ids[3];

  select t.id
    into v_thread
  from public.chat_threads t
  where (t.student_id = v_student and t.mentor_id = v_mentor)
     or (t.student_id = v_mentor and t.mentor_id = v_student)
  limit 1;

  if v_thread is null then
    insert into public.chat_threads (student_id, mentor_id)
    values (v_student, v_mentor)
    returning id into v_thread;
  end if;

  insert into public.peer_groups (name, university, home_country)
  values ('__026_test_group__', 'Test University', 'DE')
  returning id into v_group;

  insert into public.group_memberships (group_id, user_id, status)
  values (v_group, v_student, 'approved');

  -- Ephemerally promote v_admin_user to admin (rolled back by final RAISE EXCEPTION)
  update public.profiles set role = 'admin' where id = v_admin_user;

  -- -------------------------------------------------------------------
  -- B-24a: authenticated approved thread participant direct INSERT into chat_messages -> denied
  -- -------------------------------------------------------------------
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    insert into public.chat_messages (thread_id, sender_id, text)
    values (v_thread, v_student, 'B-24a direct DM insert attempt');
    raise exception 'FAIL: B-24a authenticated direct INSERT into chat_messages succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-24a-dm-auth-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- B-24b: authenticated approved group member direct INSERT into peer_group_messages -> denied
  -- -------------------------------------------------------------------
  begin
    insert into public.peer_group_messages (group_id, sender_id, content)
    values (v_group, v_student, 'B-24b direct group insert attempt');
    raise exception 'FAIL: B-24b authenticated direct INSERT into peer_group_messages succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-24b-group-auth-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- B-24c: anon direct INSERT into both tables -> denied
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;

  begin
    insert into public.chat_messages (thread_id, sender_id, text)
    values (v_thread, v_student, 'B-24c anon DM insert attempt');
    raise exception 'FAIL: B-24c anon direct INSERT into chat_messages succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-24c-dm-anon-denied PASS';
  end;

  begin
    insert into public.peer_group_messages (group_id, sender_id, content)
    values (v_group, v_student, 'B-24c anon group insert attempt');
    raise exception 'FAIL: B-24c anon direct INSERT into peer_group_messages succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-24c-group-anon-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- B-24d: authenticated admin direct INSERT into both tables -> still denied
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_admin_user::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    insert into public.chat_messages (thread_id, sender_id, text)
    values (v_thread, v_admin_user, 'B-24d admin direct DM insert attempt');
    raise exception 'FAIL: B-24d admin direct INSERT into chat_messages succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-24d-dm-admin-denied PASS';
  end;

  begin
    insert into public.peer_group_messages (group_id, sender_id, content)
    values (v_group, v_admin_user, 'B-24d admin direct group insert attempt');
    raise exception 'FAIL: B-24d admin direct INSERT into peer_group_messages succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-24d-group-admin-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- Happy Path: service_role calling mod_insert_chat_message succeeds for DM & Group
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  v_res := public.mod_insert_chat_message('dm', v_thread, v_student, '026 happy path DM');
  v_dm_msg_id := (v_res->>'id')::uuid;
  if v_dm_msg_id is null or v_res->>'text' <> '026 happy path DM' then
    raise exception 'FAIL: unexpected DM mod_insert_chat_message result: %', v_res;
  end if;
  v_log := v_log || ' | happy-dm PASS';

  v_res := public.mod_insert_chat_message('group', v_group, v_student, '026 happy path group');
  v_group_msg_id := (v_res->>'id')::uuid;
  if v_group_msg_id is null or v_res->>'content' <> '026 happy path group' then
    raise exception 'FAIL: unexpected Group mod_insert_chat_message result: %', v_res;
  end if;
  v_log := v_log || ' | happy-group PASS';

  -- -------------------------------------------------------------------
  -- Preserved SELECT & peer_group_message_reports INSERT as authenticated participant/member
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_found_count
  from public.chat_messages
  where id = v_dm_msg_id;
  if v_found_count <> 1 then
    raise exception 'FAIL: authenticated thread participant could not SELECT DM row %', v_dm_msg_id;
  end if;
  v_log := v_log || ' | select-dm PASS';

  select count(*) into v_found_count
  from public.peer_group_messages
  where id = v_group_msg_id;
  if v_found_count <> 1 then
    raise exception 'FAIL: authenticated approved group member could not SELECT group row %', v_group_msg_id;
  end if;
  v_log := v_log || ' | select-group PASS';

  insert into public.peer_group_message_reports (message_id, reporter_id, reason)
  values (v_group_msg_id, v_student, '026 preserved group report check');
  v_log := v_log || ' | group-report PASS';

  -- -------------------------------------------------------------------
  -- Preserved chat_reports INSERT as authenticated thread participant (v_mentor)
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_mentor::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  insert into public.chat_reports (message_id, reporter_id, reason)
  values (v_dm_msg_id, v_mentor, '026 preserved DM report check');
  v_log := v_log || ' | chat-report PASS';

  -- -------------------------------------------------------------------
  -- Preserved admin DELETE on peer_group_messages
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_admin_user::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  delete from public.peer_group_messages where id = v_group_msg_id;
  get diagnostics v_deleted = row_count;
  if v_deleted <> 1 then
    raise exception 'FAIL: authenticated admin could not DELETE peer_group_messages row % (deleted=%)', v_group_msg_id, v_deleted;
  end if;
  v_log := v_log || ' | admin-delete-group PASS';

  raise exception '026 PASS (all writes rolled back)%', v_log;
end;
$test$;
