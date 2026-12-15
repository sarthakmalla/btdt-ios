-- Migration 027: mod_create_booking RPC ACL, happy-path, overlap, self-booking, and guard tests.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
-- Section 0 is read-only; Section 1 auto-selects an approved mentor and another approved profile,
-- runs all negative + happy-path assertions, and rolls back ALL writes via the final RAISE EXCEPTION.

-- =====================================================================
-- 0. Read-only: verify RPC definition, EXECUTE ACLs, and Phase E1 direct INSERT still active
-- =====================================================================
select
  p.proname,
  pg_get_function_identity_arguments(p.oid) as args,
  pg_get_function_result(p.oid) as returns,
  p.prosecdef as security_definer,
  p.proconfig as config,
  has_function_privilege('public', p.oid, 'EXECUTE') as public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') as service_role_exec
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname = 'mod_create_booking';
-- Expected:
--   returns = bookings, security_definer = true, config = {search_path=public}
--   public_exec = false, anon_exec = false, authenticated_exec = false, service_role_exec = true

select indexname, tablename
from pg_indexes
where schemaname = 'public'
  and indexname = 'idx_bookings_student_created';
-- Expected: 1 row (idx_bookings_student_created on bookings)

-- Confirm Phase E1 did NOT revoke direct INSERT on public.bookings (deferred to E2)
select
  has_table_privilege('authenticated', 'public.bookings', 'INSERT') as authenticated_bookings_insert;
-- Expected: true

select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'bookings'
  and cmd = 'INSERT'
order by policyname;
-- Expected: "Students can create bookings" for {authenticated}

-- =====================================================================
-- 1. End-to-End ACL, Happy Path, Overlap, Self-Booking & Guard Suite (rolled back)
-- =====================================================================
do $test$
declare
  v_mentor         uuid;
  v_student        uuid;
  v_booking        public.bookings;
  v_slot_1         timestamptz := now() + interval '7 days';
  v_slot_busy      timestamptz := now() + interval '8 days';
  v_slot_direct    timestamptz := now() + interval '9 days';
  v_slot_pickup    timestamptz := now() + interval '10 days';
  v_existing_count integer;
  v_i              integer;
  v_log            text := '';
