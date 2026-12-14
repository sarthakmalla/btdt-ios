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
  last_online_at timestamptz,
  reply_minutes integer not null default 30,
  edu_verified boolean not null default false,
  edu_email text default '',
  student_id_url text,
  avatar_url text,
  student_stage text default 'Applying',
  accept_async boolean not null default true,
  accept_calls boolean not null default true,
  accept_pickup boolean not null default true,
  available_days text[] default array['Mon','Tue','Wed','Thu','Fri'],
  available_start text default '10:30',
  available_end text default '18:00',
  available_tz text,
  calendar_connected boolean not null default true,
  created_at timestamptz not null default now()
);

-- Safe additive migrations for existing deployments
alter table public.profiles add column if not exists student_stage text default 'Applying';
alter table public.profiles add column if not exists accept_async boolean not null default true;
alter table public.profiles add column if not exists accept_calls boolean not null default true;
alter table public.profiles add column if not exists accept_pickup boolean not null default true;
alter table public.profiles add column if not exists available_days text[] default array['Mon','Tue','Wed','Thu','Fri'];
alter table public.profiles add column if not exists available_start text default '10:30';
alter table public.profiles add column if not exists available_end text default '18:00';
alter table public.profiles add column if not exists available_tz text;
alter table public.profiles add column if not exists calendar_connected boolean not null default true;
alter table public.profiles add column if not exists last_online_at timestamptz;

-- 2. BOOKINGS
create table if not exists public.bookings (
  id uuid default gen_random_uuid() primary key,
  student_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  tier text not null check (tier in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge')),
  price_eur integer not null default 0 check (price_eur >= 0),
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'completed', 'cancelled')),
  scheduled_at timestamptz,
  slot_label text not null default '',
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
$$ language sql security definer set search_path = public;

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

drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  with check (
    (id = auth.uid() and role = 'student' and status = 'pending' and edu_verified = false and aura = 0)
    or public.is_admin()
  );

-- One verified edu_email per account (case-insensitive)
create unique index if not exists uq_profiles_verified_edu_email
  on public.profiles (lower(edu_email))
  where edu_verified = true;

drop policy if exists "Users can update own profile, admins can update any" on public.profiles;
create policy "Users can update own profile, admins can update any"
  on public.profiles for update
  using (id = auth.uid() or public.is_admin())
  with check (id = auth.uid() or public.is_admin());

-- Prevent non-admins from escalating role/status/verification/aura,
-- while allowing active/pending users to switch onboarding role between student and mentor.
-- Note: Do NOT check `current_user` here — inside a SECURITY DEFINER function owned by
-- `postgres`, `current_user` always resolves to `'postgres'` regardless of the caller.
-- Use `auth.role()` for JWT/service_role/direct-SQL detection and `pg_trigger_depth() > 1`
-- for nested internal triggers (e.g. sync_mentor_aura_from_reviews()).
create or replace function public.prevent_role_status_escalation()
returns trigger as $$
declare
  jwt_role text := coalesce(auth.role(), '');
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role')
     or public.is_admin() then
    return new;
  end if;

  if new.status is distinct from old.status then
    raise exception 'Only admins can change status';
  end if;
  if new.edu_verified is distinct from old.edu_verified then
    raise exception 'Only admins can verify academic status';
  end if;
  if new.aura is distinct from old.aura then
    raise exception 'Only admins or system can modify aura';
  end if;
  if new.edu_email is distinct from old.edu_email then
    new.edu_verified := false;
  end if;
  if new.role is distinct from old.role then
    if old.status = 'rejected' then
      raise exception 'Rejected accounts cannot change role';
    end if;
    if new.role not in ('student', 'mentor') then
      raise exception 'Only admins can assign admin role';
    end if;
    if new.role = 'mentor' then
      new.status := 'pending';
    end if;
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_prevent_role_status_escalation on public.profiles;
create trigger trg_prevent_role_status_escalation
  before update on public.profiles
  for each row execute function public.prevent_role_status_escalation();

-- Bookings policies & integrity
drop policy if exists "Users see own bookings, admins see all" on public.bookings;
create policy "Users see own bookings, admins see all"
  on public.bookings for select
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Students can create bookings" on public.bookings;
create policy "Students can create bookings"
  on public.bookings for insert
  with check (student_id = auth.uid() and student_id <> mentor_id);

