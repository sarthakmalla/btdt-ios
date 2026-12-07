-- BTDT (Been There, Done That) — Supabase Postgres Schema
-- Run this in your Supabase Dashboard -> SQL Editor -> New Query

-- 1. PROFILES (extends auth.users)
create table if not exists public.profiles (
  id uuid references auth.users on delete cascade primary key,
  email text not null,
  full_name text not null default '',
  role text not null default 'student' check (role in ('student', 'mentor', 'admin')),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  home_country text default '',
  target_country text default '',
  target_university text default '',
  degree text default '',
  year text default '',
  bio text default '',
  languages text[] default '{}',
  aura integer not null default 0,
  is_online boolean not null default false,
  reply_minutes integer not null default 30,
  edu_verified boolean not null default false,
  edu_email text default '',
  student_id_url text,
  avatar_url text,
  created_at timestamptz not null default now()
);

-- 2. BOOKINGS
create table if not exists public.bookings (
  id uuid default gen_random_uuid() primary key,
  student_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  tier text not null check (tier in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge')),
  price_eur integer not null,
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'completed', 'cancelled')),
  scheduled_at timestamptz,
  notes text default '',
  created_at timestamptz not null default now()
);

-- 3. CHAT THREADS & MESSAGES
create table if not exists public.chat_threads (
  id uuid default gen_random_uuid() primary key,
  student_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  created_at timestamptz not null default now(),
  unique(student_id, mentor_id)
);

create table if not exists public.chat_messages (
  id uuid default gen_random_uuid() primary key,
  thread_id uuid references public.chat_threads(id) on delete cascade not null,
  sender_id uuid references public.profiles(id) on delete cascade not null,
  text text not null default '',
  image_url text,
  pdf_name text,
  pdf_url text,
  created_at timestamptz not null default now()
);

-- 4. RELOCATION KIT TASKS
create table if not exists public.kit_tasks (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete set null,
  phase text not null,
  title text not null,
  subtitle text default '',
  mentor_note text default '',
  is_done boolean not null default false,
  decision text not null default 'pending' check (decision in ('pending', 'accepted', 'declined')),
  created_at timestamptz not null default now()
);

-- 5. PEER GROUPS & APPROVALS
create table if not exists public.peer_groups (
  id uuid default gen_random_uuid() primary key,
  name text not null,
  university text not null,
  home_country text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.group_memberships (
  id uuid default gen_random_uuid() primary key,
  group_id uuid references public.peer_groups(id) on delete cascade not null,
  user_id uuid references public.profiles(id) on delete cascade not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique(group_id, user_id)
);

-- ==========================================
-- ROW LEVEL SECURITY (RLS)
-- ==========================================
alter table public.profiles enable row level security;
alter table public.bookings enable row level security;
alter table public.chat_threads enable row level security;
alter table public.chat_messages enable row level security;
alter table public.kit_tasks enable row level security;
alter table public.peer_groups enable row level security;
alter table public.group_memberships enable row level security;

-- Helper: check if current user is admin
create or replace function public.is_admin()
returns boolean as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$ language sql security definer;

-- Profiles policies
drop policy if exists "Public can view approved profiles" on public.profiles;
create policy "Public can view approved profiles"
  on public.profiles for select
  using (
    status = 'approved'
    or id = auth.uid()
    or public.is_admin()
    or exists (
      select 1 from public.bookings b
      where (b.student_id = profiles.id and b.mentor_id = auth.uid())
         or (b.mentor_id = profiles.id and b.student_id = auth.uid())
    )
    or exists (
      select 1 from public.chat_threads t
      where (t.student_id = profiles.id and t.mentor_id = auth.uid())
         or (t.mentor_id = profiles.id and t.student_id = auth.uid())
    )
  );

create policy "Users can insert own profile"
  on public.profiles for insert
  with check (id = auth.uid() or public.is_admin());

create policy "Users can update own profile, admins can update any"
  on public.profiles for update
  using (id = auth.uid() or public.is_admin());

-- Prevent non-admins from escalating to admin or approving themselves,
-- while allowing users to switch their own onboarding role between student and mentor.
create or replace function public.prevent_role_status_escalation()
returns trigger as $$
begin
  if not public.is_admin() and current_user not in ('postgres', 'service_role') then
    if new.status is distinct from old.status then
      raise exception 'Only admins can change status';
    end if;
    if new.role is distinct from old.role then
      if new.role not in ('student', 'mentor') then
        raise exception 'Only admins can assign admin role';
      end if;
      if new.role = 'mentor' then
        new.status := 'pending';
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer;

drop trigger if exists trg_prevent_role_status_escalation on public.profiles;
create trigger trg_prevent_role_status_escalation
  before update on public.profiles
  for each row execute function public.prevent_role_status_escalation();

-- Bookings policies
create policy "Users see own bookings, admins see all"
  on public.bookings for select
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

create policy "Students can create bookings"
  on public.bookings for insert
  with check (student_id = auth.uid());

create policy "Participants or admins can update bookings"
  on public.bookings for update
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

-- Chat policies
create policy "Thread participants can view threads"
  on public.chat_threads for select
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

create policy "Thread participants can create threads"
  on public.chat_threads for insert
  with check (student_id = auth.uid() or mentor_id = auth.uid());

create policy "Thread participants can view messages"
  on public.chat_messages for select
  using (
    exists (
      select 1 from public.chat_threads t
      where t.id = thread_id and (t.student_id = auth.uid() or t.mentor_id = auth.uid())
    ) or public.is_admin()
  );

drop policy if exists "Thread participants can send messages" on public.chat_messages;
create policy "Thread participants can send messages"
  on public.chat_messages for insert
  with check (
    sender_id = auth.uid()
    and exists (
      select 1 from public.chat_threads t
      where t.id = thread_id and (t.student_id = auth.uid() or t.mentor_id = auth.uid())
    )
  );

-- Group memberships policies
create policy "Users see own memberships, admins see all"
  on public.group_memberships for select
  using (user_id = auth.uid() or public.is_admin());

create policy "Users can request to join a group"
  on public.group_memberships for insert
  with check (user_id = auth.uid());

create policy "Admins can approve or reject group memberships"
  on public.group_memberships for update
  using (public.is_admin());

-- Peer groups policies
create policy "Anyone can view peer groups"
  on public.peer_groups for select
  using (true);

create policy "Admins can manage peer groups"
  on public.peer_groups for all
  using (public.is_admin());

-- Kit tasks policies
create policy "Users see own kit tasks"
  on public.kit_tasks for select
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

create policy "Users and mentors can insert kit tasks"
  on public.kit_tasks for insert
  with check (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

create policy "Users and mentors can update kit tasks"
  on public.kit_tasks for update
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

-- Auto-create public.profiles row whenever a new auth user signs up (Email, Google, Apple, or Dashboard)
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, email, full_name, role, status)
  values (
    new.id,
    coalesce(new.email, ''),
    coalesce(new.raw_user_meta_data->>'full_name', split_part(coalesce(new.email, ''), '@', 1)),
    'student',
    'pending'
  )
  on conflict (id) do nothing;
  return new;
end;
$$ language plpgsql security definer;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Schema & table grants for Supabase anon/authenticated roles
grant usage on schema public to anon, authenticated;
grant select, insert, update on all tables in schema public to anon, authenticated;
