-- Migration 025: mod_insert_chat_message RPC ACL (B-23), happy-path, authz, and rate-limit tests.
-- Located under supabase/tests/ so alphabetical migration runners never execute it.
-- Run Section 0 and Section 1 SEPARATELY in a local/staging Supabase SQL Editor (NEVER prod).
-- Section 0 is read-only; Section 1 auto-selects 3 approved profiles, creates ephemeral
-- thread/group fixtures if needed, and rolls back ALL writes via the final RAISE EXCEPTION.

-- =====================================================================
-- 0. Read-only: verify RPC definition, EXECUTE ACLs (B-23), indexes, and Phase B INSERT policies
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
  and p.proname = 'mod_insert_chat_message';
-- Expected:
--   returns = jsonb, security_definer = true, config = {search_path=public}
--   public_exec = false, anon_exec = false, authenticated_exec = false, service_role_exec = true

select indexname, tablename
from pg_indexes
where schemaname = 'public'
  and indexname in (
    'idx_chat_messages_sender_created',
    'idx_peer_group_messages_sender_created'
  )
order by indexname;

-- Confirm Phase B did NOT drop direct INSERT policies (deferred to Phase D / Migration 026)
select tablename, policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename in ('chat_messages', 'peer_group_messages')
  and cmd = 'INSERT'
order by tablename, policyname;

-- =====================================================================
-- 1. End-to-End B-23, Happy Path DM/Group, Authz & Atomic Rate-Limit Suite (rolled back)
-- =====================================================================
do $test$
declare
  v_approved_ids    uuid[];
  v_student         uuid;
  v_mentor          uuid;
  v_outsider        uuid;
  v_thread          uuid;
  v_group           uuid;
  v_res             jsonb;
  v_existing_dm     integer;
  v_existing_group  integer;
  v_i               integer;
  v_log             text := '';
