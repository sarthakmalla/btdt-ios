-- B-11 Test Suite: Migration 031 atomic EDU OTP RPCs & ACLs (local/staging ONLY)
-- Run inside a transaction against a local/staging DB after applying Migration 031:
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/031_edu_otp_atomic_test.sql
--
-- Note: SQL single-session tests verify ACLs, guards, rate limits, uniqueness pre-check,
-- and attempt caps (<=5). Run the commented concurrent psql snippet at the bottom to
-- stress-test 100 parallel guesses and parallel sends across real DB connections.

begin;

-- 1. Verify function EXECUTE ACLs (service_role only; public/anon/authenticated denied)
do $$
declare
  v_fn text;
begin
  foreach v_fn in array array[
    'public.timing_safe_equal_hex(text, text)',
    'public.issue_edu_otp_code(uuid, text, text, timestamptz)',
    'public.consume_otp_attempt(uuid, text, text)'
  ] loop
    if has_function_privilege('anon', v_fn, 'execute') then
      raise exception 'B-11 FAIL: anon must NOT execute %', v_fn;
    end if;
    if has_function_privilege('authenticated', v_fn, 'execute') then
      raise exception 'B-11 FAIL: authenticated must NOT execute %', v_fn;
    end if;
    if not has_function_privilege('service_role', v_fn, 'execute') then
      raise exception 'B-11 FAIL: service_role MUST execute %', v_fn;
    end if;
  end loop;
  raise notice 'B-11 PASS: ACL checks passed for OTP RPCs';
end;
$$;

-- 2. Verify defense-in-depth auth.role() guard rejects non-service_role JWT claims
do $$
begin
  perform set_config('request.jwt.claims', '{"role":"authenticated"}', true);
  begin
    perform public.issue_edu_otp_code(
      gen_random_uuid(), 'a@tum.de', repeat('a', 64), now() + interval '10 minutes'
    );
    raise exception 'B-11 FAIL: issue_edu_otp_code allowed authenticated JWT role';
  exception when insufficient_privilege then
    null;
  end;

  begin
    perform public.consume_otp_attempt(gen_random_uuid(), 'a@tum.de', repeat('a', 64));
    raise exception 'B-11 FAIL: consume_otp_attempt allowed authenticated JWT role';
  exception when insufficient_privilege then
    null;
  end;
  raise notice 'B-11 PASS: auth.role() defense-in-depth guard passed';
end;
$$;

