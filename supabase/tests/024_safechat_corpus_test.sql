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
  v_student   uuid := '<STUDENT_UUID>';
  v_mentor    uuid := '<MENTOR_UUID>';
  v_outsider  uuid := '<OUTSIDER_UUID>';
  v_admin     uuid := '<ADMIN_UUID>';
  v_thread    uuid := '<THREAD_UUID>';
  v_msg_id    uuid;
  v_rep_id    uuid;
  v_count     integer;
  v_log       text := '';
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  -- Booking notes > 1000 chars rejected by CHECK
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, slot_label, notes)
    values (v_student, v_mentor, 'Async Q&A', 0, 'Async Q&A', repeat('x', 1001));
    raise exception 'FAIL: oversized (>1000) booking notes bypassed CHECK';
  exception when check_violation then
    v_log := v_log || ' | booking-notes-len PASS';
  end;

  -- Booking slot_label > 1000 chars rejected by CHECK
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, slot_label, notes)
    values (v_student, v_mentor, 'Async Q&A', 0, repeat('y', 1001), 'TU Munich 2026 intake');
    raise exception 'FAIL: oversized (>1000) booking slot_label bypassed CHECK';
  exception when check_violation then
    v_log := v_log || ' | booking-slot-len PASS';
  end;

  -- Participant inserts message and reports it
  insert into public.chat_messages (thread_id, sender_id, text)
  values (v_thread, v_student, 'TU Munich 2026 intake — Room 2104')
  returning id into v_msg_id;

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
  begin
    insert into public.chat_reports (message_id, reporter_id, reason)
    values (v_msg_id, v_outsider, 'Cross-thread report attempt');
    raise exception 'FAIL: outsider inserted chat_report';
  exception when insufficient_privilege then
    v_log := v_log || ' | outsider-denied PASS';
  end;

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
