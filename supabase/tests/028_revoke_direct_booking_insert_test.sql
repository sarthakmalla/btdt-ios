-- Migration 028: Direct bookings INSERT revocation (B-25), happy-path mod_create_booking,
-- and preserved SELECT / UPDATE / RPC grants / trigger checks.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
--
-- FAIL -> PASS workflow on staging:
--   1. BEFORE applying Migration 028: run Section 1 -> expects FAIL on B-25a
--      ("FAIL: B-25a authenticated direct INSERT into public.bookings succeeded").
--   2. Apply docs/migrations/028_revoke_direct_booking_insert.sql on staging.
--   3. AFTER applying Migration 028: run Section 0 (catalog assertions) and Section 1 ->
--      expects "028 PASS (all writes rolled back) | ...".

-- =====================================================================
-- 0. Read-only: verify revoked INSERT privileges, dropped INSERT policy,
--    preserved SELECT / UPDATE privileges & policies, RPC grants, trigger,
--    and Realtime publication
-- =====================================================================
select
  'bookings' as table_name,
  has_table_privilege('public', 'public.bookings', 'INSERT') as public_insert,
  has_table_privilege('anon', 'public.bookings', 'INSERT') as anon_insert,
  has_table_privilege('authenticated', 'public.bookings', 'INSERT') as authenticated_insert,
  has_table_privilege('service_role', 'public.bookings', 'INSERT') as service_role_insert,
  has_table_privilege('authenticated', 'public.bookings', 'SELECT') as authenticated_select,
  has_table_privilege('authenticated', 'public.bookings', 'UPDATE') as authenticated_update,
  has_table_privilege('authenticated', 'public.bookings', 'DELETE') as authenticated_delete;
-- Expected after Migration 028:
--   public_insert=false, anon_insert=false, authenticated_insert=false,
--   service_role_insert=true, authenticated_select=true, authenticated_update=true,
--   authenticated_delete=false

-- Confirm ZERO INSERT or ALL policies remain on public.bookings
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'bookings'
  and cmd in ('INSERT', 'ALL')
order by policyname;
-- Expected: 0 rows

-- Confirm SELECT and UPDATE policies remain intact on public.bookings
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'bookings'
order by cmd, policyname;
-- Expected: 2 rows
--   bookings | Users see own bookings, admins see all       | SELECT
--   bookings | Participants or admins can update bookings   | UPDATE

-- Confirm create_booking and mod_create_booking EXECUTE ACLs remain intact
select
  p.proname,
  p.prosecdef as security_definer,
  has_function_privilege('public', p.oid, 'EXECUTE') as public_exec,
  has_function_privilege('anon', p.oid, 'EXECUTE') as anon_exec,
  has_function_privilege('authenticated', p.oid, 'EXECUTE') as authenticated_exec,
  has_function_privilege('service_role', p.oid, 'EXECUTE') as service_role_exec
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('create_booking', 'mod_create_booking')
order by p.proname;
-- Expected:
--   create_booking:     security_definer=false, public=false, anon=false, authenticated=true,  service_role=true
--   mod_create_booking: security_definer=true,  public=false, anon=false, authenticated=false, service_role=true

-- Confirm trg_enforce_booking_integrity trigger remains intact and enabled
select
  t.tgname,
  t.tgenabled,
  pg_get_triggerdef(t.oid) as trigger_def
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname = 'bookings'
  and not t.tgisinternal
order by t.tgname;
-- Expected: trg_enforce_booking_integrity | O | BEFORE INSERT OR UPDATE ON public.bookings FOR EACH ROW EXECUTE FUNCTION enforce_booking_integrity()

-- Confirm Realtime publication entry on bookings is intact (when Realtime is enabled)
select pubname, schemaname, tablename
from pg_publication_tables
where pubname = 'supabase_realtime'
  and schemaname = 'public'
  and tablename = 'bookings';

-- =====================================================================
-- 1. End-to-End B-25 (Direct INSERT Denied) + Happy Path & Preserved Features Suite (rolled back)
-- =====================================================================
do $test$
declare
  v_mentor         uuid;
  v_student        uuid;
  v_admin_user     uuid;
  v_booking        public.bookings;
  v_slot_happy     timestamptz := now() + interval '11 days';
  v_slot_rpc       timestamptz := now() + interval '12 days';
  v_existing_count integer;
  v_found_count    integer;
  v_status         text;
  v_log            text := '';
