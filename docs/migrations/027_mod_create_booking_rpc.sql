-- Migration 027: Service-role-only moderated booking creation RPC + mentor toggle & rate-limit hardening (Phase E1)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- What this migration enforces:
--   1. Adds composite (student_id, created_at desc) index on public.bookings for fast
--      per-student hourly rate-limit lookups.
--   2. Hardens public.enforce_booking_integrity() centrally so ALL booking INSERT paths
--      (direct REST, create_booking, and mod_create_booking) enforce the mentor's active
--      service toggle (accept_async / accept_calls / accept_pickup) when creating a
--      pending or confirmed booking.
--   3. Adds public.mod_create_booking(...) SECURITY DEFINER RPC callable strictly by
--      service_role (REVOKE ALL FROM PUBLIC, anon, authenticated; GRANT EXECUTE TO service_role).
--   4. Re-enforces all caller & integrity checks bypassed when running under service_role:
--      - Defense-in-depth auth.role() guard (strictly 'service_role' JWT claim only).
--      - Non-null student_id/mentor_id and student_id <> mentor_id (no self-booking).
--      - Valid booking tier ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge').
--      - Free Beta price_eur = 0 check; always inserts price_eur = 0, status = 'pending',
--        completed_at = null.
--      - Timed-tier non-null & future scheduled_at checks (matching enforce_booking_integrity).
--      - Text length bounds (<= 1000 chars on slot_label and notes).
--      - Approved caller (public.is_approved(p_student_id)), approved mentor
--        (role = 'mentor' and status = 'approved' in public.profiles), and mentor service
--        toggle (accept_async / accept_calls / accept_pickup).
--      - Atomic per-student rate limit (10 bookings / 60 minutes, SQLSTATE P0429) serialized
--        with pg_advisory_xact_lock('mod_create_booking:student:<id>') acquired strictly
--        before the mentor overlap lock (deadlock-free lock hierarchy).
--      - Existing bookings CHECK constraints and trg_enforce_booking_integrity overlap
--        checks against public.bookings and public.mentor_busy_slots (SQLSTATE 23P01)
--        continue to execute on INSERT.
--   5. Does NOT revoke direct INSERT on public.bookings or drop "Students can create bookings"
--      yet (deferred to Phase E2 after iOS clients adopt the create-booking Edge Function
--      with verified adoption >=95% active sessions or zero active pre-E2 builds).

-- ==========================================
-- 1. RATE-LIMIT SUPPORT INDEX
-- ==========================================
create index if not exists idx_bookings_student_created
  on public.bookings (student_id, created_at desc);

-- ==========================================
-- 2. CENTRAL MENTOR SERVICE-TOGGLE GUARD IN enforce_booking_integrity()
-- ==========================================
create or replace function public.enforce_booking_integrity()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
  v_slot_duration interval := case
    when new.tier = 'Airport Concierge' then interval '60 minutes'
    else interval '30 minutes'
  end;
  v_new_range tstzrange;
