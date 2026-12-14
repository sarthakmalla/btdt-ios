-- Migration 020: Enforce booking self-party & overlap integrity, non-instant completion
-- (trigger-managed completed_at), mentor_busy_slots <= 12h duration, create_booking() RPC,
-- and verified post-completion mentor_reviews INSERT.
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- Design note (double-booking protection):
-- Uses per-mentor pg_advisory_xact_lock(hashtextextended(mentor_id::text, 0)) inside
-- enforce_booking_integrity() and create_booking() so overlapping checks across BOTH
-- public.bookings (pending/confirmed) AND public.mentor_busy_slots execute atomically
-- for both direct REST INSERTs and RPC callers, without requiring btree_gist.
-- Async Q&A permits scheduled_at IS NULL; timed tiers ('1-on-1 Video Call' = 30m,
-- 'Airport Concierge' = 60m) require future scheduled_at and non-instant completion.

-- 1. Self-party CHECK constraints on bookings and chat_threads.
alter table public.bookings
  drop constraint if exists bookings_student_ne_mentor_chk;
alter table public.bookings
  add constraint bookings_student_ne_mentor_chk check (student_id <> mentor_id);

alter table public.chat_threads
  drop constraint if exists chat_threads_student_ne_mentor_chk;
alter table public.chat_threads
  add constraint chat_threads_student_ne_mentor_chk check (student_id <> mentor_id);

-- 2. Add trigger-managed completed_at on bookings + overlap lookup index.
alter table public.bookings
  add column if not exists completed_at timestamptz;

update public.bookings
  set completed_at = coalesce(scheduled_at, created_at)
where status = 'completed'
  and completed_at is null;

create index if not exists idx_bookings_mentor_active_scheduled
  on public.bookings (mentor_id, scheduled_at)
  where status in ('pending', 'confirmed') and scheduled_at is not null;

-- 3. Bound mentor_busy_slots duration to > 0 and <= 12 hours.
alter table public.mentor_busy_slots
  drop constraint if exists mentor_busy_slots_max_duration_chk;
alter table public.mentor_busy_slots
  add constraint mentor_busy_slots_max_duration_chk
  check (end_at > start_at and end_at <= start_at + interval '12 hours');

-- 4. Harden enforce_booking_integrity() with future schedule check, advisory-locked
--    cross-table overlap detection, non-instant completion, and trigger-managed completed_at.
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

drop trigger if exists trg_enforce_booking_integrity on public.bookings;
create trigger trg_enforce_booking_integrity
  before insert or update on public.bookings
  for each row execute function public.enforce_booking_integrity();

-- 5. Transactional create_booking() RPC (SECURITY INVOKER so caller RLS + trigger apply).
create or replace function public.create_booking(
  p_mentor_id uuid,
  p_tier text,
  p_scheduled_at timestamptz default null,
  p_slot_label text default '',
  p_notes text default '',
  p_price_eur integer default 0
)
returns public.bookings
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_student_id uuid := (select auth.uid());
  v_booking public.bookings;
begin
  if v_student_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_mentor_id::text, 0));

  insert into public.bookings (
    student_id,
    mentor_id,
    tier,
    price_eur,
    status,
    scheduled_at,
    slot_label,
    notes
  )
  values (
    v_student_id,
    p_mentor_id,
    p_tier,
    coalesce(p_price_eur, 0),
    'pending',
    p_scheduled_at,
    coalesce(p_slot_label, ''),
    coalesce(p_notes, '')
  )
  returning * into v_booking;

  return v_booking;
end;
$$;

revoke execute on function public.create_booking(uuid, text, timestamptz, text, text, integer) from public, anon;
grant execute on function public.create_booking(uuid, text, timestamptz, text, text, integer) to authenticated, service_role;

-- 6. Harden mentor_reviews INSERT: require approved student, approved mentor,
--    and completed booking with completed_at < now(). (Keeps 1..10 rating scale matching iOS UI.)
drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;
create policy "Students can review completed bookings once"
  on public.mentor_reviews for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and student_id = (select auth.uid())
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles p
      where p.id = (select auth.uid())
        and p.role = 'student'
    )
    and exists (
      select 1
      from public.profiles mp
      where mp.id = mentor_reviews.mentor_id
        and mp.role = 'mentor'
        and mp.status = 'approved'
    )
    and exists (
      select 1
      from public.bookings b
      where b.id = booking_id
        and b.student_id = (select auth.uid())
        and b.mentor_id = mentor_reviews.mentor_id
        and b.status = 'completed'
        and b.completed_at is not null
        and b.completed_at < now()
    )
  );