begin
  perform set_config('request.jwt.claims', '', true);

  -- Pick 1 approved mentor and 2 distinct other approved profiles (student + ephemeral admin)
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

  select id
    into v_admin_user
  from public.profiles
  where status = 'approved'
    and id not in (v_mentor, v_student)
  order by case when role = 'admin' then 0 else 1 end, created_at asc
  limit 1;

  if v_mentor is null or v_student is null or v_admin_user is null then
    raise exception 'PRECONDITION: need at least 1 approved mentor and 2 other approved profiles in public.profiles on staging';
  end if;

  -- Ephemeral fixture setup (rolled back by final RAISE EXCEPTION);
  -- skip no-op UPDATEs and guard edu_verified against legacy NOT VALID check constraint rows.
  update public.profiles
  set accept_async = true,
      accept_calls = true,
      accept_pickup = true,
      edu_verified = case when char_length(trim(coalesce(edu_email, ''))) = 0 then false else edu_verified end
  where id = v_mentor
    and not (accept_async and accept_calls and accept_pickup);

  update public.profiles
  set role = 'admin',
      edu_verified = case when char_length(trim(coalesce(edu_email, ''))) = 0 then false else edu_verified end
  where id = v_admin_user
    and role <> 'admin';

  select count(*)
    into v_existing_count
  from public.bookings
  where student_id = v_student
    and created_at >= now() - interval '1 hour';

  if v_existing_count >= 9 then
    raise exception 'PRECONDITION: selected student already has % bookings in the last hour (need < 9 to run suite)', v_existing_count;
  end if;

  -- -------------------------------------------------------------------
  -- B-25a: authenticated approved student direct INSERT into public.bookings -> denied (42501)
  -- -------------------------------------------------------------------
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
    values (v_student, v_mentor, 'Async Q&A', 0, 'pending', 'B-25a direct', 'B-25a direct insert attempt');
    raise exception 'FAIL: B-25a authenticated direct INSERT into public.bookings succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-25a-booking-auth-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- B-25b: authenticated calling SECURITY INVOKER create_booking(...) -> denied (42501)
  -- -------------------------------------------------------------------
  begin
    perform public.create_booking(
      v_mentor, '1-on-1 Video Call', v_slot_rpc, 'B-25b rpc', 'B-25b create_booking attempt', 0
    );
    raise exception 'FAIL: B-25b authenticated create_booking(...) succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-25b-create-booking-auth-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- B-25c: anon direct INSERT into public.bookings -> denied (42501)
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;

  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
    values (v_student, v_mentor, 'Async Q&A', 0, 'pending', 'B-25c anon', 'B-25c anon insert attempt');
    raise exception 'FAIL: B-25c anon direct INSERT into public.bookings succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-25c-booking-anon-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- B-25d: authenticated admin direct INSERT into public.bookings -> still denied (42501)
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_admin_user::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
    values (v_admin_user, v_mentor, 'Async Q&A', 0, 'pending', 'B-25d admin', 'B-25d admin insert attempt');
    raise exception 'FAIL: B-25d admin direct INSERT into public.bookings succeeded';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-25d-booking-admin-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- Happy Path: service_role calling mod_create_booking succeeds + overlap trigger still fires
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  v_booking := public.mod_create_booking(
    v_student, v_mentor, '1-on-1 Video Call', v_slot_happy, '028 happy slot', '028 happy notes', 0
  );
  if v_booking.id is null or v_booking.status <> 'pending' or v_booking.price_eur <> 0 then
    raise exception 'FAIL: unexpected mod_create_booking result: id=%, status=%, price=%',
      v_booking.id, v_booking.status, v_booking.price_eur;
  end if;
  v_log := v_log || ' | happy-mod-create-booking PASS';

  begin
    perform public.mod_create_booking(
      v_student, v_mentor, '1-on-1 Video Call', v_slot_happy, '028 overlap slot', 'Should collide', 0
    );
    raise exception 'FAIL: overlapping mod_create_booking succeeded (trigger missing?)';
  exception when exclusion_violation then
    v_log := v_log || ' | trigger-overlap-intact PASS';
  end;

  -- -------------------------------------------------------------------
  -- Preserved SELECT & UPDATE as authenticated participants + admin SELECT
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_found_count
  from public.bookings
  where id = v_booking.id;
  if v_found_count <> 1 then
    raise exception 'FAIL: authenticated student could not SELECT own booking %', v_booking.id;
  end if;
  v_log := v_log || ' | student-select PASS';

  -- Mentor confirms pending -> confirmed
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_mentor::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  update public.bookings
  set status = 'confirmed'
  where id = v_booking.id
  returning status into v_status;
  if v_status is distinct from 'confirmed' then
    raise exception 'FAIL: authenticated mentor could not confirm booking %', v_booking.id;
  end if;
  v_log := v_log || ' | mentor-confirm PASS';

  -- Student cancels confirmed -> cancelled
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  update public.bookings
  set status = 'cancelled'
  where id = v_booking.id
  returning status into v_status;
  if v_status is distinct from 'cancelled' then
    raise exception 'FAIL: authenticated student could not cancel booking %', v_booking.id;
  end if;
  v_log := v_log || ' | student-cancel PASS';

  -- Admin can SELECT the booking
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_admin_user::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  select count(*) into v_found_count
  from public.bookings
  where id = v_booking.id;
  if v_found_count <> 1 then
    raise exception 'FAIL: authenticated admin could not SELECT booking %', v_booking.id;
  end if;
  v_log := v_log || ' | admin-select PASS';

  raise exception '028 PASS (all writes rolled back)%', v_log;
end;
$test$;