drop policy if exists "Participants or admins can update bookings" on public.bookings;
create policy "Participants or admins can update bookings"
  on public.bookings for update
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin())
  with check (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

-- Restricted callers = top-level trigger + untrusted JWT role (anything other than direct SQL '' or 'service_role') + not admin
-- (same fail-closed allow-list pattern as prevent_role_status_escalation; never use current_user here).
create or replace function public.enforce_booking_integrity()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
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
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
    end if;
  elsif tg_op = 'UPDATE' then
    if restricted then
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
        else
          raise exception 'Only booking participants may change booking status';
        end if;
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_enforce_booking_integrity on public.bookings;
create trigger trg_enforce_booking_integrity
  before insert or update on public.bookings
  for each row execute function public.enforce_booking_integrity();

-- Chat policies
drop policy if exists "Thread participants can view threads" on public.chat_threads;
create policy "Thread participants can view threads"
  on public.chat_threads for select
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Thread participants can create threads" on public.chat_threads;
create policy "Thread participants can create threads"
  on public.chat_threads for insert
  with check (
    student_id <> mentor_id
    and (
      student_id = auth.uid()
      or (
        mentor_id = auth.uid()
        and exists (
          select 1 from public.profiles p where p.id = auth.uid() and p.role in ('mentor', 'admin')
        )
      )
      or public.is_admin()
    )
  );

drop policy if exists "Thread participants can view messages" on public.chat_messages;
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
drop policy if exists "Users see own memberships, admins see all" on public.group_memberships;
create policy "Users see own memberships, admins see all"
  on public.group_memberships for select
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists "Users can request to join a group" on public.group_memberships;
create policy "Users can request to join a group"
  on public.group_memberships for insert
  with check (user_id = auth.uid() and status = 'pending');

drop policy if exists "Users can re-request group join after rejection" on public.group_memberships;
create policy "Users can re-request group join after rejection"
  on public.group_memberships for update
  using (user_id = auth.uid() and status = 'rejected')
  with check (user_id = auth.uid() and status = 'pending');

drop policy if exists "Admins can approve or reject group memberships" on public.group_memberships;
create policy "Admins can approve or reject group memberships"
  on public.group_memberships for update
  using (public.is_admin())
  with check (public.is_admin());

-- Peer groups policies
drop policy if exists "Anyone can view peer groups" on public.peer_groups;
create policy "Anyone can view peer groups"
  on public.peer_groups for select
  using (true);

drop policy if exists "Admins can manage peer groups" on public.peer_groups;
create policy "Admins can manage peer groups"
  on public.peer_groups for all
  using (public.is_admin())
  with check (public.is_admin());

-- Kit tasks policies
drop policy if exists "Users see own kit tasks" on public.kit_tasks;
create policy "Users see own kit tasks"
  on public.kit_tasks for select
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Users and mentors can insert kit tasks" on public.kit_tasks;
create policy "Users and mentors can insert kit tasks"
  on public.kit_tasks for insert
  with check (
    user_id = auth.uid()
    or public.is_admin()
    or (
      mentor_id = auth.uid()
      and (
        exists (select 1 from public.chat_threads t where t.mentor_id = auth.uid() and t.student_id = user_id)
        or exists (select 1 from public.bookings b where b.mentor_id = auth.uid() and b.student_id = user_id)
      )
    )
  );

drop policy if exists "Users and mentors can update kit tasks" on public.kit_tasks;
create policy "Users and mentors can update kit tasks"
  on public.kit_tasks for update
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin())
  with check (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Users and mentors can delete kit tasks" on public.kit_tasks;
create policy "Users and mentors can delete kit tasks"
  on public.kit_tasks for delete
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

-- Auto-create public.profiles row whenever a new auth user signs up (Email, Google, Apple, or Dashboard)
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, email, full_name, role, status, home_country)
  values (
    new.id,
    coalesce(new.email, ''),
    coalesce(
      nullif(new.raw_user_meta_data->>'full_name', ''),
      nullif(new.raw_user_meta_data->>'name', ''),
      split_part(coalesce(new.email, ''), '@', 1)
    ),
    'student',
    'pending',
    coalesce(new.raw_user_meta_data->>'home_country', '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Schema & table grants for Supabase anon/authenticated roles
grant usage on schema public to anon, authenticated;
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
grant select, insert, update on all tables in schema public to authenticated;
grant delete on public.kit_tasks to authenticated;

-- Function EXECUTE privileges (Supabase grants EXECUTE to anon by default)
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;
revoke execute on function public.enforce_booking_integrity() from public, anon, authenticated;
revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- Private storage bucket policies (mentor-ids, chat-attachments) and public avatars
insert into storage.buckets (id, name, public) values ('mentor-ids', 'mentor-ids', false) on conflict (id) do update set public = false;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('chat-attachments', 'chat-attachments', false, 15728640, array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update set
  public = true,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Users upload own mentor ID, admins read all" on storage.objects;
create policy "Users upload own mentor ID, admins read all"
  on storage.objects for select
  using (bucket_id = 'mentor-ids' and (auth.uid()::text = split_part(name, '.', 1) or public.is_admin()));

drop policy if exists "Users insert own mentor ID" on storage.objects;
create policy "Users insert own mentor ID"
  on storage.objects for insert
  with check (bucket_id = 'mentor-ids' and auth.uid()::text = split_part(name, '.', 1));

drop policy if exists "Users update own mentor ID" on storage.objects;
create policy "Users update own mentor ID"
  on storage.objects for update
  using (bucket_id = 'mentor-ids' and auth.uid()::text = split_part(name, '.', 1));

drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
create policy "Authenticated users upload chat attachments"
  on storage.objects for insert
  with check (bucket_id = 'chat-attachments' and auth.uid()::text = (storage.foldername(name))[1]);

drop policy if exists "Authenticated users read chat attachments" on storage.objects;
create policy "Authenticated users read chat attachments"
  on storage.objects for select
  using (
    bucket_id = 'chat-attachments'
    and (
      auth.uid()::text = (storage.foldername(name))[1]
      or public.is_admin()
      or exists (
        select 1
        from public.chat_messages m
        join public.chat_threads t on t.id = m.thread_id
        where (t.student_id = auth.uid() or t.mentor_id = auth.uid())
          and (
            split_part(coalesce(m.image_url, ''), '/chat-attachments/', 2) = name
            or split_part(coalesce(m.pdf_url, ''), '/chat-attachments/', 2) = name
          )
      )
    )
  );

drop policy if exists "Anyone reads avatars" on storage.objects;
create policy "Anyone reads avatars"
  on storage.objects for select
  using (bucket_id = 'avatars');

drop policy if exists "Users upload own avatar" on storage.objects;
create policy "Users upload own avatar"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'avatars'
    and lower(auth.uid()::text) = lower(split_part(name, '.', 1))
  );

drop policy if exists "Users update own avatar" on storage.objects;
create policy "Users update own avatar"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'avatars'
    and lower(auth.uid()::text) = lower(split_part(name, '.', 1))
  )
  with check (
    bucket_id = 'avatars'
    and lower(auth.uid()::text) = lower(split_part(name, '.', 1))
  );
