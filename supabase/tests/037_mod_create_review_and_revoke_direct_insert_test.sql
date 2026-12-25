-- Migration 037: Direct mentor_reviews INSERT revocation, mod_create_review guards,
-- and happy-path Bayesian Aura trigger update verification.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
--
-- FAIL -> PASS workflow on staging:
--   1. BEFORE applying Migration 037: run Section 1 -> expects FAIL on B-37a
--      ("FAIL: B-37a authenticated direct INSERT into public.mentor_reviews succeeded").
--   2. Apply docs/migrations/037_mod_create_review_and_revoke_direct_insert.sql on staging.
--   3. AFTER applying Migration 037: run Section 0 (catalog assertions) and Section 1 ->
--      expects "037 PASS (all writes rolled back) | ...".

-- =====================================================================
-- 0. Read-only: verify revoked INSERT privileges, dropped INSERT policy,
--    preserved SELECT / DELETE policies, mod_create_review ACLs, and
--    trg_sync_mentor_aura_from_reviews trigger
-- =====================================================================
select
  'mentor_reviews' as table_name,
  has_table_privilege('public', 'public.mentor_reviews', 'INSERT') as public_insert,
  has_table_privilege('anon', 'public.mentor_reviews', 'INSERT') as anon_insert,
  has_table_privilege('authenticated', 'public.mentor_reviews', 'INSERT') as authenticated_insert,
  has_table_privilege('service_role', 'public.mentor_reviews', 'INSERT') as service_role_insert,
  has_table_privilege('authenticated', 'public.mentor_reviews', 'SELECT') as authenticated_select,
  has_table_privilege('authenticated', 'public.mentor_reviews', 'UPDATE') as authenticated_update,
  has_table_privilege('authenticated', 'public.mentor_reviews', 'DELETE') as authenticated_delete;
-- Expected after Migration 037:
--   public_insert=false, anon_insert=false, authenticated_insert=false,
--   service_role_insert=true, authenticated_select=true, authenticated_update=false,
--   authenticated_delete=true (gated by "Admins can delete mentor reviews")

-- Confirm ZERO INSERT or ALL policies remain on public.mentor_reviews
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'mentor_reviews'
  and cmd in ('INSERT', 'ALL')
order by policyname;
-- Expected: 0 rows

-- Confirm SELECT and DELETE policies remain intact on public.mentor_reviews
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'mentor_reviews'
order by cmd, policyname;
-- Expected: 2 rows
--   mentor_reviews | Admins can delete mentor reviews          | DELETE
--   mentor_reviews | Authenticated users can read mentor reviews | SELECT

-- Confirm mod_create_review EXECUTE ACLs (service_role only)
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
  and p.proname = 'mod_create_review';
-- Expected:
--   mod_create_review: security_definer=true, public=false, anon=false, authenticated=false, service_role=true

-- Confirm trg_sync_mentor_aura_from_reviews trigger remains intact and enabled
select
  t.tgname,
  t.tgenabled,
  pg_get_triggerdef(t.oid) as trigger_def
from pg_trigger t
join pg_class c on c.oid = t.tgrelid
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname = 'mentor_reviews'
  and not t.tgisinternal
order by t.tgname;
-- Expected: trg_sync_mentor_aura_from_reviews | O | AFTER INSERT OR DELETE OR UPDATE ON public.mentor_reviews FOR EACH ROW EXECUTE FUNCTION sync_mentor_aura_from_reviews()

-- =====================================================================
-- 1. End-to-End B-37 (Direct INSERT Denied) + mod_create_review Guards +
--    Happy Path & Bayesian Aura Recomputation (all writes rolled back)
-- =====================================================================
do $test$
declare
  v_mentor            uuid;
  v_student           uuid;
  v_other_student     uuid;
  v_completed_booking uuid;
  v_pending_booking   uuid;
  v_prior_count       bigint;
  v_prior_sum         numeric;
  v_expected_aura     integer;
  v_actual_aura       integer;
  v_result            jsonb;
  v_log               text := '';
