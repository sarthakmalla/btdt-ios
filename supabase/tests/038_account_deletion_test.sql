-- Automated verification tests for Migration 038 (F-23 + R-1 v1, v2 & v3 fixes):
--   - ACL lockdown on delete_user_account, finalize_user_account_deletion, account_deletion_jobs,
--     account_deletion_storage_queue, and mentor_id_retention_due
--   - F-01: composite PK (user_id, bucket_id, object_name) ensures Mentor B deleting their own
--     account still receives `<B>/only_ab.pdf` even when Student A's incomplete deletion already queued it
--   - F-03: auth.users ON DELETE CASCADE removes account_deletion_jobs + queue atomically, and
--     calling delete_user_account on an already-deleted auth.users UUID short-circuits with
--     auth_user_exists=false without inserting zombie rows
--   - F-04: mentor_id_retention_due excludes x-upsert re-uploads (created_at >30d ago, updated_at = now())
--   - Mid-deletion lockdown, queued attachment reuse block, shared attachment preservation,
--     last-admin UPDATE/DELETE guards, and calendar disconnect / busy-slot gates
--
-- Safe to run in Supabase SQL Editor (STAGING ONLY): wrapped in BEGIN ... ROLLBACK.

begin;

do $$
declare
  v_student_a        uuid := gen_random_uuid();
  v_student_c        uuid := gen_random_uuid();
  v_mentor_b         uuid := gen_random_uuid();
  v_old_mentor_id    uuid := gen_random_uuid();
  v_recent_mentor_id uuid := gen_random_uuid();
  v_upsert_id        uuid := gen_random_uuid();
  v_orphan_id        uuid := gen_random_uuid();
  v_missing_auth_id  uuid := gen_random_uuid();
  v_rejected_u       uuid := gen_random_uuid();
  v_admin_a          uuid := gen_random_uuid();
  v_admin_b          uuid := gen_random_uuid();
  v_booking_id       uuid := gen_random_uuid();
  v_thread_ab        uuid := gen_random_uuid();
  v_thread_cb        uuid := gen_random_uuid();
  v_res              jsonb;
  v_chat_files       jsonb;
  v_count            bigint;
  v_aura             integer;
  v_sqlstate         text;
  v_sqlerrm          text;
  v_blocked          boolean;
  v_shared_path      text;
  v_unique_path      text;
  v_upper_own_path   text;
  v_shared_url       text;
  v_unique_url       text;
  v_project_host     text;
