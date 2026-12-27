-- Migration 024: chat_reports RLS and booking text length verification suite.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run each section SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
-- Section 0 is read-only; Section 1 rolls back all writes via final RAISE EXCEPTION.
--
-- Replace placeholders in Section 1 before running on local/staging:
--   <STUDENT_UUID>    = approved student profiles.id (participant in <THREAD_UUID>)
--   <MENTOR_UUID>     = approved mentor profiles.id (participant in <THREAD_UUID>)
--   <OUTSIDER_UUID>   = another approved user profiles.id NOT in <THREAD_UUID>
--   <ADMIN_UUID>      = approved admin profiles.id
--   <THREAD_UUID>     = chat_threads.id between <STUDENT_UUID> and <MENTOR_UUID>

-- =====================================================================
-- 0. Read-only: verify chat_reports grants/policies & booking length CHECKs
-- =====================================================================
select grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public'
  and table_name = 'chat_reports'
order by grantee, privilege_type;

-- Assert chat_reports has strictly the 3 expected RLS policies
select policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'chat_reports'
order by policyname;

-- Assert booking text length CHECK constraints exist and are validated
select conname, convalidated, pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid = 'public.bookings'::regclass
  and conname in ('bookings_notes_len_chk', 'bookings_slot_label_len_chk')
order by conname;

-- =====================================================================
-- 1. End-to-End chat_reports RLS & Booking Length Guard Test (rolled back)
-- =====================================================================
do $test$
declare
  v_student   uuid := '00000000-0000-4000-8000-024000000001';
  v_mentor    uuid := '00000000-0000-4000-8000-024000000002';
  v_outsider  uuid := '00000000-0000-4000-8000-024000000003';
  v_admin     uuid := '00000000-0000-4000-8000-024000000004';
  v_thread    uuid;
  v_msg_id    uuid;
  v_rep_id    uuid;
  v_count     integer;
  v_blocked   boolean;
  v_log       text := '';
begin
  -- Seed ephemeral fixtures (rolled back by final RAISE EXCEPTION)
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  insert into auth.users (id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  values
    (v_student,  'authenticated', 'authenticated', 't024.student@example.test',  '{"full_name":"T024 Student"}'::jsonb,  now(), now()),
    (v_mentor,   'authenticated', 'authenticated', 't024.mentor@example.test',   '{"full_name":"T024 Mentor"}'::jsonb,   now(), now()),
    (v_outsider, 'authenticated', 'authenticated', 't024.outsider@example.test', '{"full_name":"T024 Outsider"}'::jsonb, now(), now()),
    (v_admin,    'authenticated', 'authenticated', 't024.admin@example.test',    '{"full_name":"T024 Admin"}'::jsonb,    now(), now())
  on conflict (id) do nothing;

  update public.profiles set role = 'student', status = 'approved' where id in (v_student, v_outsider);
  update public.profiles set role = 'mentor',  status = 'approved', edu_verified = true, edu_email = 't024.mentor@tum.de', accept_async = true where id = v_mentor;
  update public.profiles set role = 'admin',   status = 'approved' where id = v_admin;

  insert into public.chat_threads (student_id, mentor_id)
  values (v_student, v_mentor)
  returning id into v_thread;

  -- Booking notes > 1000 chars rejected by CHECK (tested via service_role since direct auth INSERT revoked in 028)
  v_blocked := false;
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, slot_label, notes)
    values (v_student, v_mentor, 'Async Q&A', 0, 'Async Q&A', repeat('x', 1001));
  exception when check_violation then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL: oversized (>1000) booking notes bypassed CHECK';
  end if;
  v_log := v_log || ' | booking-notes-len PASS';

  -- Booking slot_label > 1000 chars rejected by CHECK
  v_blocked := false;
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, slot_label, notes)
    values (v_student, v_mentor, 'Async Q&A', 0, repeat('y', 1001), 'TU Munich 2026 intake');
  exception when check_violation then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL: oversized (>1000) booking slot_label bypassed CHECK';
  end if;
  v_log := v_log || ' | booking-slot-len PASS';

  -- Seed message as service_role (direct auth INSERT revoked in 026), then test chat_reports RLS as authenticated
  insert into public.chat_messages (thread_id, sender_id, text)
  values (v_thread, v_student, 'TU Munich 2026 intake — Room 2104')
  returning id into v_msg_id;

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  insert into public.chat_reports (message_id, reporter_id, reason)
  values (v_msg_id, v_student, 'Reported for moderator review')
  returning id into v_rep_id;
  v_log := v_log || ' | participant-insert PASS';

  -- Non-admin cannot delete own report
  delete from public.chat_reports where id = v_rep_id;
  get diagnostics v_count = row_count;
  if v_count <> 0 then
    raise exception 'FAIL: non-admin deleted chat_report';
  end if;
  v_log := v_log || ' | nonadmin-delete-blocked PASS';

  -- Outsider cannot read or insert report on another thread's message
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_outsider::text, 'role', 'authenticated')::text, true);
  select count(*) into v_count from public.chat_reports where id = v_rep_id;
  if v_count <> 0 then
    raise exception 'FAIL: outsider read chat_report';
  end if;
  v_blocked := false;
  begin
    insert into public.chat_reports (message_id, reporter_id, reason)
    values (v_msg_id, v_outsider, 'Cross-thread report attempt');
  exception when insufficient_privilege then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL: outsider inserted chat_report';
  end if;
  v_log := v_log || ' | outsider-denied PASS';

  -- Admin can read and dismiss chat_report
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_admin::text, 'role', 'authenticated')::text, true);
  select count(*) into v_count from public.chat_reports where id = v_rep_id;
  if v_count <> 1 then
    raise exception 'FAIL: admin could not read chat_report';
  end if;
  delete from public.chat_reports where id = v_rep_id;
  get diagnostics v_count = row_count;
  if v_count <> 1 then
    raise exception 'FAIL: admin could not delete chat_report';
  end if;
  v_log := v_log || ' | admin-dismiss PASS';

  raise exception '024 PASS (all writes rolled back)%', v_log;
end;
$test$;
