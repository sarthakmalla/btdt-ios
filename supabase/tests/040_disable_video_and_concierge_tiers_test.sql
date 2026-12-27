-- Negative B-tests for Migration 040 (F-24 Bundle 1 / 2C: Async Q&A only in Beta).
-- Safe to run in CI / STAGING ONLY: wrapped in BEGIN ... ROLLBACK.

begin;

do $$
declare
  v_student  uuid := gen_random_uuid();
  v_mentor   uuid := gen_random_uuid();
  v_slot     timestamptz := now() + interval '4 days';
  v_calls    boolean;
  v_pickup   boolean;
  v_blocked  boolean;
  v_sqlstate text;
  v_booking  public.bookings;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true);

  insert into auth.users (id, email)
  values
    (v_student, 'stu040@example.test'),
    (v_mentor,  'men040@example.test')
  on conflict (id) do nothing;

  insert into public.profiles (id, email, full_name, role, status, accept_async)
  values
    (v_student, 'stu040@example.test', 'Student 040', 'student', 'approved', true),
    (v_mentor,  'men040@example.test', 'Mentor 040',  'mentor',  'approved', true)
  on conflict (id) do update
    set role = excluded.role,
        status = excluded.status,
        accept_async = excluded.accept_async;

  -- 1. New profiles default accept_calls & accept_pickup to false
  select accept_calls, accept_pickup into v_calls, v_pickup
  from public.profiles where id = v_mentor;
  if v_calls is distinct from false or v_pickup is distinct from false then
    raise exception 'FAIL 040-1: expected accept_calls/accept_pickup default false, got % / %', v_calls, v_pickup;
  end if;

  -- 2. mod_create_booking rejects '1-on-1 Video Call' and 'Airport Concierge' (22023)
  v_blocked := false;
  v_sqlstate := null;
  begin
    perform public.mod_create_booking(v_student, v_mentor, '1-on-1 Video Call', v_slot, 'Mon 10:00', 'Video', 0);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '22023' then
    raise exception 'FAIL 040-2a: Video Call allowed via mod_create_booking (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  v_blocked := false;
  v_sqlstate := null;
  begin
    perform public.mod_create_booking(v_student, v_mentor, 'Airport Concierge', v_slot, 'Mon 10:00', 'Pickup', 0);
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '22023' then
    raise exception 'FAIL 040-2b: Airport Concierge allowed via mod_create_booking (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- 3. Direct pending INSERT of Video Call also rejected by trigger (22023)
  v_blocked := false;
  v_sqlstate := null;
  begin
    insert into public.bookings (student_id, mentor_id, tier, price_eur, status, scheduled_at, slot_label, notes)
    values (v_student, v_mentor, '1-on-1 Video Call', 0, 'pending', v_slot, 'Mon 10:00', 'Direct');
  exception when others then
    v_blocked := true;
    get stacked diagnostics v_sqlstate = returned_sqlstate;
  end;
  if not v_blocked or v_sqlstate <> '22023' then
    raise exception 'FAIL 040-3: pending Video Call allowed by trigger (blocked=%, sqlstate=%)', v_blocked, v_sqlstate;
  end if;

  -- 4. Happy path: Async Q&A succeeds via mod_create_booking
  v_booking := public.mod_create_booking(v_student, v_mentor, 'Async Q&A', v_slot, 'Mon 10:00', 'Visa Q&A', 0);
  if v_booking.id is null or v_booking.tier <> 'Async Q&A' or v_booking.price_eur <> 0 then
    raise exception 'FAIL 040-4: Async Q&A happy path failed';
  end if;

  raise notice 'B-040 PASS (all writes rolled back)';
end;
$$;

rollback;