begin
  -- Auto-pick 3 distinct approved profiles and ephemeral rolled-back thread/group fixtures
  perform set_config('request.jwt.claims', '', true);

  select array_agg(id)
    into v_approved_ids
  from (
    select id
    from public.profiles
    where status = 'approved'
    order by created_at asc
    limit 3
  ) p;

  if coalesce(array_length(v_approved_ids, 1), 0) < 3 then
    raise exception 'PRECONDITION: need at least 3 approved rows in public.profiles on staging';
  end if;

  v_student := v_approved_ids[1];
  v_mentor := v_approved_ids[2];
  v_outsider := v_approved_ids[3];

  select t.id
    into v_thread
  from public.chat_threads t
  where (t.student_id = v_student and t.mentor_id = v_mentor)
     or (t.student_id = v_mentor and t.mentor_id = v_student)
  limit 1;

  if v_thread is null then
    insert into public.chat_threads (student_id, mentor_id)
    values (v_student, v_mentor)
    returning id into v_thread;
  end if;

  insert into public.peer_groups (name, university, home_country)
  values ('__025_test_group__', 'Test University', 'DE')
  returning id into v_group;

  insert into public.group_memberships (group_id, user_id, status)
  values (v_group, v_student, 'approved');
  -- -------------------------------------------------------------------
  -- B-23: authenticated calling mod_insert_chat_message -> permission denied
  -- -------------------------------------------------------------------
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_student::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_student, 'B-23 authenticated attempt');
    raise exception 'FAIL: B-23 authenticated role was allowed to execute mod_insert_chat_message';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-23-authenticated-denied PASS';
  end;

  -- B-23b: anon calling mod_insert_chat_message -> permission denied
  reset role;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_student, 'B-23 anon attempt');
    raise exception 'FAIL: B-23b anon role was allowed to execute mod_insert_chat_message';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-23b-anon-denied PASS';
  end;

  -- B-23c: empty/unset JWT role -> fail-closed body guard (even under service_role/owner)
  reset role;
  perform set_config('request.jwt.claims', '', true);
  set local role service_role;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_student, 'B-23c empty jwt role attempt');
    raise exception 'FAIL: B-23c empty auth.role() bypassed body guard';
  exception when insufficient_privilege then
    v_log := v_log || ' | B-23c-empty-role-denied PASS';
  end;

  -- -------------------------------------------------------------------
  -- Switch to service_role for happy-path, validation, authz, and rate-limit tests
  -- -------------------------------------------------------------------
  reset role;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  -- Count any pre-existing messages in the last minute before happy-path inserts
  select count(*) into v_existing_dm
  from public.chat_messages
  where sender_id = v_student
    and created_at >= now() - interval '1 minute';

  select count(*) into v_existing_group
  from public.peer_group_messages
  where sender_id = v_student
    and created_at >= now() - interval '1 minute';

  if v_existing_dm >= 20 or v_existing_group >= 20 then
    raise exception 'PRECONDITION: wait 60s before running test (<STUDENT_UUID> already at >=20 msgs/min)';
  end if;

  -- Happy path DM: returns single jsonb object (not array) with trimmed text
  v_res := public.mod_insert_chat_message('dm', v_thread, v_student, '  Hello mentor from 025  ');
  if v_res is null
     or jsonb_typeof(v_res) <> 'object'
     or (v_res->>'id') is null
     or (v_res->>'thread_id') <> v_thread::text
     or (v_res->>'sender_id') <> v_student::text
     or (v_res->>'text') <> 'Hello mentor from 025' then
    raise exception 'FAIL: DM happy-path returned unexpected payload: %', v_res;
  end if;
  v_existing_dm := v_existing_dm + 1;
  v_log := v_log || ' | happy-dm PASS';

  -- Happy path Group: returns single jsonb object (not array) with content column
  v_res := public.mod_insert_chat_message('group', v_group, v_student, '  Hello group from 025  ');
  if v_res is null
     or jsonb_typeof(v_res) <> 'object'
     or (v_res->>'id') is null
     or (v_res->>'group_id') <> v_group::text
     or (v_res->>'sender_id') <> v_student::text
     or (v_res->>'content') <> 'Hello group from 025' then
    raise exception 'FAIL: group happy-path returned unexpected payload: %', v_res;
  end if;
  v_existing_group := v_existing_group + 1;
  v_log := v_log || ' | happy-group PASS';

  -- Input validation checks
  begin
    perform public.mod_insert_chat_message('invalid', v_thread, v_student, 'bad kind');
    raise exception 'FAIL: invalid kind accepted';
  exception when invalid_parameter_value then
    v_log := v_log || ' | bad-kind PASS';
  end;

  begin
    perform public.mod_insert_chat_message(
      'group', v_group, v_student, 'group attachment',
      'https://example.com/a.jpg', null, null
    );
    raise exception 'FAIL: group attachment accepted';
  exception when invalid_parameter_value then
    v_log := v_log || ' | group-no-attach PASS';
  end;

  begin
    perform public.mod_insert_chat_message(
      'dm', v_thread, v_student, 'pdf without name',
      null, null, 'https://example.com/a.pdf'
    );
    raise exception 'FAIL: mismatched pdf_url/pdf_name accepted';
  exception when invalid_parameter_value then
    v_log := v_log || ' | pdf-pair PASS';
  end;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_student, '   ');
    raise exception 'FAIL: empty DM accepted';
  exception when invalid_parameter_value then
    v_log := v_log || ' | empty-dm PASS';
  end;

  begin
    perform public.mod_insert_chat_message('group', v_group, v_student, repeat('x', 2001));
    raise exception 'FAIL: oversized group text accepted';
  exception when invalid_parameter_value then
    v_log := v_log || ' | group-max-len PASS';
  end;

  -- Attachment integrity trigger (Migration 022) still fires on service_role RPC insert
  begin
    perform public.mod_insert_chat_message(
      'dm', v_thread, v_student, '',
      'https://evil.example.com/storage/v1/object/authenticated/chat-attachments/' || v_student::text || '/x.jpg',
      null, null
    );
    raise exception 'FAIL: untrusted external image_url bypassed CHECK/trigger';
  exception when check_violation or invalid_parameter_value or foreign_key_violation or insufficient_privilege then
    v_log := v_log || ' | attach-trigger PASS';
  end;

  -- Authorization re-checks: outsider DM & outsider Group denied
  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_outsider, 'outsider DM');
    raise exception 'FAIL: non-participant DM allowed';
  exception when insufficient_privilege then
    v_log := v_log || ' | outsider-dm PASS';
  end;

  begin
    perform public.mod_insert_chat_message('group', v_group, v_outsider, 'outsider group');
    raise exception 'FAIL: non-member group message allowed';
  exception when insufficient_privilege then
    v_log := v_log || ' | outsider-group PASS';
  end;

  -- Unapproved sender & unapproved other-party recipient checks (rolled back at end)
  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'pending' where id = v_mentor;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_student, 'to pending mentor');
    raise exception 'FAIL: DM to unapproved recipient allowed';
  exception when insufficient_privilege then
    v_log := v_log || ' | unapproved-recipient PASS';
  end;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_mentor, 'from pending mentor');
    raise exception 'FAIL: DM from unapproved sender allowed';
  exception when insufficient_privilege then
    v_log := v_log || ' | unapproved-sender PASS';
  end;

  -- Restore mentor to approved for remaining checks
  reset role;
  perform set_config('request.jwt.claims', '', true);
  update public.profiles set status = 'approved' where id = v_mentor;

  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;

  -- Atomic rate limit: fill remaining slots up to 20/min, then 21st must fail with P0429
  for v_i in (v_existing_dm + 1)..20 loop
    perform public.mod_insert_chat_message('dm', v_thread, v_student, 'dm rate slot ' || v_i);
  end loop;

  begin
    perform public.mod_insert_chat_message('dm', v_thread, v_student, 'dm rate slot 21');
    raise exception 'FAIL: 21st DM in 60s bypassed rate limit';
  exception when sqlstate 'P0429' then
    v_log := v_log || ' | dm-rate-limit PASS';
  end;

  for v_i in (v_existing_group + 1)..20 loop
    perform public.mod_insert_chat_message('group', v_group, v_student, 'group rate slot ' || v_i);
  end loop;

  begin
    perform public.mod_insert_chat_message('group', v_group, v_student, 'group rate slot 21');
    raise exception 'FAIL: 21st group message in 60s bypassed rate limit';
  exception when sqlstate 'P0429' then
    v_log := v_log || ' | group-rate-limit PASS';
  end;

  -- Phase B backward compatibility: direct authenticated INSERT still works until Phase D
  reset role;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_mentor::text, 'role', 'authenticated')::text, true);
  set local role authenticated;

  insert into public.chat_messages (thread_id, sender_id, text)
  values (v_thread, v_mentor, 'Phase B direct insert still allowed');
  v_log := v_log || ' | phase-b-direct-insert PASS';

  raise exception '025 PASS (all writes rolled back)%', v_log;
end;
$test$;