begin
  -- =====================================================================
  -- 0. Privilege assertions (anon / authenticated must have NO access)
  -- =====================================================================
  if has_function_privilege('anon', 'public.delete_user_account(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.delete_user_account(uuid)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.delete_user_account(uuid)', 'EXECUTE') then
    raise exception 'FAIL: bad EXECUTE ACL on public.delete_user_account';
  end if;

  if has_function_privilege('anon', 'public.finalize_user_account_deletion(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.finalize_user_account_deletion(uuid)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.finalize_user_account_deletion(uuid)', 'EXECUTE') then
    raise exception 'FAIL: bad EXECUTE ACL on public.finalize_user_account_deletion';
  end if;

  if has_table_privilege('anon', 'public.account_deletion_jobs', 'SELECT')
     or has_table_privilege('authenticated', 'public.account_deletion_jobs', 'SELECT')
     or has_table_privilege('anon', 'public.account_deletion_storage_queue', 'SELECT')
     or has_table_privilege('authenticated', 'public.account_deletion_storage_queue', 'SELECT') then
    raise exception 'FAIL: anon/authenticated has access to account_deletion queue tables';
  end if;

  if has_table_privilege('anon', 'public.mentor_id_retention_due', 'SELECT')
     or has_table_privilege('authenticated', 'public.mentor_id_retention_due', 'SELECT')
     or not has_table_privilege('service_role', 'public.mentor_id_retention_due', 'SELECT') then
    raise exception 'FAIL: bad SELECT ACL on public.mentor_id_retention_due';
  end if;

  -- =====================================================================
  -- 1. Seed synthetic auth.users + profiles + storage objects (rolled back)
  -- =====================================================================
  insert into auth.users (id, email, raw_user_meta_data, aud, role, created_at, updated_at)
  values
    (v_student_a, 'del-student-a-' || v_student_a || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_student_c, 'del-student-c-' || v_student_c || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_mentor_b, 'del-mentor-b-' || v_mentor_b || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_old_mentor_id, 'ret-old-' || v_old_mentor_id || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_recent_mentor_id, 'ret-new-' || v_recent_mentor_id || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_upsert_id, 'ret-upsert-' || v_upsert_id || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_rejected_u, 'del-rej-' || v_rejected_u || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_admin_a, 'del-admin-a-' || v_admin_a || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now()),
    (v_admin_b, 'del-admin-b-' || v_admin_b || '@example.test', '{}'::jsonb, 'authenticated', 'authenticated', now(), now());

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);

  insert into public.profiles (id, email, full_name, role, status, calendar_connected)
  values
    (v_student_a, 'del-student-a@example.test', 'Student A', 'student', 'approved', false),
    (v_student_c, 'del-student-c@example.test', 'Student C', 'student', 'approved', false),
    (v_mentor_b, 'del-mentor-b@example.test', 'Mentor B', 'mentor', 'approved', true),
    (v_old_mentor_id, 'ret-old@example.test', 'Old Verified Mentor', 'mentor', 'approved', false),
    (v_recent_mentor_id, 'ret-new@example.test', 'Recent Verified Mentor', 'mentor', 'approved', false),
    (v_upsert_id, 'ret-upsert@example.test', 'Upserted Fresh ID', 'mentor', 'approved', false),
    (v_rejected_u, 'del-rej@example.test', 'Rejected User', 'student', 'rejected', false),
    (v_admin_a, 'del-admin-a@example.test', 'Admin A', 'admin', 'approved', false),
    (v_admin_b, 'del-admin-b@example.test', 'Admin B', 'admin', 'approved', false)
  on conflict (id) do update set
    role = excluded.role,
    status = excluded.status,
    calendar_connected = excluded.calendar_connected;

  -- Resolve project host enforced by storage URL CHECK constraints (strip regex backslash escapes)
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
  v_project_host := coalesce(v_project_host, 'https://pfyswwiwbzbzkiuignxw.supabase.co');

  update public.profiles
     set reviewed_at = now() - interval '35 days',
         id_verified_by_admin = true,
         student_id_url = v_project_host || '/storage/v1/object/authenticated/mentor-ids/' || lower(v_old_mentor_id::text) || '.jpg',
         student_id_verified_version = 'v1-old'
   where id = v_old_mentor_id;

  update public.profiles
     set reviewed_at = now() - interval '5 days',
         id_verified_by_admin = true,
         student_id_url = v_project_host || '/storage/v1/object/authenticated/mentor-ids/' || lower(v_recent_mentor_id::text) || '.jpg',
         student_id_verified_version = 'v1-recent'
   where id = v_recent_mentor_id;

  -- R-1 F-04: approved 35 days ago, original object created 40d ago, re-uploaded via x-upsert today
  update public.profiles
     set reviewed_at = now() - interval '35 days', id_verified_by_admin = false
   where id = v_upsert_id;

  insert into storage.objects (bucket_id, name, owner, metadata, created_at, updated_at)
  values
    ('mentor-ids', lower(v_old_mentor_id::text) || '.jpg', v_old_mentor_id, '{"size": 1024}'::jsonb, now() - interval '40 days', now() - interval '40 days'),
    ('mentor-ids', lower(v_recent_mentor_id::text) || '.jpg', v_recent_mentor_id, '{"size": 1024}'::jsonb, now() - interval '5 days', now() - interval '5 days'),
    ('mentor-ids', lower(v_upsert_id::text) || '.jpg', v_upsert_id, '{"size": 1024}'::jsonb, now() - interval '40 days', now()),
    ('mentor-ids', lower(v_orphan_id::text) || '.jpg', null, '{"size": 1024}'::jsonb, now() - interval '45 days', now() - interval '45 days');

  -- =====================================================================
  -- 2. Test mentor_id_retention_due view (R-1 F-04 x-upsert + orphan coverage)
  -- =====================================================================
  select count(*) into v_count from public.mentor_id_retention_due where user_id = v_old_mentor_id;
  if v_count <> 1 then
    raise exception 'FAIL: >30d mentor ID missing from mentor_id_retention_due';
  end if;

  select count(*) into v_count from public.mentor_id_retention_due where user_id = v_recent_mentor_id;
  if v_count <> 0 then
    raise exception 'FAIL: <=30d mentor ID unexpectedly appeared in mentor_id_retention_due';
  end if;

  select count(*) into v_count from public.mentor_id_retention_due where user_id = v_upsert_id;
  if v_count <> 0 then
    raise exception 'FAIL R-1 F-04: freshly x-upserted Student ID (created 40d ago, updated today) was flagged for purge!';
  end if;

  select count(*) into v_count from public.mentor_id_retention_due where user_id = v_orphan_id and profile_status = 'orphaned';
  if v_count <> 1 then
    raise exception 'FAIL: orphaned >30d mentor ID missing from mentor_id_retention_due';
  end if;

  -- =====================================================================
  -- 3. Test calendar disconnect, mentor demotion cleanup, and busy-slot gates
  -- =====================================================================
  insert into public.mentor_busy_slots (mentor_id, start_at, end_at)
  values (v_mentor_b, now() + interval '1 day', now() + interval '1 day 1 hour');

  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_rejected_u)::text, true);
  select count(*) into v_count from public.mentor_busy_slots where mentor_id = v_mentor_b;
  if v_count <> 0 then
    raise exception 'FAIL: rejected user read % mentor_busy_slots', v_count;
  end if;
  execute 'reset role';

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  update public.profiles set role = 'student' where id = v_mentor_b;
  select count(*) into v_count from public.mentor_busy_slots where mentor_id = v_mentor_b;
  if v_count <> 0 then
    raise exception 'FAIL: mentor->student role change left % mentor_busy_slots', v_count;
  end if;

  update public.profiles set role = 'mentor', status = 'approved', calendar_connected = false where id = v_mentor_b;
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_mentor_b)::text, true);
  v_blocked := false;
  v_sqlstate := null;
  begin
    insert into public.mentor_busy_slots (mentor_id, start_at, end_at)
    values (v_mentor_b, now() + interval '3 days', now() + interval '3 days 1 hour');
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  execute 'reset role';
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL: disconnected mentor inserted mentor_busy_slots (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- =====================================================================
  -- 4. Test cascade delete, F-01 composite PK (no silent skip on Mentor B delete),
  --    F-03 auth.users cascade + missing-auth short-circuit, mid-deletion lockdown,
  --    and queued attachment reuse block
  -- =====================================================================
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  v_shared_path := lower(v_mentor_b::text) || '/shared_guide.pdf';
  v_unique_path := lower(v_mentor_b::text) || '/only_ab.pdf';
  v_upper_own_path := upper(v_student_a::text) || '/uppercase_upload.pdf';

  insert into storage.objects (bucket_id, name, owner, metadata)
  values
    ('avatars', lower(v_student_a::text) || '.jpg', v_student_a, '{"size": 512}'::jsonb),
    ('chat-attachments', v_shared_path, v_mentor_b, '{"size": 1024}'::jsonb),
    ('chat-attachments', v_unique_path, v_mentor_b, '{"size": 1024}'::jsonb),
    ('chat-attachments', v_upper_own_path, v_student_a, '{"size": 1024}'::jsonb);

  insert into public.bookings (id, student_id, mentor_id, tier, slot_label, price_eur, status, completed_at)
  values (v_booking_id, v_student_a, v_mentor_b, '1-on-1 Video Call', 'Mon 11:00', 0, 'completed', now() - interval '1 hour');

  insert into public.chat_threads (id, student_id, mentor_id)
  values
    (v_thread_ab, v_student_a, v_mentor_b),
    (v_thread_cb, v_student_c, v_mentor_b);

  select replace(
           substring(pg_get_constraintdef(c.oid) from 'https://[A-Za-z0-9._\\-]+'),
           '\',
           ''
         )
    into v_shared_url
  from pg_constraint c
  where c.conrelid = 'public.chat_messages'::regclass
    and c.conname like '%pdf_url%'
  limit 1;
  v_shared_url := coalesce(v_shared_url, 'https://pfyswwiwbzbzkiuignxw.supabase.co');
  v_unique_url := v_shared_url || '/storage/v1/object/authenticated/chat-attachments/' || v_unique_path;
  v_shared_url := v_shared_url || '/storage/v1/object/authenticated/chat-attachments/' || v_shared_path;

  insert into public.chat_messages (thread_id, sender_id, text, pdf_name, pdf_url)
  values
    (v_thread_ab, v_mentor_b, 'Shared guide', 'shared_guide.pdf', v_shared_url),
    (v_thread_cb, v_mentor_b, 'Shared guide for C', 'shared_guide.pdf', v_shared_url),
    (v_thread_ab, v_mentor_b, 'Only for A', 'only_ab.pdf', v_unique_url);

  insert into public.mentor_reviews (booking_id, student_id, mentor_id, rating, comment)
  values (v_booking_id, v_student_a, v_mentor_b, 10, 'Great help');

  -- Student A deletes account (queues v_unique_path, preserves v_shared_path); simulate Storage failure (file stays in storage.objects)
  v_res := public.delete_user_account(v_student_a);
  v_chat_files := v_res -> 'storage_objects' -> 'chat-attachments';
  if not (v_chat_files @> to_jsonb(array[v_upper_own_path]))
     or not (v_chat_files @> to_jsonb(array[v_unique_path]))
     or (v_chat_files @> to_jsonb(array[v_shared_path])) then
    raise exception 'FAIL: unexpected chat-attachments set for Student A: %', v_chat_files;
  end if;

  -- Queued attachment reuse in Thread CB MUST fail (23503)
  v_blocked := false;
  v_sqlstate := null;
  begin
    insert into public.chat_messages (thread_id, sender_id, text, pdf_name, pdf_url)
    values (v_thread_cb, v_mentor_b, 'Reusing deleted file', 'only_ab.pdf', v_unique_url);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '23503' then
    raise exception 'FAIL: queued attachment reuse was allowed (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- Mid-deletion profile recreation & client storage write MUST fail via lockdown triggers (42501)
  v_blocked := false;
  v_sqlstate := null;
  v_sqlerrm := null;
  begin
    insert into public.profiles (id, email, full_name, role, status)
    values (v_student_a, 'reborn@example.test', 'Reborn', 'student', 'approved');
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate, v_sqlerrm = message_text;
  end;
  if not v_blocked or v_sqlstate <> '42501' or v_sqlerrm not ilike '%Account deletion is in progress%' then
    raise exception 'FAIL: profile recreation during active deletion was not blocked by trigger (blocked=%, sqlstate=%, err=%)', v_blocked, v_sqlstate, v_sqlerrm;
  end if;

  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'sub', v_student_a)::text, true);
  v_blocked := false;
  v_sqlstate := null;
  v_sqlerrm := null;
  begin
    insert into storage.objects (bucket_id, name, owner, metadata)
    values ('avatars', lower(v_student_a::text) || '.jpg', v_student_a, '{"size": 10, "mimetype": "image/jpeg"}'::jsonb);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate, v_sqlerrm = message_text;
  end;
  execute 'reset role';
  if not v_blocked or v_sqlstate <> '42501' or v_sqlerrm not ilike '%Account deletion is in progress%' then
    raise exception 'FAIL: storage write during active deletion was not blocked by trigger (blocked=%, sqlstate=%, err=%)', v_blocked, v_sqlstate, v_sqlerrm;
  end if;

  -- R-1 F-01: While Student A's job STILL holds `v_unique_path` in the queue, Mentor B deletes
  -- their own account -> Mentor B MUST ALSO receive `v_unique_path` (no PK collision skip!)
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  select aura into v_aura from public.profiles where id = v_mentor_b;
  if v_aura <> 0 then
    raise exception 'FAIL: mentor aura did not recompute to 0 (got %)', v_aura;
  end if;

  v_res := public.delete_user_account(v_mentor_b);
  v_chat_files := v_res -> 'storage_objects' -> 'chat-attachments';
  if not (v_chat_files @> to_jsonb(array[v_unique_path]))
     or not (v_chat_files @> to_jsonb(array[v_shared_path])) then
    raise exception 'FAIL R-1 F-01: Mentor B deletion skipped own files due to queue PK collision: %', v_chat_files;
  end if;

  -- R-1 F-03: Deleting auth.users(v_student_a) cascades account_deletion_jobs & queue atomically
  delete from auth.users where id = v_student_a;
  select count(*) into v_count from public.account_deletion_jobs where user_id = v_student_a;
  if v_count <> 0 then
    raise exception 'FAIL R-1 F-03: auth.users delete did not cascade account_deletion_jobs';
  end if;
  select count(*) into v_count from public.account_deletion_storage_queue where user_id = v_student_a;
  if v_count <> 0 then
    raise exception 'FAIL R-1 F-03: auth.users delete did not cascade account_deletion_storage_queue';
  end if;

  -- R-1 F-03: Calling delete_user_account on an already-deleted auth.users UUID MUST NOT create zombie job rows
  v_res := public.delete_user_account(v_missing_auth_id);
  if (v_res ->> 'auth_user_exists')::boolean is not false then
    raise exception 'FAIL R-1 F-03: expected auth_user_exists=false for missing auth user, got %', v_res;
  end if;
  select count(*) into v_count from public.account_deletion_jobs where user_id = v_missing_auth_id;
  if v_count <> 0 then
    raise exception 'FAIL R-1 F-03: delete_user_account inserted zombie job row for non-existent auth user!';
  end if;

  -- =====================================================================
  -- 5. Test last-approved-admin guards on UPDATE AND direct DELETE
  -- =====================================================================
  update public.profiles
     set status = 'pending'
   where role = 'admin'
     and status = 'approved'
     and id not in (v_admin_a, v_admin_b);

  v_res := public.delete_user_account(v_admin_a);
  perform public.finalize_user_account_deletion(v_admin_a);

  v_blocked := false;
  v_sqlstate := null;
  begin
    update public.profiles set role = 'student' where id = v_admin_b;
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> 'P0001' then
    raise exception 'FAIL: demoting last admin was allowed (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  v_blocked := false;
  v_sqlstate := null;
  begin
    delete from public.profiles where id = v_admin_b;
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> 'P0001' then
    raise exception 'FAIL: direct DELETE of last admin was allowed (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  v_blocked := false;
  v_sqlstate := null;
  begin
    perform public.delete_user_account(v_admin_b);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> 'P0001' then
    raise exception 'FAIL: delete_user_account of last admin was allowed (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  raise notice 'PASS: All Migration 038 (F-23 + R-1 v1/v2/v3 fixes) SQL checks passed.';
end;
$$;

rollback;
