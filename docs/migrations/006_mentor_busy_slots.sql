-- Migration 006: Mentor busy slots for Apple Calendar (EventKit) sync + default calendar_connected = false
-- Run in Supabase Dashboard -> SQL Editor -> New Query

-- 1. Default profiles.calendar_connected to false for new users
alter table public.profiles
  alter column calendar_connected set default false;

-- 2. Normalized UTC busy windows (stores timestamps only; never event titles or details)
create table if not exists public.mentor_busy_slots (
  id uuid default gen_random_uuid() primary key,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  start_at timestamptz not null,
  end_at timestamptz not null,
  created_at timestamptz not null default now(),
  check (end_at > start_at)
);

-- 3. Index for fast mentor slot filtering
create index if not exists idx_mentor_busy_slots_mentor_start
  on public.mentor_busy_slots (mentor_id, start_at);

-- 4. Enable RLS
alter table public.mentor_busy_slots enable row level security;

-- 5. RLS policies
drop policy if exists "Authenticated users can read approved mentor busy slots" on public.mentor_busy_slots;
create policy "Authenticated users can read approved mentor busy slots"
  on public.mentor_busy_slots for select
  to authenticated
  using (
    mentor_id = (select auth.uid())
    or public.is_admin()
    or exists (
      select 1
      from public.profiles p
      where p.id = mentor_busy_slots.mentor_id
        and p.status = 'approved'
    )
  );

drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
create policy "Mentors can insert own busy slots"
  on public.mentor_busy_slots for insert
  to authenticated
  with check (mentor_id = (select auth.uid()));

drop policy if exists "Mentors and admins can delete busy slots" on public.mentor_busy_slots;
create policy "Mentors and admins can delete busy slots"
  on public.mentor_busy_slots for delete
  to authenticated
  using (
    mentor_id = (select auth.uid())
    or public.is_admin()
  );
