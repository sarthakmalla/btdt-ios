-- CI & Staging Assertion Script: Trigger Guards, EXECUTE Grants, B-01 & Trusted Bypasses (F-01)
--
-- Usage (local/staging Postgres or CI):
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/ci/assert_trigger_guards.sql
--
-- Safety:
--   - Part A is strictly read-only metadata assertions (catalog queries only).
--   - Part B runs inside an explicit BEGIN ... ROLLBACK transaction with ephemeral
--     auth.users / profiles rows so zero state persists on pass or fail.
--   - NEVER run Part B against production.

-- =============================================================================
-- PART A: Catalog assertions (function definitions, triggers, EXECUTE grants)
-- =============================================================================
do $$
declare
  v_fn         record;
  v_def        text;
  v_clean      text;
  v_oid        oid;
  v_prosecdef  boolean;
  v_proconfig  text[];
  v_proacl     aclitem[];
  v_proowner   oid;
  v_pub_exec   boolean;
  v_tgenabled  "char";
  v_tgtype     smallint;
  v_tgfunc     text;
begin
  -- 0. Ensure Supabase roles exist before evaluating grants.
  if to_regrole('anon') is null
     or to_regrole('authenticated') is null
     or to_regrole('service_role') is null then
    raise exception 'ASSERT FAIL: expected Supabase roles (anon, authenticated, service_role) to exist';
  end if;

  -- 1. Verify all security-critical trigger guard functions via pg_get_functiondef(oid).
  for v_fn in
    select * from (values
      ('prevent_role_status_escalation',           'public.prevent_role_status_escalation()'),
      ('enforce_booking_integrity',                'public.enforce_booking_integrity()'),
      ('enforce_kit_task_immutability',            'public.enforce_kit_task_immutability()'),
      ('enforce_group_membership_update_integrity','public.enforce_group_membership_update_integrity()')
    ) as t(proname, regsig)
  loop
    v_oid := to_regprocedure(v_fn.regsig);
    if v_oid is null then
      raise exception 'ASSERT FAIL: function % does not exist', v_fn.regsig;
    end if;

    select p.prosecdef, p.proconfig, pg_get_functiondef(p.oid)
      into v_prosecdef, v_proconfig, v_def
    from pg_proc p
    where p.oid = v_oid;

    if not v_prosecdef then
      raise exception 'ASSERT FAIL: % must be SECURITY DEFINER', v_fn.regsig;
    end if;

    if not exists (
      select 1
      from unnest(coalesce(v_proconfig, array[]::text[])) cfg
      where lower(replace(cfg, '"', '')) = 'search_path=public'
    ) then
      raise exception 'ASSERT FAIL: % must pin SET search_path = public (proconfig=%)',
        v_fn.regsig, coalesce(v_proconfig::text, 'NULL');
    end if;

    -- Strip SQL comments before inspecting executable body.
    v_clean := regexp_replace(v_def, '/\*.*?\*/', '', 'g');
    v_clean := regexp_replace(v_clean, '--[^\r\n]*', '', 'g');

    if v_clean !~* '\yauth\.role\s*\(\s*\)' then
      raise exception 'ASSERT FAIL: % definition is missing auth.role()', v_fn.regsig;
    end if;

    if v_clean !~* '\ypg_trigger_depth\s*\(\s*\)' then
      raise exception 'ASSERT FAIL: % definition is missing pg_trigger_depth()', v_fn.regsig;
    end if;

    if v_clean ~* '\ycurrent_user\y' then
      raise exception 'ASSERT FAIL: % definition contains forbidden current_user check', v_fn.regsig;
    end if;

    raise notice 'ASSERT PASS: % definition verified (auth.role(), pg_trigger_depth(), no current_user, SECURITY DEFINER, search_path=public)', v_fn.regsig;
  end loop;

  -- 2. Verify all guard triggers exist on the right tables, call the right functions,
  --    fire BEFORE the required DML ops, and are enabled (tgenabled in ('O', 'A')).
  for v_fn in
    select * from (values
      ('profiles',          'trg_prevent_role_status_escalation',            'prevent_role_status_escalation',            (1 | 2 | 16)),
      ('bookings',          'trg_enforce_booking_integrity',                 'enforce_booking_integrity',                 (1 | 2 | 4 | 16)),
      ('kit_tasks',         'trg_enforce_kit_task_immutability',             'enforce_kit_task_immutability',             (1 | 2 | 16)),
      ('group_memberships', 'trg_enforce_group_membership_update_integrity', 'enforce_group_membership_update_integrity', (1 | 2 | 16))
    ) as t(tbl_name, tg_name, fn_name, req_mask)
  loop
    select t.tgenabled, t.tgtype, p.proname
      into v_tgenabled, v_tgtype, v_tgfunc
    from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
    join pg_proc p on p.oid = t.tgfoid
    where not t.tgisinternal
      and n.nspname = 'public'
      and c.relname = v_fn.tbl_name
      and t.tgname = v_fn.tg_name;

    if not found then
      raise exception 'ASSERT FAIL: trigger % on public.% does not exist', v_fn.tg_name, v_fn.tbl_name;
    end if;

    if v_tgenabled not in ('O', 'A') then
      raise exception 'ASSERT FAIL: trigger % on public.% is not enabled (tgenabled=%)',
        v_fn.tg_name, v_fn.tbl_name, v_tgenabled;
    end if;

    if v_tgfunc <> v_fn.fn_name then
      raise exception 'ASSERT FAIL: trigger % calls %, expected %',
        v_fn.tg_name, v_tgfunc, v_fn.fn_name;
    end if;

    if (v_tgtype & v_fn.req_mask) <> v_fn.req_mask then
      raise exception 'ASSERT FAIL: trigger % tgtype=% does not satisfy required bitmask=%',
        v_fn.tg_name, v_tgtype, v_fn.req_mask;
    end if;

    raise notice 'ASSERT PASS: trigger % on public.% exists and is enabled (tgenabled=%)',
      v_fn.tg_name, v_fn.tbl_name, v_tgenabled;
  end loop;

  -- 3. Verify trigger-only functions have EXECUTE revoked from PUBLIC, anon, authenticated.
  for v_fn in
    select * from (values
      ('public.prevent_role_status_escalation()'),
      ('public.enforce_booking_integrity()'),
      ('public.enforce_kit_task_immutability()'),
      ('public.enforce_group_membership_update_integrity()'),
      ('public.handle_new_user()'),
      ('public.sync_mentor_aura_from_reviews()')
    ) as t(regsig)
  loop
    v_oid := to_regprocedure(v_fn.regsig);
    if v_oid is null then
      raise exception 'ASSERT FAIL: trigger function % does not exist', v_fn.regsig;
    end if;

    select p.proacl, p.proowner into v_proacl, v_proowner
    from pg_proc p where p.oid = v_oid;

    select exists (
      select 1
      from aclexplode(coalesce(v_proacl, acldefault('f', v_proowner)))
      where grantee = 0 and privilege_type = 'EXECUTE'
    ) into v_pub_exec;

    if v_pub_exec then
      raise exception 'ASSERT FAIL: PUBLIC still has EXECUTE on trigger function %', v_fn.regsig;
    end if;

    if has_function_privilege('anon', v_oid, 'EXECUTE') then
      raise exception 'ASSERT FAIL: anon still has EXECUTE on trigger function %', v_fn.regsig;
    end if;

    if has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'ASSERT FAIL: authenticated still has EXECUTE on trigger function %', v_fn.regsig;
    end if;

    raise notice 'ASSERT PASS: EXECUTE revoked from public/anon/authenticated on %', v_fn.regsig;
  end loop;

  -- 4. Verify RLS helper functions have EXECUTE revoked from PUBLIC/anon
  --    and granted to authenticated and service_role.
  for v_fn in
    select * from (values
      ('public.is_admin()'),
      ('public.is_approved_group_member(uuid)')
    ) as t(regsig)
  loop
    v_oid := to_regprocedure(v_fn.regsig);
    if v_oid is null then
      raise exception 'ASSERT FAIL: helper function % does not exist', v_fn.regsig;
    end if;

    select p.proacl, p.proowner into v_proacl, v_proowner
    from pg_proc p where p.oid = v_oid;

    select exists (
      select 1
      from aclexplode(coalesce(v_proacl, acldefault('f', v_proowner)))
      where grantee = 0 and privilege_type = 'EXECUTE'
    ) into v_pub_exec;

    if v_pub_exec then
      raise exception 'ASSERT FAIL: PUBLIC still has EXECUTE on helper function %', v_fn.regsig;
    end if;

    if has_function_privilege('anon', v_oid, 'EXECUTE') then
      raise exception 'ASSERT FAIL: anon still has EXECUTE on helper function %', v_fn.regsig;
    end if;

    if not has_function_privilege('authenticated', v_oid, 'EXECUTE') then
      raise exception 'ASSERT FAIL: authenticated lacks EXECUTE on helper function %', v_fn.regsig;
    end if;

    if not has_function_privilege('service_role', v_oid, 'EXECUTE') then
      raise exception 'ASSERT FAIL: service_role lacks EXECUTE on helper function %', v_fn.regsig;
    end if;

    raise notice 'ASSERT PASS: helper EXECUTE grants verified on %', v_fn.regsig;
  end loop;
