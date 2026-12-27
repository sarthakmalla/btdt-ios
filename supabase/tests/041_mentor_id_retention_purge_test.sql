-- Negative B-tests & happy-path checks for Migration 041 (Automated 30-Day Mentor ID Purge).
-- Safe to run in CI / STAGING ONLY: wrapped in BEGIN ... ROLLBACK.

begin;

do $$
declare
  v_admin         uuid := gen_random_uuid();
  v_mentor        uuid := gen_random_uuid();
  v_student       uuid := gen_random_uuid();
  v_orphan_id     uuid := gen_random_uuid();
  v_mentor_obj    text;
  v_orphan_obj    text;
  v_student_obj   text;
  v_mentor_url    text;
  v_student_url   text;
  v_project_host  text;
  v_res           jsonb;
  v_blocked       boolean;
  v_sqlstate      text;
  v_count         integer;
  v_purged_at     timestamptz;
  v_id_url        text;
  v_verified      boolean;
  v_edu_verified  boolean;
  v_ver_token     text;
  v_reviewed_at   timestamptz;
  v_log_uid       uuid;
  v_log_cleared   boolean;
begin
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

  v_mentor_obj := lower(v_mentor::text) || '.jpg';
  v_orphan_obj := lower(v_orphan_id::text) || '.jpg';
  v_student_obj := lower(v_student::text) || '.jpg';
  v_mentor_url := v_project_host || '/storage/v1/object/authenticated/mentor-ids/' || v_mentor_obj;
  v_student_url := v_project_host || '/storage/v1/object/authenticated/mentor-ids/' || v_student_obj;

  -- 1. ACL checks: anon & authenticated have zero privileges on purge log, RPC, or student_id_purged_at
  if has_table_privilege('anon', 'public.mentor_id_purge_log', 'SELECT')
     or has_table_privilege('authenticated', 'public.mentor_id_purge_log', 'SELECT')
     or has_table_privilege('authenticated', 'public.mentor_id_purge_log', 'INSERT')
     or not has_table_privilege('service_role', 'public.mentor_id_purge_log', 'SELECT')
     or not has_table_privilege('service_role', 'public.mentor_id_purge_log', 'INSERT') then
    raise exception 'FAIL 041-1a: unexpected ACL on public.mentor_id_purge_log';
  end if;

  if has_function_privilege('anon', 'public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz)', 'EXECUTE') then
    raise exception 'FAIL 041-1b: unexpected EXECUTE ACL on finalize_mentor_id_retention_purge';
  end if;

  if has_column_privilege('anon', 'public.profiles', 'student_id_purged_at', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles', 'student_id_purged_at', 'SELECT')
     or has_column_privilege('authenticated', 'public.profiles', 'student_id_purged_at', 'UPDATE') then
    raise exception 'FAIL 041-1c: student_id_purged_at must not be readable/writable by anon or authenticated';
  end if;

  -- Seed users/profiles as service_role
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  perform set_config('storage.allow_delete_query', 'true', true);

  insert into auth.users (id, email)
  values
    (v_admin,   'admin041@example.test'),
    (v_mentor,  'mentor041@example.test'),
    (v_student, 'student041@example.test')
  on conflict (id) do nothing;

  insert into public.profiles (
    id, email, full_name, role, status, edu_verified, id_verified_by_admin,
    student_id_url, student_id_verified_version, reviewed_by, reviewed_at
  ) values
    (v_admin, 'admin041@example.test', 'Admin 041', 'admin', 'approved', false, false, null, null, null, now() - interval '60 days'),
    (v_mentor, 'mentor041@example.test', 'Mentor 041', 'mentor', 'approved', true, true, v_mentor_url, 'etag-v1:1700000000', v_admin, now() - interval '45 days'),
    (v_student, 'student041@example.test', 'Student 041', 'student', 'approved', false, false, v_student_url, null, v_admin, now() - interval '45 days')
  on conflict (id) do update
    set role = excluded.role,
        status = excluded.status,
        edu_verified = excluded.edu_verified,
        id_verified_by_admin = excluded.id_verified_by_admin,
        student_id_url = excluded.student_id_url,
        student_id_verified_version = excluded.student_id_verified_version,
        reviewed_by = excluded.reviewed_by,
        reviewed_at = excluded.reviewed_at;

  insert into storage.objects (bucket_id, name, owner, metadata, created_at, updated_at)
  values
    ('mentor-ids', v_mentor_obj, v_mentor, '{"mimetype":"image/jpeg","eTag":"etag-v1"}'::jsonb, now() - interval '50 days', now() - interval '50 days'),
    ('mentor-ids', v_orphan_obj, null, '{"mimetype":"image/jpeg","eTag":"etag-orphan"}'::jsonb, now() - interval '50 days', now() - interval '50 days'),
    ('mentor-ids', v_student_obj, v_student, '{"mimetype":"image/jpeg","eTag":"etag-stu"}'::jsonb, now() - interval '50 days', now() - interval '50 days');

  -- 2. Authenticated / admin cannot forge student_id_purged_at directly (42501)
  perform set_config(
    'request.jwt.claims',
    json_build_object('role', 'authenticated', 'sub', v_admin::text)::text,
    true
  );

  v_blocked := false;
  v_sqlstate := null;
  begin
    update public.profiles set student_id_purged_at = now() where id = v_student;
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL 041-2a: admin was able to forge student_id_purged_at (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- Authenticated / admin cannot call finalize_mentor_id_retention_purge even if granted execute
  v_blocked := false;
  v_sqlstate := null;
  begin
    perform public.finalize_mentor_id_retention_purge(v_mentor_obj, v_mentor, 'approved', now() - interval '45 days');
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL 041-2b: authenticated role bypassed finalize_mentor_id_retention_purge guard (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- 3. Race guard: calling finalize RPC while Storage object STILL exists skips cleanly
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  v_res := public.finalize_mentor_id_retention_purge(v_mentor_obj, v_mentor, 'approved', now() - interval '45 days');
  if coalesce(v_res->>'status', '') <> 'skipped_object_still_present'
     or coalesce((v_res->>'profile_cleared')::boolean, true) is not false then
    raise exception 'FAIL 041-3a: expected skipped_object_still_present, got %', v_res;
  end if;

  select student_id_url, student_id_purged_at into v_id_url, v_purged_at
    from public.profiles where id = v_mentor;
  if v_id_url is null or v_purged_at is not null then
    raise exception 'FAIL 041-3b: profile modified even though storage object still existed';
  end if;

  -- 4. Happy path (verified mentor): service_role deletes Storage object, then finalizes purge
  delete from storage.objects where bucket_id = 'mentor-ids' and name = v_mentor_obj;

  v_res := public.finalize_mentor_id_retention_purge(v_mentor_obj, v_mentor, 'approved', now() - interval '45 days');
  if coalesce(v_res->>'status', '') <> 'purged'
     or coalesce((v_res->>'profile_cleared')::boolean, false) is not true then
    raise exception 'FAIL 041-4a: expected purged + profile_cleared=true, got %', v_res;
  end if;

  select student_id_url, student_id_purged_at, id_verified_by_admin, edu_verified,
         student_id_verified_version, reviewed_at
    into v_id_url, v_purged_at, v_verified, v_edu_verified, v_ver_token, v_reviewed_at
    from public.profiles where id = v_mentor;

  if v_id_url is not null
     or v_purged_at is null
     or v_verified is not true
     or v_edu_verified is not true
     or v_ver_token <> 'etag-v1:1700000000'
     or v_reviewed_at is null then
    raise exception 'FAIL 041-4b: purged verified mentor row state unexpected (url=%, purged=%, id_ver=%, edu_ver=%, tok=%)',
      v_id_url, v_purged_at, v_verified, v_edu_verified, v_ver_token;
  end if;

  select count(*) into v_count
    from public.mentor_id_purge_log
   where object_name = v_mentor_obj and user_id = v_mentor and profile_cleared = true;
  if v_count <> 1 then
    raise exception 'FAIL 041-4c: expected 1 mentor_id_purge_log row for verified mentor, got %', v_count;
  end if;

  -- 5. Admin updating unrelated field on purged verified mentor still works, while newly granting
  --    id_verified_by_admin without a live student_id_url remains blocked (42501)
  perform set_config(
    'request.jwt.claims',
    json_build_object('role', 'authenticated', 'sub', v_admin::text)::text,
    true
  );

  update public.profiles set bio = 'Updated bio post-purge' where id = v_mentor;

  -- Purge unverified student's ID first, then verify admin STILL cannot set id_verified_by_admin=true on it
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  delete from storage.objects where bucket_id = 'mentor-ids' and name = v_student_obj;
  perform public.finalize_mentor_id_retention_purge(v_student_obj, v_student, 'approved', now() - interval '45 days');

  perform set_config(
    'request.jwt.claims',
    json_build_object('role', 'authenticated', 'sub', v_admin::text)::text,
    true
  );

  v_blocked := false;
  v_sqlstate := null;
  begin
    update public.profiles
       set id_verified_by_admin = true,
           edu_verified = true,
           student_id_verified_version = 'fake:123'
     where id = v_student;
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '42501' then
    raise exception 'FAIL 041-5: admin newly verified purged profile without live student_id_url (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- 6. Orphaned object purge logs user_id=NULL and profile_cleared=false
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);
  delete from storage.objects where bucket_id = 'mentor-ids' and name = v_orphan_obj;
  v_res := public.finalize_mentor_id_retention_purge(v_orphan_obj, null, 'orphaned', now() - interval '50 days');
  if coalesce(v_res->>'status', '') <> 'purged'
     or coalesce((v_res->>'profile_cleared')::boolean, true) is not false then
    raise exception 'FAIL 041-6a: orphaned purge result unexpected: %', v_res;
  end if;

  select user_id, profile_cleared into v_log_uid, v_log_cleared
    from public.mentor_id_purge_log where object_name = v_orphan_obj;
  if v_log_uid is not null or v_log_cleared is not false then
    raise exception 'FAIL 041-6b: orphaned purge log row unexpected (uid=%, cleared=%)', v_log_uid, v_log_cleared;
  end if;

  -- 7. Deleting purged mentor's profile preserves audit log with user_id SET NULL (no FK violation)
  delete from public.profiles where id = v_mentor;
  select user_id into v_log_uid
    from public.mentor_id_purge_log where object_name = v_mentor_obj;
  if v_log_uid is not null then
    raise exception 'FAIL 041-7: expected mentor_id_purge_log.user_id to be SET NULL on profile delete';
  end if;

  raise notice 'B-041 PASS (all writes rolled back)';
end;
$$;

rollback;