begin
  if tg_op = 'INSERT' then
    if new.tier not in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge') then
      raise exception 'Unsupported booking tier';
    end if;

    if restricted then
      -- Free Beta: no payment is collected, so client bookings must record 0 EUR
      if coalesce(new.price_eur, 0) <> 0 then
        raise exception 'Free Beta: bookings must be created with price_eur = 0';
      end if;
      new.price_eur := 0;
      new.status := 'pending';
      new.completed_at := null;

      if new.tier in ('1-on-1 Video Call', 'Airport Concierge') then
        if new.scheduled_at is null then
          raise exception 'Timed bookings require a scheduled_at timestamp';
        end if;
        if new.scheduled_at <= now() then
          raise exception 'Booking scheduled_at must be in the future';
        end if;
      elsif new.scheduled_at is not null and new.scheduled_at <= now() then
        raise exception 'Booking scheduled_at must be in the future';
      end if;
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
      if new.status = 'completed' and new.completed_at is null then
        new.completed_at := now();
      end if;
    end if;

    -- Enforce mentor service toggle centrally across all INSERT paths (direct REST, create_booking, mod_create_booking).
    if new.status in ('pending', 'confirmed') then
      if not exists (
        select 1
        from public.profiles mp
        where mp.id = new.mentor_id
          and (
            (new.tier = 'Async Q&A' and mp.accept_async)
            or (new.tier = '1-on-1 Video Call' and mp.accept_calls)
            or (new.tier = 'Airport Concierge' and mp.accept_pickup)
          )
      ) then
        raise exception 'Mentor is not accepting bookings for tier %', new.tier
          using errcode = '22023';
      end if;
    end if;

    -- Atomic per-mentor overlap protection against active bookings and busy slots.
    if new.scheduled_at is not null and new.status in ('pending', 'confirmed') then
      perform pg_advisory_xact_lock(hashtextextended(new.mentor_id::text, 0));

      v_new_range := tstzrange(new.scheduled_at, new.scheduled_at + v_slot_duration, '[)');

      if exists (
        select 1
        from public.bookings b
        where b.mentor_id = new.mentor_id
          and b.status in ('pending', 'confirmed')
          and b.scheduled_at is not null
          and tstzrange(
                b.scheduled_at,
                b.scheduled_at + (case when b.tier = 'Airport Concierge' then interval '60 minutes' else interval '30 minutes' end),
                '[)'
              ) && v_new_range
      ) then
        raise exception 'Requested time overlaps an existing booking for this mentor'
          using errcode = '23P01';
      end if;

      if exists (
        select 1
        from public.mentor_busy_slots s
        where s.mentor_id = new.mentor_id
          and tstzrange(s.start_at, s.end_at, '[)') && v_new_range
      ) then
        raise exception 'Requested time overlaps a mentor busy slot'
          using errcode = '23P01';
      end if;
    end if;

  elsif tg_op = 'UPDATE' then
    if restricted then
      if new.student_id is distinct from old.student_id
         or new.mentor_id is distinct from old.mentor_id
         or new.tier is distinct from old.tier
         or new.price_eur is distinct from old.price_eur
         or new.scheduled_at is distinct from old.scheduled_at
         or new.slot_label is distinct from old.slot_label
         or new.notes is distinct from old.notes
         or new.completed_at is distinct from old.completed_at then
        raise exception 'Booking parties, schedule, topic, tier, price, and completion time cannot be modified';
      end if;
      if new.status is distinct from old.status then
        if auth.uid() = old.student_id then
          if old.status not in ('pending', 'confirmed') or new.status <> 'cancelled' then
            raise exception 'Students may only cancel pending or confirmed bookings';
          end if;
        elsif auth.uid() = old.mentor_id then
          if old.status = 'pending' and new.status not in ('confirmed', 'cancelled') then
            raise exception 'Pending bookings may only be confirmed or cancelled';
          elsif old.status = 'confirmed' and new.status not in ('completed', 'cancelled') then
            raise exception 'Confirmed bookings may only be completed or cancelled';
          elsif old.status in ('completed', 'cancelled') then
            raise exception 'Finalized bookings cannot transition to %', new.status;
          end if;

          if new.status = 'completed' then
            if old.tier in ('1-on-1 Video Call', 'Airport Concierge')
               and (old.scheduled_at is null or now() < old.scheduled_at) then
              raise exception 'Cannot complete a timed booking before its scheduled time';
            elsif old.scheduled_at is not null and now() < old.scheduled_at then
              raise exception 'Cannot complete a booking before its scheduled time';
            end if;
            new.completed_at := now();
          end if;
        else
          raise exception 'Only booking participants may change booking status';
        end if;
      end if;
    else
      if new.status = 'completed' and old.status is distinct from 'completed' and new.completed_at is null then
        new.completed_at := now();
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.enforce_booking_integrity() from public, anon, authenticated;

-- ==========================================
-- 3. SERVICE-ROLE-ONLY MODERATED BOOKING RPC
-- ==========================================
create or replace function public.mod_create_booking(
  p_student_id uuid,
  p_mentor_id uuid,
  p_tier text,
  p_scheduled_at timestamptz default null,
  p_slot_label text default '',
  p_notes text default '',
  p_price_eur integer default 0
)
returns public.bookings
language plpgsql
security definer
set search_path = public
as $$
declare
  v_max_per_hour constant integer := 10;
  v_slot_label   text;
  v_notes        text;
  v_recent_count integer;
  v_accept_async boolean;
  v_accept_calls boolean;
  v_accept_pickup boolean;
  v_booking      public.bookings;