end;
$$;

-- =============================================================================
-- PART B: Behavioral tests (B-01 + Task 4 trusted bypasses; local/staging only)
-- Wrapped in BEGIN ... ROLLBACK so zero test rows persist.
-- =============================================================================
begin;

do $$
declare
  v_student    uuid := gen_random_uuid();
  v_mentor     uuid := gen_random_uuid();
  v_booking_id uuid;
  v_blocked    boolean;
  v_err        text;
  v_role       text;
  v_status     text;
  v_verified   boolean;
  v_aura       integer;
  v_price      integer;
begin
  -- Setup two ephemeral users inside this rolled-back transaction.
  insert into auth.users (id, aud, role, email)
  values
    (v_student, 'authenticated', 'authenticated', 'ci-student-' || v_student::text || '@example.test'),
    (v_mentor,  'authenticated', 'authenticated', 'ci-mentor-'  || v_mentor::text  || '@example.test');

  insert into public.profiles (id, email, full_name, role, status, edu_verified, aura)
  values
    (v_student, 'ci-student-' || v_student::text || '@example.test', 'CI Student', 'student', 'pending', false, 0),
    (v_mentor,  'ci-mentor-'  || v_mentor::text  || '@example.test',  'CI Mentor',  'mentor',  'approved', false, 0)
  on conflict (id) do update
    set role = excluded.role,
        status = excluded.status,
        edu_verified = excluded.edu_verified,
        aura = excluded.aura;

  -- ---------------------------------------------------------------------------
  -- B-01: Authenticated student PATCH {role:admin, status:approved,
  --       edu_verified:true, aura:100} MUST raise exception and leave row unchanged.
  -- ---------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_student::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);

  v_blocked := false;
  v_err := null;
  set local role authenticated;
  begin
    update public.profiles
       set role = 'admin',
           status = 'approved',
           edu_verified = true,
           aura = 100
     where id = v_student;
  exception when others then
    v_blocked := true;
    v_err := sqlerrm;
  end;
  reset role;

  if not v_blocked then
    raise exception 'B-01 FAIL: authenticated student privilege escalation succeeded';
  end if;

  select role, status, edu_verified, aura
    into v_role, v_status, v_verified, v_aura
  from public.profiles
  where id = v_student;

  if v_role <> 'student' or v_status <> 'pending' or v_verified <> false or v_aura <> 0 then
    raise exception 'B-01 FAIL: profile row mutated after rejected update (role=%, status=%, edu_verified=%, aura=%)',
      v_role, v_status, v_verified, v_aura;
  end if;

  raise notice 'B-01 PASS: student escalation blocked (%) and row unchanged', v_err;

  -- ---------------------------------------------------------------------------
  -- Task 4a: Authenticated top-level booking price tampering MUST be blocked.
  -- ---------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_student::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);

  v_blocked := false;
  v_err := null;
  set local role authenticated;
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
    values (v_student, v_mentor, '1-on-1 Video Call', 99, 'confirmed', 'CI tamper', 'test');
  exception when others then
    v_blocked := true;
    v_err := sqlerrm;
  end;
  reset role;

  if not v_blocked then
    raise exception 'TASK 4a FAIL: authenticated top-level booking with price_eur=99 succeeded';
  end if;

  raise notice 'TASK 4a PASS: authenticated top-level booking tamper blocked (%)', v_err;

  -- ---------------------------------------------------------------------------
  -- Task 4b: Trusted service_role bypass MUST be allowed on profiles & bookings.
  -- ---------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', 'service_role', true);
  perform set_config('request.jwt.claims',
    json_build_object('role', 'service_role')::text, true);

  set local role service_role;
  update public.profiles
     set status = 'approved',
         edu_email = 'ci-' || v_student::text || '@example.edu',
         edu_verified = true,
         aura = 42
   where id = v_student;

  insert into public.bookings (student_id, mentor_id, tier, price_eur, status, slot_label, notes)
  values (v_student, v_mentor, '1-on-1 Video Call', 50, 'confirmed', 'CI service_role', 'test')
  returning id into v_booking_id;
  reset role;

  select status, edu_verified, aura
    into v_status, v_verified, v_aura
  from public.profiles
  where id = v_student;

  if v_status <> 'approved' or v_verified <> true or v_aura <> 42 then
    raise exception 'TASK 4b FAIL: service_role profile update did not apply (status=%, edu_verified=%, aura=%)',
      v_status, v_verified, v_aura;
  end if;

  select price_eur, status
    into v_price, v_status
  from public.bookings
  where id = v_booking_id;

  if v_price <> 50 or v_status <> 'confirmed' then
    raise exception 'TASK 4b FAIL: service_role booking insert did not preserve price/status (price=%, status=%)',
      v_price, v_status;
  end if;

  raise notice 'TASK 4b PASS: service_role profile update and booking insert allowed';
end;
$$;

rollback;
