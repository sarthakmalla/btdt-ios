-- Migration 040: Bundle 1 / 2C — Disable Unimplemented Video Call & Airport Concierge Tiers
-- Per docs/PRODUCT_TRUTH.md (F-24 Bundle 1: Honest Free Beta 1A + Async Q&A only 2C):
--   1. Flip public.profiles.accept_calls & accept_pickup defaults to false and backfill existing rows.
--   2. Cancel any active ('pending' or 'confirmed') '1-on-1 Video Call' / 'Airport Concierge' bookings
--      (historical 'completed'/'cancelled' rows remain valid in the table CHECK constraint).
--   3. Lock public.mod_create_booking() and public.enforce_booking_integrity() to reject active
--      non-'Async Q&A' bookings during Beta (SQLSTATE 22023).

-- =====================================================================
-- 1. Flip defaults & backfill mentor service toggles
-- =====================================================================
alter table public.profiles alter column accept_calls set default false;
alter table public.profiles alter column accept_pickup set default false;

update public.profiles
set
  accept_calls = false,
  accept_pickup = false
where accept_calls = true
   or accept_pickup = true;

-- =====================================================================
-- 2. Cancel lingering active Video Call / Airport Concierge bookings
-- =====================================================================
update public.bookings
set status = 'cancelled'
where tier in ('1-on-1 Video Call', 'Airport Concierge')
  and status in ('pending', 'confirmed');

-- =====================================================================
-- 3. Enforce Async Q&A only for active bookings in trigger + RPC
-- =====================================================================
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

    if new.status in ('pending', 'confirmed') and new.tier <> 'Async Q&A' then
      raise exception 'Booking tier % is not available during Beta', new.tier
        using errcode = '22023';
    end if;

    if restricted then
      if coalesce(new.price_eur, 0) <> 0 then
        raise exception 'Free Beta: bookings must be created with price_eur = 0';
      end if;
      new.price_eur := 0;
      new.status := 'pending';
      new.completed_at := null;

      if new.tier <> 'Async Q&A' then
        raise exception 'Booking tier % is not available during Beta', new.tier
          using errcode = '22023';
      end if;

      if new.scheduled_at is not null and new.scheduled_at <= now() then
        raise exception 'Booking scheduled_at must be in the future';
      end if;
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
      if new.status = 'completed' and new.completed_at is null then
        new.completed_at := now();
      end if;
    end if;

    if new.status in ('pending', 'confirmed') then
      if not exists (
        select 1
        from public.profiles mp
        where mp.id = new.mentor_id
          and new.tier = 'Async Q&A'
          and mp.accept_async
      ) then
        raise exception 'Mentor is not accepting bookings for tier %', new.tier
          using errcode = '22023';
      end if;
    end if;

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
      if new.id is distinct from old.id
         or new.created_at is distinct from old.created_at
         or new.student_id is distinct from old.student_id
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
  v_max_per_hour  constant integer := 10;
  v_slot_label    text;
  v_notes         text;
  v_recent_count  integer;
  v_accept_async  boolean;
  v_booking       public.bookings;
begin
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

  if p_tier is null or p_tier <> 'Async Q&A' then
    raise exception 'Unsupported booking tier'
      using errcode = '22023';
  end if;

  if coalesce(p_price_eur, 0) <> 0 then
    raise exception 'Free Beta: bookings must be created with price_eur = 0'
      using errcode = '22023';
  end if;

  if p_scheduled_at is not null and p_scheduled_at <= now() then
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

  if not public.is_approved(p_student_id) then
    raise exception 'Student is not approved'
      using errcode = '42501';
  end if;

  select mp.accept_async
    into v_accept_async
  from public.profiles mp
  where mp.id = p_mentor_id
    and mp.role = 'mentor'
    and mp.status = 'approved';

  if not found then
    raise exception 'Mentor is not an approved mentor'
      using errcode = '42501';
  end if;

  if not v_accept_async then
    raise exception 'Mentor is not accepting bookings for tier %', p_tier
      using errcode = '22023';
  end if;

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

revoke all on function public.mod_create_booking(uuid, uuid, text, timestamptz, text, text, integer) from public, anon, authenticated;
grant execute on function public.mod_create_booking(uuid, uuid, text, timestamptz, text, text, integer) to service_role;