-- 3. Functional B-11 checks under service_role
do $$
declare
  v_u1    uuid;
  v_u2    uuid;
  v_u3    uuid;
  v_u4    uuid;
  v_email text := 'b11-' || substr(md5(gen_random_uuid()::text), 1, 8) || '@tum.de';
  v_good  text := repeat('1', 64);
  v_bad   text := repeat('2', 64);
  v_res   jsonb;
  v_att   smallint;
  v_i     integer;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  -- Create isolated synthetic auth.users + profiles only for rollback-safe test
  v_u1 := gen_random_uuid();
  v_u2 := gen_random_uuid();
  v_u3 := gen_random_uuid();
  v_u4 := gen_random_uuid();

  insert into auth.users (id, email) values
    (v_u1, v_u1 || '@local.test'),
    (v_u2, v_u2 || '@local.test'),
    (v_u3, v_u3 || '@local.test'),
    (v_u4, v_u4 || '@local.test');

  -- 3a. Issue succeeds once, immediate second call hits 60s cooldown
  v_res := public.issue_edu_otp_code(v_u1, v_email, v_good, now() + interval '10 minutes');
  if (v_res->>'ok')::boolean is not true then
    raise exception 'B-11 FAIL: expected initial issue ok=true, got %', v_res;
  end if;

  v_res := public.issue_edu_otp_code(v_u1, v_email, v_bad, now() + interval '10 minutes');
  if (v_res->>'status') <> 'cooldown' then
    raise exception 'B-11 FAIL: expected cooldown on immediate resend, got %', v_res;
  end if;

  -- 3b. Sybil burst: 3/hr per recipient edu_email across distinct users
  v_res := public.issue_edu_otp_code(v_u2, v_email, v_good, now() + interval '10 minutes');
  if (v_res->>'ok')::boolean is not true then
    raise exception 'B-11 FAIL: expected u2 issue ok=true, got %', v_res;
  end if;

  v_res := public.issue_edu_otp_code(v_u3, v_email, v_good, now() + interval '10 minutes');
  if (v_res->>'ok')::boolean is not true then
    raise exception 'B-11 FAIL: expected u3 issue ok=true, got %', v_res;
  end if;

  v_res := public.issue_edu_otp_code(v_u4, v_email, v_good, now() + interval '10 minutes');
  if (v_res->>'status') <> 'email_rate_limit' then
    raise exception 'B-11 FAIL: expected email_rate_limit for 4th user on same email, got %', v_res;
  end if;

  -- 3c. Verified-email uniqueness pre-check does NOT consume v_u1's active OTP
  insert into public.profiles (id, email, role, status, edu_verified, edu_email)
  values (v_u2, v_u2 || '@local.test', 'student', 'approved', true, v_email)
  on conflict (id) do update set edu_verified = true, edu_email = v_email;

  v_res := public.consume_otp_attempt(v_u1, v_email, v_good);
  if (v_res->>'status') <> 'email_already_verified' then
    raise exception 'B-11 FAIL: expected email_already_verified, got %', v_res;
  end if;

  select attempts into v_att
  from public.edu_otp_codes
  where user_id = v_u1 and edu_email = v_email and consumed_at is null;
  if v_att is distinct from 0 then
    raise exception 'B-11 FAIL: active OTP was mutated on uniqueness conflict (attempts=%)', v_att;
  end if;

  -- Release email from v_u2 and verify attempt cap <= 5
  update public.profiles set edu_verified = false, edu_email = '' where id = v_u2;

  for v_i in 1..10 loop
    v_res := public.consume_otp_attempt(v_u1, v_email, v_bad);
  end loop;

  select attempts into v_att
  from public.edu_otp_codes
  where user_id = v_u1 and edu_email = v_email;
  if v_att <> 5 then
    raise exception 'B-11 FAIL: expected attempts=5 after 10 bad guesses, got %', v_att;
  end if;

  -- Right code MUST fail once exhausted
  v_res := public.consume_otp_attempt(v_u1, v_email, v_good);
  if (v_res->>'status') <> 'too_many_attempts' then
    raise exception 'B-11 FAIL: expected too_many_attempts after exhaustion, got %', v_res;
  end if;

  -- 3d. Constant-time helper rejects malformed hex
  if public.timing_safe_equal_hex(repeat('G', 64), repeat('G', 64)) then
    raise exception 'B-11 FAIL: timing_safe_equal_hex accepted non-hex';
  end if;
  if not public.timing_safe_equal_hex(v_good, v_good) then
    raise exception 'B-11 FAIL: timing_safe_equal_hex rejected equal valid hashes';
  end if;

  raise notice 'B-11 PASS: issue_edu_otp_code, sybil limit, uniqueness pre-check, attempt cap (<=5), and digest compare passed';
end;
$$;

rollback;

-- Real parallel concurrency stress test (run manually on local/staging DB via shell):
-- 100 parallel guesses:
--   seq 1 100 | xargs -P 20 -I{} psql "$DATABASE_URL" -Atc \
--     "SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true); SELECT public.consume_otp_attempt('<USER_UUID>','<EMAIL>',repeat('2',64));"
--   Assert: SELECT attempts FROM public.edu_otp_codes WHERE user_id = '<USER_UUID>' AND edu_email = '<EMAIL>';  -- MUST be 5
-- Parallel sends (20 concurrent calls for same user+email):
--   Assert: SELECT count(*) FROM public.edu_otp_codes WHERE user_id = '<USER_UUID>' AND edu_email = '<EMAIL>' AND consumed_at IS NULL;  -- MUST be 1