begin
  perform set_config('request.jwt.claims', '', true);

  -- Pick 1 approved mentor and 1 distinct approved caller profile
  select id
    into v_mentor
  from public.profiles
  where role = 'mentor'
    and status = 'approved'
  order by created_at asc
  limit 1;

  select id
    into v_student
  from public.profiles
  where status = 'approved'
    and id <> v_mentor
  order by case when role = 'student' then 0 else 1 end, created_at asc
  limit 1;

  if v_mentor is null or v_student is null then
    raise exception 'PRECONDITION: need at least 1 approved mentor and 1 other approved profile in public.profiles on staging';
  end if;

  -- Ensure mentor has all service toggles enabled for baseline tests (rolled back at end)
  update public.profiles
  set accept_async = true, accept_calls = true, accept_pickup = true
  where id = v_mentor;

  select count(*)
    into v_existing_count
  from public.bookings
  where student_id = v_student
    and created_at >= now() - interval '1 hour';

  if v_existing_count >= 7 then
    raise exception 'PRECONDITION: selected student already has % bookings in the last hour (need < 7 to run suite)', v_existing_count;
  end if;

  -- -------------------------------------------------------------------
  -- 1a. authenticated calling mod_create_booking -> permission denied (42501)
  -- -------------------------------------------------------------------
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, '1-on-1 Video Call', v_slot_1, 'Test slot', 'Test notes', 0
    );
    raise exception 'FAIL: authenticated role was allowed to execute mod_create_booking';
  exception when insufficient_privilege then
    v_log := v_log || ' | authenticated-denied PASS';
  end;

  -- 1b. anon calling mod_create_booking -> permission denied (42501)
  reset role;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, '1-on-1 Video Call', v_slot_1, 'Test slot', 'Test notes', 0
    );
    raise exception 'FAIL: anon role was allowed to execute mod_create_booking';
  exception when insufficient_privilege then
    v_log := v_log || ' | anon-denied PASS';
  end;

  -- 1c. service_role with empty JWT claims -> fail-closed body guard (42501)
  reset role;
  perform set_config('request.jwt.claims', '', true);
  set local role service_role;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, '1-on-1 Video Call', v_slot_1, 'Test slot', 'Test notes', 0
    );
    raise exception 'FAIL: empty auth.role() bypassed body guard';
  exception when insufficient_privilege then
    v_log := v_log || ' | empty-jwt-role-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- 2. Switch to service_role with valid service_role JWT claim
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  -- 2a. Happy path: timed 1-on-1 Video Call
  v_booking := public.mod_create_booking(
    v_student,
    v_mentor,
    '1-on-1 Video Call',
    v_slot_1,
    'Next week 14:00 CET',
    'Discussing university application',
    0
  );
  if v_booking.id is null
     or v_booking.student_id <> v_student
     or v_booking.mentor_id <> v_mentor
     or v_booking.status <> 'pending'
     or v_booking.price_eur <> 0
     or v_booking.completed_at is not null then
    raise exception 'FAIL: service_role timed booking returned unexpected row: %', to_jsonb(v_booking);
  end if;
  v_log := v_log || ' | service-role-timed-happy PASS';

  -- 2b. Happy path: Async Q&A with null scheduled_at
  v_booking := public.mod_create_booking(
    v_student,
    v_mentor,
    'Async Q&A',
    null,
    'Flexible',
    'Question about visa timeline',
    0
  );
  if v_booking.id is null or v_booking.status <> 'pending' or v_booking.price_eur <> 0 then
    raise exception 'FAIL: service_role async booking returned unexpected row: %', to_jsonb(v_booking);
  end if;
  v_log := v_log || ' | service-role-async-happy PASS';

  -- 2c. Overlap against existing active booking -> 23P01 (via trg_enforce_booking_integrity)
  begin
    perform public.mod_create_booking(
      v_student,
      v_mentor,
      '1-on-1 Video Call',
      v_slot_1 + interval '15 minutes',
      'Overlapping slot',
      'Should fail overlap',
      0
    );
    raise exception 'FAIL: overlapping booking was allowed';
  exception when exclusion_violation then
    v_log := v_log || ' | overlap-booking-denied PASS';
  end;

  -- 2d. Overlap against mentor_busy_slots -> 23P01
  reset role;
  perform set_config('request.jwt.claims', '', true);
  insert into public.mentor_busy_slots (mentor_id, start_at, end_at)
  values (v_mentor, v_slot_busy, v_slot_busy + interval '30 minutes');

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  begin
    perform public.mod_create_booking(
      v_student,
      v_mentor,
      '1-on-1 Video Call',
      v_slot_busy + interval '10 minutes',
      'Busy overlap',
      'Should fail busy slot overlap',
      0
    );
    raise exception 'FAIL: booking overlapping mentor_busy_slots was allowed';
  exception when exclusion_violation then
    v_log := v_log || ' | overlap-busy-slot-denied PASS';
  end;

  -- 2e. Self-booking -> rejected
  begin
    perform public.mod_create_booking(
      v_mentor,
      v_mentor,
      'Async Q&A',
      null,
      'Self',
      'Self booking attempt',
      0
    );
    raise exception 'FAIL: self-booking was allowed';
  exception when invalid_parameter_value or check_violation then
    v_log := v_log || ' | self-booking-denied PASS';
  end;

  -- 2f. Free Beta price_eur <> 0 -> rejected (positive and negative)
  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Paid', 'Non-zero price', 99999
    );
    raise exception 'FAIL: price_eur = 99999 was allowed';
  exception when invalid_parameter_value then
    v_log := v_log || ' | price-nonzero-denied PASS';
  end;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Neg', 'Negative price', -5
    );
    raise exception 'FAIL: price_eur = -5 was allowed';
  exception when invalid_parameter_value then
    v_log := v_log || ' | price-negative-denied PASS';
  end;

  -- 2g. Timed tier with null or past scheduled_at, and unsupported tier -> rejected
  begin
    perform public.mod_create_booking(
      v_student, v_mentor, '1-on-1 Video Call', null, 'No time', 'Missing scheduled_at', 0
    );
    raise exception 'FAIL: timed booking without scheduled_at was allowed';
  exception when invalid_parameter_value then
    v_log := v_log || ' | timed-null-schedule-denied PASS';
  end;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, '1-on-1 Video Call', now() - interval '1 hour', 'Past', 'Past time', 0
    );
    raise exception 'FAIL: timed booking in the past was allowed';
  exception when invalid_parameter_value then
    v_log := v_log || ' | timed-past-schedule-denied PASS';
  end;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'VIP Coaching', v_slot_direct, 'Bad tier', 'Unsupported', 0
    );
    raise exception 'FAIL: unsupported tier was allowed';
  exception when invalid_parameter_value then
    v_log := v_log || ' | bad-tier-denied PASS';
  end;

  -- 2h. Unapproved student & unapproved / non-mentor target -> 42501 (rolled back at end)
  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'pending' where id = v_student;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Pending student', 'Should fail', 0
    );
    raise exception 'FAIL: unapproved student was allowed to book';
  exception when insufficient_privilege then
    v_log := v_log || ' | unapproved-student-denied PASS';
  end;

  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'approved' where id = v_student;
  update public.profiles set status = 'pending' where id = v_mentor;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Pending mentor', 'Should fail', 0
    );
    raise exception 'FAIL: booking against pending mentor was allowed';
  exception when insufficient_privilege then
    v_log := v_log || ' | unapproved-mentor-denied PASS';
  end;

  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'approved', role = 'student' where id = v_mentor;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Non-mentor', 'Should fail', 0
    );
    raise exception 'FAIL: booking against non-mentor profile was allowed';
  exception when insufficient_privilege then
    v_log := v_log || ' | non-mentor-denied PASS';
  end;

  -- Restore mentor role for toggle, Phase E1 direct-insert, and rate-limit checks
  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles
  set role = 'mentor', status = 'approved', accept_async = true, accept_calls = true, accept_pickup = false
  where id = v_mentor;

  -- 2i. F-2: Mentor service toggle (accept_pickup = false) blocked on BOTH mod_create_booking AND direct INSERT
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Airport Concierge', v_slot_pickup, 'Pickup', 'Disabled toggle via RPC', 0
    );
    raise exception 'FAIL: disabled accept_pickup was allowed via mod_create_booking';
  exception when invalid_parameter_value then
    v_log := v_log || ' | toggle-rpc-denied PASS';
  end;

  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, scheduled_at, slot_label, notes)
    values (v_student, v_mentor, 'Airport Concierge', 0, 'pending', v_slot_pickup, 'Pickup', 'Disabled toggle via direct REST');
    raise exception 'FAIL: disabled accept_pickup was allowed via direct authenticated INSERT';
  exception when invalid_parameter_value then
    v_log := v_log || ' | toggle-direct-denied PASS';
  end;

  -- Restore accept_pickup = true for remaining checks
  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set accept_pickup = true where id = v_mentor;

  -- -------------------------------------------------------------------
  -- 3. Phase E1 backward compatibility: direct authenticated INSERT still works until E2
  -- -------------------------------------------------------------------
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, scheduled_at, slot_label, notes)
  values (v_student, v_mentor, '1-on-1 Video Call', 0, 'pending', v_slot_direct, 'E1 direct slot', 'E1 direct insert');
  v_log := v_log || ' | phase-e1-direct-insert PASS';

  -- -------------------------------------------------------------------
  -- 4. F-3: Atomic per-student hourly rate limit (10 bookings / hour -> 11th fails with P0429)
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  select count(*)
    into v_existing_count
  from public.bookings
  where student_id = v_student
    and created_at >= now() - interval '1 hour';

  for v_i in (v_existing_count + 1)..10 loop
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Rate slot ' || v_i, 'Rate test ' || v_i, 0
    );
  end loop;

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, 'Async Q&A', null, 'Rate slot 11', 'Should hit hourly cap', 0
    );
    raise exception 'FAIL: 11th booking in 1 hour bypassed rate limit';
  exception when sqlstate 'P0429' then
    v_log := v_log || ' | hourly-rate-limit PASS';
  end;

  raise exception '027 PASS (all writes rolled back)%', v_log;
end;
$test$;
