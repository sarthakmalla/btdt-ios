-- Migration 005: Mentor reviews & Bayesian-damped Aura recalculation
-- Run in Supabase Dashboard -> SQL Editor -> New Query
-- Formula (Option B - Bayesian damped):
--   0 reviews -> aura = 0
--   N >= 1    -> round(((sum(rating) + 22.5) / (count(*) + 3)) * 10)::int  (prior: 3 x 7.5/10)

-- 1. Mentor reviews table (1 review per completed booking, students only)
create table if not exists public.mentor_reviews (
  id uuid default gen_random_uuid() primary key,
  booking_id uuid references public.bookings(id) on delete cascade not null unique,
  student_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  rating smallint not null check (rating between 1 and 10),
  comment text not null default '' check (char_length(comment) <= 600),
  created_at timestamptz not null default now(),
  check (student_id <> mentor_id)
);

-- 2. Indexes for mentor review feeds, trigger aggregation, and student lookup
create index if not exists idx_mentor_reviews_mentor_created
  on public.mentor_reviews (mentor_id, created_at desc);

create index if not exists idx_mentor_reviews_student
  on public.mentor_reviews (student_id);

-- 3. Enable RLS
alter table public.mentor_reviews enable row level security;

-- 4. RLS policies
drop policy if exists "Authenticated users can read mentor reviews" on public.mentor_reviews;
create policy "Authenticated users can read mentor reviews"
  on public.mentor_reviews for select
  to authenticated
  using (
    student_id = (select auth.uid())
    or mentor_id = (select auth.uid())
    or public.is_admin()
    or exists (
      select 1
      from public.profiles p
      where p.id = mentor_reviews.mentor_id
        and p.status = 'approved'
    )
  );

drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;
create policy "Students can review completed bookings once"
  on public.mentor_reviews for insert
  to authenticated
  with check (
    student_id = (select auth.uid())
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles p
      where p.id = (select auth.uid())
        and p.role = 'student'
    )
    and exists (
      select 1
      from public.bookings b
      where b.id = booking_id
        and b.student_id = (select auth.uid())
        and b.mentor_id = mentor_reviews.mentor_id
        and b.status = 'completed'
    )
  );

drop policy if exists "Admins can delete mentor reviews" on public.mentor_reviews;
create policy "Admins can delete mentor reviews"
  on public.mentor_reviews for delete
  to authenticated
  using (public.is_admin());

-- 5. SECURITY DEFINER trigger to recalculate profiles.aura on review changes
-- Runs as table/function owner (postgres), satisfying prevent_role_status_escalation().
create or replace function public.sync_mentor_aura_from_reviews()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  target_mentor_id uuid;
  review_count bigint;
  rating_sum numeric;
  computed_aura integer;
begin
  for target_mentor_id in
    select distinct mid
    from (
      values
        (case when tg_op in ('INSERT', 'UPDATE') then new.mentor_id else null end),
        (case when tg_op in ('DELETE', 'UPDATE') then old.mentor_id else null end)
    ) as t(mid)
    where mid is not null
  loop
    select count(*), coalesce(sum(rating)::numeric, 0)
      into review_count, rating_sum
    from public.mentor_reviews
    where mentor_id = target_mentor_id;

    if review_count = 0 then
      computed_aura := 0;
    else
      computed_aura := least(
        100,
        greatest(
          0,
          round(((rating_sum + 22.5) / (review_count::numeric + 3.0)) * 10.0)::integer
        )
      );
    end if;

    update public.profiles
      set aura = computed_aura
    where id = target_mentor_id;
  end loop;

  return null;
end;
$$;

revoke all on function public.sync_mentor_aura_from_reviews() from public;

drop trigger if exists trg_sync_mentor_aura_from_reviews on public.mentor_reviews;
create trigger trg_sync_mentor_aura_from_reviews
  after insert or update or delete on public.mentor_reviews
  for each row execute function public.sync_mentor_aura_from_reviews();