begin
  perform set_config('request.jwt.claims', '', true);

  -- Pick 1 approved mentor and 2 distinct approved students
  select id into v_mentor
  from public.profiles
  where role = 'mentor' and status = 'approved'
  order by created_at asc
  limit 1;

  select id into v_student
  from public.profiles
  where role = 'student' and status = 'approved' and id <> v_mentor
  order by created_at asc
  limit 1;

  select id into v_other_student
  from public.profiles
  where role = 'student' and status = 'approved' and id not in (v_mentor, v_student)
  order by created_at asc
  limit 1;

  if v_mentor is null or v_student is null then
    raise exception 'SKIP: need at least 1 approved mentor and 1 approved student in staging DB';
  end if;

  -- Record mentor's prior review stats for exact Bayesian Aura verification
  select count(*), coalesce(sum(rating)::numeric, 0)
    into v_prior_count, v_prior_sum
  from public.mentor_reviews
  where mentor_id = v_mentor;

  -- Seed a completed booking (completed_at in the past) and a pending booking (rolled back at end)
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, completed_at, slot_label, notes)
  values (v_student, v_mentor, 'Async Q&A', 0, 'completed', now() - interval '1 hour', 'Done', 'Test completed')
  returning id into v_completed_booking;

  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, completed_at, slot_label, notes)
  values (v_student, v_mentor, 'Async Q&A', 0, 'pending', null, 'Pending', 'Test pending')
  returning id into v_pending_booking;

  -- B-37a: Direct authenticated INSERT into public.mentor_reviews MUST fail with 42501
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text,
    true
  );
  execute 'set local role authenticated';
  begin
    insert into public.mentor_reviews (booking_id, student_id, mentor_id, rating, comment)
    values (v_completed_booking, v_student, v_mentor, 10, 'Bypass attempt +49 176 12345678');
    raise exception 'FAIL: B-37a authenticated direct INSERT into public.mentor_reviews succeeded';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-37a direct authenticated INSERT denied (42501); ';
  end;

  -- B-37b: authenticated cannot execute mod_create_review
  begin
    perform public.mod_create_review(v_completed_booking, v_student, v_mentor, 10::smallint, 'Direct RPC attempt');
    raise exception 'FAIL: B-37b authenticated EXECUTE on mod_create_review succeeded';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-37b authenticated EXECUTE denied (42501); ';
  end;
  execute 'reset role';

  -- B-37c: anon direct INSERT into public.mentor_reviews MUST fail with 42501
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  execute 'set local role anon';
  begin
    insert into public.mentor_reviews (booking_id, student_id, mentor_id, rating, comment)
    values (v_completed_booking, v_student, v_mentor, 10, 'Anon bypass');
    raise exception 'FAIL: B-37c anon direct INSERT into public.mentor_reviews succeeded';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-37c anon direct INSERT denied (42501); ';
  end;
  execute 'reset role';

  -- B-37d: mod_create_review without service_role JWT claim fails closed (42501)
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  begin
    perform public.mod_create_review(v_completed_booking, v_student, v_mentor, 10::smallint, 'No service_role JWT');
    raise exception 'FAIL: B-37d mod_create_review succeeded without service_role JWT';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-37d non-service_role JWT guard enforced (42501); ';
  end;

  -- Switch to service_role JWT for RPC guard & happy-path checks
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  -- B-37e: uncompleted booking rejected (42501)
  begin
    perform public.mod_create_review(v_pending_booking, v_student, v_mentor, 9::smallint, 'Too early');
    raise exception 'FAIL: B-37e pending booking was reviewed';
  exception
    when insufficient_privilege then
      v_log := v_log || 'B-37e pending booking rejected (42501); ';
  end;

  -- B-37f: wrong student rejected (42501)
  if v_other_student is not null then
    begin
      perform public.mod_create_review(v_completed_booking, v_other_student, v_mentor, 9::smallint, 'Wrong student');
      raise exception 'FAIL: B-37f other student reviewed booking';
    exception
      when insufficient_privilege then
        v_log := v_log || 'B-37f wrong student rejected (42501); ';
    end;
  end if;

  -- Happy path: clean review succeeds and updates mentor's Bayesian Aura
  v_result := public.mod_create_review(
    v_completed_booking,
    v_student,
    v_mentor,
    10::smallint,
    '  Super helpful mentor for TU Munich 2026 intake!  '
  );

  if (v_result->>'comment') <> 'Super helpful mentor for TU Munich 2026 intake!' then
    raise exception 'FAIL: comment not trimmed as expected: %', v_result;
  end if;
  if (v_result->'student'->>'id')::uuid <> v_student then
    raise exception 'FAIL: returned student summary mismatch: %', v_result;
  end if;

  v_expected_aura := least(
    100,
    greatest(
      0,
      round((((v_prior_sum + 10.0) + 22.5) / ((v_prior_count + 1)::numeric + 3.0)) * 10.0)::integer
    )
  );
  select aura into v_actual_aura from public.profiles where id = v_mentor;
  if v_actual_aura <> v_expected_aura then
    raise exception 'FAIL: Bayesian Aura mismatch (expected %, actual %)', v_expected_aura, v_actual_aura;
  end if;
  v_log := v_log || format('Happy path review + Bayesian Aura=%s verified; ', v_actual_aura);

  -- B-37g: duplicate review for same booking fails with 23505
  begin
    perform public.mod_create_review(v_completed_booking, v_student, v_mentor, 9::smallint, 'Duplicate');
    raise exception 'FAIL: B-37g duplicate review succeeded';
  exception
    when unique_violation then
      v_log := v_log || 'B-37g duplicate booking blocked (23505)';
  end;

  raise exception '037 PASS (all writes rolled back) | %', v_log using errcode = 'P0001';
exception
  when sqlstate 'P0001' then
    raise notice '%', sqlerrm;
end;
$test$;