begin
  -- Strict defense-in-depth JWT role guard (fail-closed even for direct SQL/owner calls without service_role JWT)
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: mod_create_booking is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_student_id is null or p_mentor_id is null then
    raise exception 'student_id and mentor_id are required'
      using errcode = '22023';
  end if;

  if p_student_id = p_mentor_id then
    raise exception 'Cannot book a session with yourself'
      using errcode = '22023';
  end if;

  if p_tier is null or p_tier not in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge') then
    raise exception 'Unsupported booking tier'
      using errcode = '22023';
  end if;

  -- Free Beta: mirror enforce_booking_integrity() restricted-caller price check
  if coalesce(p_price_eur, 0) <> 0 then
    raise exception 'Free Beta: bookings must be created with price_eur = 0'
      using errcode = '22023';
  end if;

  -- Mirror enforce_booking_integrity() restricted-caller schedule rules
  if p_tier in ('1-on-1 Video Call', 'Airport Concierge') then
    if p_scheduled_at is null then
      raise exception 'Timed bookings require a scheduled_at timestamp'
        using errcode = '22023';
    end if;
    if p_scheduled_at <= now() then
      raise exception 'Booking scheduled_at must be in the future'
        using errcode = '22023';
    end if;
  elsif p_scheduled_at is not null and p_scheduled_at <= now() then
    raise exception 'Booking scheduled_at must be in the future'
      using errcode = '22023';
  end if;

  v_slot_label := coalesce(p_slot_label, '');
  v_notes := coalesce(p_notes, '');

  if char_length(v_slot_label) > 1000 then
    raise exception 'slot_label exceeds maximum length (1000)'
      using errcode = '22023';
  end if;

  if char_length(v_notes) > 1000 then
    raise exception 'notes exceeds maximum length (1000)'
      using errcode = '22023';
  end if;

  -- Mirror "Students can create bookings" RLS checks (bypassed under service_role)
  if not public.is_approved(p_student_id) then
    raise exception 'Student is not approved'
      using errcode = '42501';
  end if;

  select mp.accept_async, mp.accept_calls, mp.accept_pickup
    into v_accept_async, v_accept_calls, v_accept_pickup
  from public.profiles mp
  where mp.id = p_mentor_id
    and mp.role = 'mentor'
    and mp.status = 'approved';

  if not found then
    raise exception 'Mentor is not an approved mentor'
      using errcode = '42501';
  end if;

  if (p_tier = 'Async Q&A' and not v_accept_async)
     or (p_tier = '1-on-1 Video Call' and not v_accept_calls)
     or (p_tier = 'Airport Concierge' and not v_accept_pickup) then
    raise exception 'Mentor is not accepting bookings for tier %', p_tier
      using errcode = '22023';
  end if;

  -- Atomic per-student hourly rate limit (lock acquired strictly BEFORE mentor overlap lock).
  perform pg_advisory_xact_lock(
    hashtextextended('mod_create_booking:student:' || p_student_id::text, 0)
  );

  select count(*)
    into v_recent_count
  from public.bookings b
  where b.student_id = p_student_id
    and b.created_at >= now() - interval '1 hour';

  if v_recent_count >= v_max_per_hour then
    raise exception 'Rate limit exceeded: maximum % bookings per hour', v_max_per_hour
      using errcode = 'P0429';
  end if;

  -- Same mentor advisory lock key as create_booking and trg_enforce_booking_integrity
  perform pg_advisory_xact_lock(hashtextextended(p_mentor_id::text, 0));

  insert into public.bookings (
    student_id,
    mentor_id,
    tier,
    price_eur,
    status,
    scheduled_at,
    completed_at,
    slot_label,
    notes
  )
  values (
    p_student_id,
    p_mentor_id,
    p_tier,
    0,
    'pending',
    p_scheduled_at,
    null,
    v_slot_label,
    v_notes
  )
  returning * into v_booking;

  return v_booking;
end;
$$;

revoke all on function public.mod_create_booking(uuid, uuid, text, timestamptz, text, text, integer)
  from public, anon, authenticated;
grant execute on function public.mod_create_booking(uuid, uuid, text, timestamptz, text, text, integer)
  to service_role;
