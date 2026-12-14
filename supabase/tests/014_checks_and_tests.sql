-- Migration 015 (formerly 014): pre-checks and tests.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run each section SEPARATELY in a local/staging Supabase SQL Editor (select the
-- block, then Run). Nothing here persists: sections 0-1 are read-only, and every
-- test block ends with RAISE EXCEPTION, which rolls back all its changes.
-- The exception message IS the result.
--
-- Replace placeholders before running the tests:
--   <STUDENT_UUID>  = profiles.id of an existing non-admin user (the "student")
--   <MENTOR_UUID>   = profiles.id of a different existing non-admin user (the "mentor")

-- =====================================================================
-- 0. RUN FIRST (before migration 015): duplicate verified edu_emails.
--    Must return 0 rows, otherwise migration 015 aborts.
-- =====================================================================
select lower(edu_email) as edu_email_normalized,
       count(*)         as accounts,
       array_agg(id order by created_at) as profile_ids
from public.profiles
where edu_verified = true
group by lower(edu_email)
having count(*) > 1
order by accounts desc;

-- =====================================================================
-- 1. Optional, read-only: current grants and function ACLs (before/after).
-- =====================================================================
select grantee, privilege_type
from information_schema.role_table_grants
where table_schema = 'public' and table_name = 'mentor_busy_slots'
order by grantee, privilege_type;

select p.oid::regprocedure as function, p.prosecdef as security_definer, p.proacl as acl
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
order by 1;

-- =====================================================================
-- TEST (a): student inserts a booking with price_eur > 0  -> must FAIL
-- =====================================================================
do $$
declare
  v_student uuid := '<STUDENT_UUID>';
  v_mentor  uuid := '<MENTOR_UUID>';
  v_result  text;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
    values (v_student, v_mentor, '1-on-1 Video Call', 25, 'pending', 'TEST 014a', 'test');
    v_result := 'TEST (a) FAIL: insert with price_eur = 25 succeeded';
  exception when others then
    v_result := 'TEST (a) PASS: insert rejected -> ' || sqlerrm;
  end;

  raise exception '%', v_result;
end;
$$;

-- =====================================================================
-- TEST (b): illegal price change / status jumps -> must FAIL
-- =====================================================================
do $$
declare
  v_student uuid := '<STUDENT_UUID>';
  v_mentor  uuid := '<MENTOR_UUID>';
  v_id      uuid;
  v_rows    integer;
  v_result  text := '';
begin
  set local role authenticated;

  -- setup: student creates a legal EUR 0 pending booking
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  insert into public.bookings (student_id, mentor_id, tier, price_eur, slot_label, notes)
  values (v_student, v_mentor, 'Async Q&A', 0, 'TEST 014b', 'test')
  returning id into v_id;

  -- b1: student changes price
  begin
    update public.bookings set price_eur = 10 where id = v_id;
    get diagnostics v_rows = row_count;
    v_result := v_result || format(' | b1 FAIL: student price change succeeded (rows=%s)', v_rows);
  exception when others then
    v_result := v_result || ' | b1 PASS: ' || sqlerrm;
  end;

  -- b2: student jumps pending -> completed
  begin
    update public.bookings set status = 'completed' where id = v_id;
    get diagnostics v_rows = row_count;
    v_result := v_result || format(' | b2 FAIL: student pending->completed succeeded (rows=%s)', v_rows);
  exception when others then
    v_result := v_result || ' | b2 PASS: ' || sqlerrm;
  end;

  -- b3: mentor jumps pending -> completed
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_mentor::text, 'role', 'authenticated')::text, true);
  begin
    update public.bookings set status = 'completed' where id = v_id;
    get diagnostics v_rows = row_count;
    v_result := v_result || format(' | b3 FAIL: mentor pending->completed succeeded (rows=%s)', v_rows);
  exception when others then
    v_result := v_result || ' | b3 PASS: ' || sqlerrm;
  end;

  raise exception 'TEST (b)%', v_result;
end;
$$;

-- =====================================================================
-- TEST (c): normal flow -> must PASS
--   student creates EUR 0 pending, mentor confirms, student cancels
-- =====================================================================
do $$
declare
  v_student uuid := '<STUDENT_UUID>';
  v_mentor  uuid := '<MENTOR_UUID>';
  v_id      uuid;
  v_status  text;
  v_price   integer;
  v_step    text := 'insert';
begin
  set local role authenticated;

  begin
    perform set_config('request.jwt.claims',
      json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
    insert into public.bookings (student_id, mentor_id, tier, price_eur, slot_label, notes)
    values (v_student, v_mentor, '1-on-1 Video Call', 0, 'TEST 014c', 'test')
    returning id, status, price_eur into v_id, v_status, v_price;
    if v_status <> 'pending' or v_price <> 0 then
      raise exception 'unexpected row after insert: status=%, price=%', v_status, v_price;
    end if;

    v_step := 'mentor confirm';
    perform set_config('request.jwt.claims',
      json_build_object('sub', v_mentor::text, 'role', 'authenticated')::text, true);
    update public.bookings set status = 'confirmed' where id = v_id returning status into v_status;
    if v_status is distinct from 'confirmed' then
      raise exception 'mentor update affected no row (RLS?)';
    end if;

    v_step := 'student cancel';
    perform set_config('request.jwt.claims',
      json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
    update public.bookings set status = 'cancelled' where id = v_id returning status into v_status;
    if v_status is distinct from 'cancelled' then
      raise exception 'student update affected no row (RLS?)';
    end if;
  exception when others then
    raise exception 'TEST (c) FAIL at step "%": %', v_step, sqlerrm;
  end;

  raise exception 'TEST (c) PASS: pending -> confirmed -> cancelled (rolled back, booking %)', v_id;
end;
$$;
