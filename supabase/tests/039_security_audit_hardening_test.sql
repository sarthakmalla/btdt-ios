-- Negative B-tests for Migration 039 (Post-Phase-7 Security Audit Hardening).
-- Safe to run in CI / STAGING ONLY: wrapped in BEGIN ... ROLLBACK.

begin;

do $$
declare
  v_admin      uuid := gen_random_uuid();
  v_student    uuid := gen_random_uuid();
  v_mentor     uuid := gen_random_uuid();
  v_pending    uuid := gen_random_uuid();
  v_rejected   uuid := gen_random_uuid();
  v_deleting   uuid := gen_random_uuid();
  v_booking_id uuid := gen_random_uuid();
  v_group_id   uuid := gen_random_uuid();
  v_task_id    uuid := gen_random_uuid();
  v_thread_id  uuid := gen_random_uuid();
  v_blocked    boolean;
  v_sqlstate   text;
  v_count      bigint;
  v_res        jsonb;
  v_host       text;
  v_del_email  text := 'del039@example.test';
begin
  -- Detect active project host from enforce_chat_message_attachment_integrity()
  select substring(pg_get_functiondef('public.enforce_chat_message_attachment_integrity()'::regprocedure)
         from 'https://([a-zA-Z0-9._-]+\.supabase\.co)/storage')
    into v_host;
  v_host := coalesce(v_host, 'REPLACE_ME_PROJECT_REF.supabase.co');

  -- Seed auth.users + profiles as service_role
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);

  insert into auth.users (id, email)
  values
    (v_admin,    'admin039@example.test'),
    (v_student,  'stu039@example.test'),
    (v_mentor,   'men039@example.test'),
    (v_pending,  'pen039@example.test'),
    (v_rejected, 'rej039@example.test'),
    (v_deleting, v_del_email)
  on conflict (id) do nothing;

  insert into public.profiles (id, email, full_name, role, status, accept_async, edu_verified, edu_email)
  values
    (v_admin,    'admin039@example.test', 'Admin 039',    'admin',   'approved', true, false, null),
    (v_student,  'stu039@example.test',   'Student 039',  'student', 'approved', true, false, null),
    (v_mentor,   'men039@example.test',   'Mentor 039',   'mentor',  'approved', true, true,  'verified039@tum.de'),
    (v_pending,  'pen039@example.test',   'Pending 039',  'mentor',  'pending',  true, false, null),
    (v_rejected, 'rej039@example.test',   'Rejected 039', 'student', 'rejected', true, false, null),
    (v_deleting, v_del_email,             'Deleting 039', 'student', 'approved', true, false, null)
  on conflict (id) do update
    set role = excluded.role,
        status = excluded.status,
        accept_async = excluded.accept_async,
        edu_verified = excluded.edu_verified,
        edu_email = excluded.edu_email;

  insert into public.bookings (id, student_id, mentor_id, tier, price_eur, status, slot_label, notes)
  values (v_booking_id, v_student, v_mentor, 'Async Q&A', 0, 'pending', 'Flexible', 'Test booking');

  insert into public.peer_groups (id, name, university, home_country)
  values (v_group_id, '039 Test Group', 'TU Munich', 'India');

  insert into public.chat_threads (id, student_id, mentor_id)
  values (v_thread_id, v_student, v_mentor);

  insert into public.kit_tasks (id, user_id, mentor_id, title, subtitle, mentor_note, phase, is_done, decision)
  values (v_task_id, v_student, v_mentor, 'Visa doc', 'Bring passport', 'Original mentor note', 'Pre-Arrival', false, 'pending');

  insert into storage.objects (bucket_id, name, owner, metadata)
  values ('mentor-ids', lower(v_rejected::text) || '.jpg', v_rejected, '{"size": 100, "mimetype": "image/jpeg"}'::jsonb);

  -- 1. Booking id & created_at mutation MUST be blocked for approved student
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_student)::text, true);

  v_blocked := false;
  begin
    update public.bookings set created_at = '2020-01-01T00:00:00Z' where id = v_booking_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL 039-1a: student mutated bookings.created_at';
  end if;

  v_blocked := false;
  begin
    update public.bookings set id = gen_random_uuid() where id = v_booking_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL 039-1b: student mutated bookings.id';
  end if;

  -- 2. Approved mentor CANNOT create chat_thread targeting pending or rejected user
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_mentor)::text, true);

  v_blocked := false;
  v_sqlstate := null;
  begin
    insert into public.chat_threads (student_id, mentor_id) values (v_pending, v_mentor);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL 039-2a: mentor created chat_thread with pending target (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  v_blocked := false;
  v_sqlstate := null;
  begin
    insert into public.chat_threads (student_id, mentor_id) values (v_rejected, v_mentor);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL 039-2b: mentor created chat_thread with rejected target (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- 3. Rejected user blocked from directory reads, own-profile UPDATE, and mentor-ids SELECT
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_rejected)::text, true);

  select count(*) into v_count from public.profiles where id = v_mentor;
  if v_count <> 0 then
    raise exception 'FAIL 039-3a: rejected user read approved mentor profile';
  end if;

  select count(*) into v_count from public.peer_groups where id = v_group_id;
  if v_count <> 0 then
    raise exception 'FAIL 039-3b: rejected user read peer_groups';
  end if;

  select count(*) into v_count from storage.objects where bucket_id = 'mentor-ids' and name = lower(v_rejected::text) || '.jpg';
  if v_count <> 0 then
    raise exception 'FAIL 039-3c: rejected user read own mentor-ids object';
  end if;

  update public.profiles set bio = 'tampered' where id = v_rejected;
  get diagnostics v_count = row_count;
  if v_count <> 0 then
    raise exception 'FAIL 039-3d: rejected user updated own profile';
  end if;

  -- Admin CAN delete peer_groups (grant verified)
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_admin)::text, true);
  delete from public.peer_groups where id = v_group_id;
  get diagnostics v_count = row_count;
  if v_count <> 1 then
    raise exception 'FAIL 039-3e: admin could not delete peer_groups row';
  end if;

  -- 4. kit_tasks role field separation & identity immutability
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_student)::text, true);

  v_blocked := false;
  begin
    update public.kit_tasks set mentor_note = 'Forged note' where id = v_task_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL 039-4a: student edited mentor_note on mentor-assigned task';
  end if;

  -- Happy path: student toggles is_done
  update public.kit_tasks set is_done = true where id = v_task_id;

  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_mentor)::text, true);

  v_blocked := false;
  begin
    update public.kit_tasks set is_done = false where id = v_task_id;
  exception when others then
    v_blocked := true;
  end;
  if not v_blocked then
    raise exception 'FAIL 039-4b: mentor altered is_done on student task';
  end if;

  -- 5. Uppercase UUID folder in chat-attachments storage INSERT MUST fail (42501)
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_student)::text, true);
  v_blocked := false;
  v_sqlstate := null;
  begin
    insert into storage.objects (bucket_id, name, owner, metadata)
    values ('chat-attachments', upper(v_student::text) || '/bypass.jpg', v_student, '{"size": 100, "mimetype": "image/jpeg"}'::jsonb);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL 039-5a: uppercase folder chat-attachments upload allowed (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);

  -- 6. consume_otp_attempt MUST NOT leak verified email to rejected or unissued callers
  v_res := public.consume_otp_attempt(v_rejected, 'verified039@tum.de', repeat('a', 64));
  if (v_res->>'status') <> 'account_rejected' then
    raise exception 'FAIL 039-6a: expected account_rejected, got %', v_res;
  end if;

  v_res := public.consume_otp_attempt(v_student, 'verified039@tum.de', repeat('a', 64));
  if (v_res->>'status') <> 'no_active_code' then
    raise exception 'FAIL 039-6b: expected no_active_code without active OTP, got %', v_res;
  end if;

  -- 7. delete_user_account erases user_id IS NULL dummy recovery_otp_codes + blocks mid-deletion recovery OTP
  insert into public.recovery_otp_codes (user_id, email, code_hash, expires_at, consumed_at)
  values (null, v_del_email, repeat('0', 64), now() + interval '10 minutes', now());

  perform public.delete_user_account(v_deleting);

  select count(*) into v_count from public.recovery_otp_codes where email = v_del_email;
  if v_count <> 0 then
    raise exception 'FAIL 039-7a: residual recovery_otp_codes rows survived delete_user_account (count=%)', v_count;
  end if;

  v_res := public.issue_recovery_otp_code(v_del_email, repeat('b', 64), now() + interval '10 minutes', null);
  if (v_res->>'should_send') <> 'false' then
    raise exception 'FAIL 039-7b: recovery OTP issued during active account deletion (%)', v_res;
  end if;

  raise notice 'B-039 PASS (all writes rolled back)';
end;
$$;

rollback;
