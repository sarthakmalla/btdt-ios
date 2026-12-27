-- Automated B-Matrix CI Negative + Happy-Path Verification Suite (B-01..B-18 DB/RLS/RPC layer)
-- Safe for ephemeral local / CI / disposable staging DBs ONLY (never production).
-- Wrapped in BEGIN ... ROLLBACK so zero synthetic fixtures persist.
-- NOTE: Every negative check uses the `v_blocked := false; begin ... exception ... v_blocked := true; end; if not v_blocked then raise exception ...`
-- pattern so no FAIL sentinel can ever be swallowed by a local exception handler.

begin;

do $$
declare
  v_student         uuid := '00000000-0000-4000-8000-b00000000001';
  v_student2        uuid := '00000000-0000-4000-8000-b00000000002';
  v_mentor          uuid := '00000000-0000-4000-8000-b00000000003';
  v_pending_mentor  uuid := '00000000-0000-4000-8000-b00000000004';
  v_rejected_user   uuid := '00000000-0000-4000-8000-b00000000005';
  v_admin           uuid := '00000000-0000-4000-8000-b00000000006';

  v_project_host    text;
  v_thread_id       uuid;
  v_group_a         uuid;
  v_group_b         uuid;
  v_kit_task_id     uuid;
  v_gm_id           uuid;
  v_booking         public.bookings;
  v_slot_time       timestamptz := now() + interval '2 days';
  v_msg_json        jsonb;
  v_rec_json        jsonb;
  v_rec_consumed    timestamptz;
  v_count           integer;
  v_role            text;
  v_status          text;
  v_edu_verified    boolean;
  v_aura            integer;
  v_kit_owner       uuid;
  v_gm_group        uuid;
  v_gm_status       text;
  v_blocked         boolean;
