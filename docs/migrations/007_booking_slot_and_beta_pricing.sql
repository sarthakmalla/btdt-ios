-- Migration 007: Separate booking slot_label + scheduled_at from topic notes, and enforce €0 Free Beta pricing
-- Run in Supabase Dashboard -> SQL Editor -> New Query

-- 1. Separate human-readable slot label from student topic notes
alter table public.bookings
  add column if not exists slot_label text not null default '';

alter table public.bookings
  drop constraint if exists bookings_price_eur_nonnegative;

alter table public.bookings
  add constraint bookings_price_eur_nonnegative check (price_eur >= 0);

-- 2. Index scheduled bookings per mentor
create index if not exists idx_bookings_mentor_scheduled_at
  on public.bookings (mentor_id, scheduled_at);

-- 3. Update booking integrity trigger for Free Beta (no payment processor enabled yet)
create or replace function public.enforce_booking_integrity()
returns trigger as $$
begin
  if tg_op = 'INSERT' then
    if new.tier not in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge') then
      raise exception 'Unsupported booking tier';
    end if;
    -- Free Beta: no payment is collected, so client bookings must record 0 EUR
    if not public.is_admin() and current_user not in ('postgres', 'service_role') then
      new.price_eur := 0;
      new.status := 'pending';
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
    end if;
  elsif tg_op = 'UPDATE' then
    if not public.is_admin() and current_user not in ('postgres', 'service_role') then
      if new.student_id is distinct from old.student_id
         or new.mentor_id is distinct from old.mentor_id
         or new.tier is distinct from old.tier
         or new.price_eur is distinct from old.price_eur
         or new.scheduled_at is distinct from old.scheduled_at
         or new.slot_label is distinct from old.slot_label
         or new.notes is distinct from old.notes then
        raise exception 'Booking parties, schedule, topic, tier, and price cannot be modified';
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
        end if;
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;