begin
  -- Refuse to run on anything resembling production
  if current_database() ilike '%prod%' then
    raise exception 'ABORT: Refusing to run b_matrix_ci.sql on database "%"', current_database();
  end if;

  -- Resolve enforced storage host dynamically from schema CHECK constraint
  select replace(
           substring(pg_get_constraintdef(c.oid) from 'https://[A-Za-z0-9._\\-]+'),
           '\',
           ''
         )
    into v_project_host
  from pg_constraint c
  where c.conrelid = 'public.profiles'::regclass
    and c.conname like '%student_id_url%'
  limit 1;
  if v_project_host is null then
    raise exception 'FAIL: Could not resolve storage project host from profiles CHECK constraint';
  end if;

  -- Seed ephemeral auth.users + profiles inside this rolled-back transaction
  insert into auth.users (id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  values
    (v_student,        'authenticated', 'authenticated', 'bmat.student@example.test',        '{"full_name":"BMat Student"}'::jsonb,        now(), now()),
    (v_student2,       'authenticated', 'authenticated', 'bmat.student2@example.test',       '{"full_name":"BMat Student2"}'::jsonb,       now(), now()),
    (v_mentor,         'authenticated', 'authenticated', 'bmat.mentor@example.test',         '{"full_name":"BMat Mentor"}'::jsonb,         now(), now()),
    (v_pending_mentor, 'authenticated', 'authenticated', 'bmat.pending.mentor@example.test', '{"full_name":"BMat Pending Mentor"}'::jsonb, now(), now()),
    (v_rejected_user,  'authenticated', 'authenticated', 'bmat.rejected@example.test',       '{"full_name":"BMat Rejected"}'::jsonb,       now(), now()),
    (v_admin,          'authenticated', 'authenticated', 'bmat.admin@example.test',          '{"full_name":"BMat Admin"}'::jsonb,          now(), now())
  on conflict (id) do nothing;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  update public.profiles
     set role = 'student', status = 'approved', edu_verified = false, aura = 0
   where id in (v_student, v_student2);

  update public.profiles
     set role = 'mentor', status = 'approved', edu_verified = true, edu_email = 'bmat.mentor@tum.de',
         accept_async = true, accept_calls = true, accept_pickup = true
   where id = v_mentor;

  update public.profiles
     set role = 'mentor', status = 'pending', edu_verified = false,
         accept_async = true, accept_calls = true, accept_pickup = true
   where id = v_pending_mentor;

  update public.profiles
     set role = 'student', status = 'rejected', edu_verified = false
   where id = v_rejected_user;

  update public.profiles
     set role = 'admin', status = 'approved'
   where id = v_admin;

  -- Create baseline fixtures
  insert into public.peer_groups (name, university, home_country)
  values ('BMat Group A', 'TU Munich', 'India')
  returning id into v_group_a;

  insert into public.peer_groups (name, university, home_country)
  values ('BMat Group B', 'RWTH Aachen', 'India')
  returning id into v_group_b;

  insert into public.chat_threads (student_id, mentor_id)
  values (v_student, v_mentor)
  returning id into v_thread_id;

  insert into public.kit_tasks (user_id, mentor_id, phase, title)
  values (v_student, v_mentor, 'Pre-Arrival', 'Open blocked account')
  returning id into v_kit_task_id;

  insert into public.group_memberships (group_id, user_id, status, reviewed_by)
  values (v_group_a, v_student, 'rejected', v_admin)
  returning id into v_gm_id;

  -- =========================================================================
  -- B-01: Student PATCH own profile role/status/edu_verified/aura MUST FAIL
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    update public.profiles
       set role = 'admin', status = 'approved', aura = 100
     where id = v_student;
  exception
    when insufficient_privilege or raise_exception then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-01 FAIL: student privilege escalation UPDATE succeeded';
  end if;

  v_blocked := false;
  begin
    update public.profiles
       set edu_verified = true
     where id = v_student;
  exception
    when insufficient_privilege or raise_exception or check_violation then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-01 FAIL: student edu_verified escalation UPDATE succeeded';
  end if;

  select role, status, edu_verified, aura
    into v_role, v_status, v_edu_verified, v_aura
  from public.profiles where id = v_student;
  if v_role <> 'student' or v_status <> 'approved' or v_edu_verified <> false or v_aura <> 0 then
    raise exception 'B-01 FAIL: student profile mutated after blocked update';
  end if;
  raise notice 'B-01 PASS';

  -- =========================================================================
  -- B-02 & B-18: Direct booking INSERT revoked; non-zero price_eur rejected
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status)
    values (v_student, v_mentor, 'Async Q&A', 99999, 'completed');
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-02 FAIL: authenticated direct INSERT into bookings succeeded';
  end if;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  v_blocked := false;
  begin
    perform public.mod_create_booking(v_student, v_mentor, 'Async Q&A', null, '', '', 99999);
  exception
    when raise_exception or check_violation or invalid_parameter_value then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-02/B-18 FAIL: mod_create_booking accepted non-zero price_eur=99999 during beta';
  end if;
  raise notice 'B-02 & B-18 PASS';

  -- =========================================================================
  -- B-03: Student SELECT email/edu_email/student_id_url of others MUST FAIL
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    perform email from public.profiles where id = v_mentor;
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-03 FAIL: authenticated could SELECT profiles.email';
  end if;

  v_blocked := false;
  begin
    perform edu_email from public.profiles where id = v_mentor;
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-03 FAIL: authenticated could SELECT profiles.edu_email';
  end if;

  v_blocked := false;
  begin
    perform student_id_url from public.profiles where id = v_mentor;
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-03 FAIL: authenticated could SELECT profiles.student_id_url';
  end if;

  -- Happy path: display columns readable and get_my_private_profile returns only caller
  select count(*) into v_count from public.profiles where id = v_mentor;
  if v_count <> 1 then
    reset role;
    raise exception 'B-03 HAPPY FAIL: approved student could not read mentor display row';
  end if;

  select count(*) into v_count from public.get_my_private_profile() where id <> v_student;
  if v_count <> 0 then
    reset role;
    raise exception 'B-03 FAIL: get_my_private_profile returned another user row';
  end if;
  reset role;
  raise notice 'B-03 PASS';

  -- =========================================================================
  -- B-04: Rejected & pending JWT writes blocked (except own onboarding)
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_rejected_user::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    insert into public.chat_threads (student_id, mentor_id)
    values (v_rejected_user, v_mentor);
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-04 FAIL: rejected user inserted chat_thread';
  end if;

  v_blocked := false;
  begin
    insert into public.kit_tasks (user_id, mentor_id, phase, title)
    values (v_rejected_user, v_mentor, 'Pre-Arrival', 'Blocked task');
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-04 FAIL: rejected user inserted kit_task';
  end if;

  perform set_config('request.jwt.claims', json_build_object('sub', v_pending_mentor::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    insert into public.chat_threads (student_id, mentor_id)
    values (v_student2, v_pending_mentor);
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-04 FAIL: pending mentor inserted chat_thread';
  end if;

  -- Onboarding happy path: pending mentor CAN upload own mentor-id object
  insert into storage.objects (bucket_id, name, owner, metadata)
  values ('mentor-ids', lower(v_pending_mentor::text) || '.jpg', v_pending_mentor, '{"size":30000,"mimetype":"image/jpeg"}'::jsonb);

  reset role;
  raise notice 'B-04 PASS';

  -- =========================================================================
  -- B-05: Overlapping booking on same mentor + slot MUST FAIL (23P01)
  -- =========================================================================
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  v_booking := public.mod_create_booking(v_student, v_mentor, 'Async Q&A', v_slot_time, 'Fri 10:00', 'Visa help', 0);
  if v_booking.price_eur <> 0 or v_booking.status <> 'pending' then
    raise exception 'B-05 HAPPY FAIL: unexpected booking row status=%, price=%', v_booking.status, v_booking.price_eur;
  end if;

  v_blocked := false;
  begin
    perform public.mod_create_booking(v_student2, v_mentor, 'Async Q&A', v_slot_time + interval '15 minutes', 'Fri 10:15', 'Overlap', 0);
  exception
    when exclusion_violation then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-05 FAIL: overlapping booking succeeded';
  end if;
  raise notice 'B-05 PASS';

  -- =========================================================================
  -- B-06: Review without completed booking / mentor self-review MUST FAIL
  -- =========================================================================
  v_blocked := false;
  begin
    perform public.mod_create_review(v_booking.id, v_student, v_mentor, 5::smallint, 'Too early');
  exception
    when raise_exception or check_violation or insufficient_privilege or invalid_parameter_value then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-06 FAIL: review allowed on pending booking';
  end if;

  v_blocked := false;
  begin
    perform public.mod_create_review(v_booking.id, v_mentor, v_mentor, 5::smallint, 'Self review');
  exception
    when raise_exception or check_violation or insufficient_privilege or invalid_parameter_value then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-06 FAIL: mentor self-review allowed';
  end if;
  raise notice 'B-06 PASS';

  -- =========================================================================
  -- B-07: Kit task user_id reassign & group_membership group_id jump MUST FAIL
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    update public.kit_tasks set user_id = v_student2 where id = v_kit_task_id;
  exception
    when insufficient_privilege or raise_exception then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-07 FAIL: student reassigned kit_tasks.user_id';
  end if;

  v_blocked := false;
  begin
    update public.group_memberships set group_id = v_group_b, status = 'pending' where id = v_gm_id;
  exception
    when insufficient_privilege or raise_exception then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-07 FAIL: student jumped group_memberships.group_id';
  end if;

  v_blocked := false;
  begin
    update public.group_memberships set status = 'approved' where id = v_gm_id;
  exception
    when insufficient_privilege or raise_exception then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-07 FAIL: student self-approved group_membership';
  end if;

  -- Verify post-state unchanged outside subtransactions
  select user_id into v_kit_owner from public.kit_tasks where id = v_kit_task_id;
  if v_kit_owner <> v_student then
    raise exception 'B-07 FAIL: kit_tasks.user_id mutated to %', v_kit_owner;
  end if;
  select group_id, status into v_gm_group, v_gm_status from public.group_memberships where id = v_gm_id;
  if v_gm_group <> v_group_a or v_gm_status <> 'rejected' then
    raise exception 'B-07 FAIL: group_memberships mutated (group=%, status=%)', v_gm_group, v_gm_status;
  end if;
  raise notice 'B-07 PASS';

  -- =========================================================================
  -- B-08: Chat msg with external URL or victim-folder attachment MUST FAIL
  -- =========================================================================
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);

  v_blocked := false;
  begin
    perform public.mod_insert_chat_message(
      'dm', v_thread_id, v_student, 'Check this',
      'https://evil.example.com/phish.jpg', null, null
    );
  exception
    when raise_exception or check_violation or invalid_parameter_value or insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-08 FAIL: external image_url accepted in chat_messages';
  end if;

  v_blocked := false;
  begin
    perform public.mod_insert_chat_message(
      'dm', v_thread_id, v_student, 'Victim file',
      v_project_host || '/storage/v1/object/authenticated/chat-attachments/' || lower(v_student2::text) || '/secret.jpg',
      null, null
    );
  exception
    when raise_exception or check_violation or invalid_parameter_value or insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-08 FAIL: victim-folder attachment ref accepted in chat_messages';
  end if;

  -- Happy path: clean DM insert succeeds
  v_msg_json := public.mod_insert_chat_message('dm', v_thread_id, v_student, 'Hello mentor, looking forward to Munich!');
  if v_msg_json->>'id' is null then
    raise exception 'B-08 HAPPY FAIL: clean DM insert returned null id';
  end if;
  raise notice 'B-08 PASS';

  -- =========================================================================
  -- B-09: Direct PATCH student_id_url / avatar_url MUST FAIL (column revoke)
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    update public.profiles set student_id_url = 'https://evil.example.com/id.jpg' where id = v_student;
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-09 FAIL: authenticated could UPDATE student_id_url directly';
  end if;

  v_blocked := false;
  begin
    update public.profiles set avatar_url = 'https://evil.example.com/avatar.jpg' where id = v_student;
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-09 FAIL: authenticated could UPDATE avatar_url directly';
  end if;
  raise notice 'B-09 PASS';

  -- =========================================================================
  -- B-10: Direct REST chat INSERT revoked (authenticated & anon)
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    insert into public.chat_messages (thread_id, sender_id, text)
    values (v_thread_id, v_student, 'Call me at +49 170 1234567');
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  if not v_blocked then
    reset role;
    raise exception 'B-10 FAIL: authenticated direct INSERT into chat_messages succeeded';
  end if;

  v_blocked := false;
  begin
    insert into public.peer_group_messages (group_id, sender_id, content)
    values (v_group_a, v_student, 'DM me on telegram @evil');
  exception
    when insufficient_privilege then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-10 FAIL: authenticated direct INSERT into peer_group_messages succeeded';
  end if;
  raise notice 'B-10 PASS';

  -- =========================================================================
  -- B-14 (DB recovery OTP): Unknown email creates pre-consumed dummy row
  -- =========================================================================
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  v_rec_json := public.issue_recovery_otp_code(
    'nonexistent.user.bmat@example.test',
    repeat('a', 64),
    now() + interval '10 minutes',
    repeat('b', 64)
  );
  if coalesce((v_rec_json->>'ok')::boolean, false) <> true then
    raise exception 'B-14 FAIL: issue_recovery_otp_code did not return generic ok=true for unknown email: %', v_rec_json;
  end if;
  select consumed_at into v_rec_consumed
  from public.recovery_otp_codes
  where email = 'nonexistent.user.bmat@example.test'
  order by created_at desc
  limit 1;
  if v_rec_consumed is null then
    raise exception 'B-14 FAIL: unknown-email recovery OTP row was NOT pre-consumed';
  end if;
  raise notice 'B-14 (DB recovery OTP) PASS';

  -- =========================================================================
  -- B-15 (API/DB): Non-admin authenticated user denied admin RPCs
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  v_blocked := false;
  begin
    perform * from public.admin_list_profiles();
  exception
    when insufficient_privilege or raise_exception then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-15 FAIL: non-admin student could execute admin_list_profiles()';
  end if;

  -- Happy path: approved admin CAN call admin_list_profiles()
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin::text, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into v_count from public.admin_list_profiles();
  reset role;
  if v_count < 1 then
    raise exception 'B-15 HAPPY FAIL: approved admin got 0 rows from admin_list_profiles()';
  end if;
  raise notice 'B-15 PASS';

  -- =========================================================================
  -- B-16: Pending mentor cannot receive booking
  -- =========================================================================
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  v_blocked := false;
  begin
    perform public.mod_create_booking(v_student, v_pending_mentor, 'Async Q&A', null, '', '', 0);
  exception
    when raise_exception or check_violation or insufficient_privilege or invalid_parameter_value then
      v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'B-16 FAIL: booking against pending mentor succeeded';
  end if;
  raise notice 'B-16 PASS';

  -- =========================================================================
  -- B-17: Account deletion RPCs denied to authenticated & anon
  -- =========================================================================
  perform set_config('request.jwt.claims', json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;
  v_blocked := false;
  begin
    perform public.delete_user_account(v_student);
  exception
    when insufficient_privilege or raise_exception then
      v_blocked := true;
  end;
  reset role;
  if not v_blocked then
    raise exception 'B-17 FAIL: authenticated could execute delete_user_account directly';
  end if;
  raise notice 'B-17 PASS';

  raise notice 'B-MATRIX CI PASS: All B-01..B-18 SQL negative and happy-path checks passed.';
end;
$$;

rollback;
