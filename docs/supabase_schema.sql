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
  id_verified_by_admin boolean not null default false,
  student_id_verified_version text,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  edu_email text default '',
  student_id_url text,
  student_id_purged_at timestamptz,
  avatar_url text,
  student_stage text default 'Applying',
  accept_async boolean not null default true,
  accept_calls boolean not null default false,
  accept_pickup boolean not null default false,
  available_days text[] default array['Mon','Tue','Wed','Thu','Fri'],
  available_start text default '10:30',
  available_end text default '18:00',
  available_tz text,
  calendar_connected boolean not null default false,
  created_at timestamptz not null default now()
);

-- Safe additive migrations for existing deployments
alter table public.profiles add column if not exists student_stage text default 'Applying';
alter table public.profiles add column if not exists accept_async boolean not null default true;
alter table public.profiles add column if not exists accept_calls boolean not null default false;
alter table public.profiles add column if not exists accept_pickup boolean not null default false;
alter table public.profiles alter column accept_calls set default false;
alter table public.profiles alter column accept_pickup set default false;
alter table public.profiles add column if not exists available_days text[] default array['Mon','Tue','Wed','Thu','Fri'];
alter table public.profiles add column if not exists available_start text default '10:30';
alter table public.profiles add column if not exists available_end text default '18:00';
alter table public.profiles add column if not exists available_tz text;
alter table public.profiles add column if not exists calendar_connected boolean not null default false;
alter table public.profiles alter column calendar_connected set default false;
alter table public.profiles add column if not exists last_online_at timestamptz;
alter table public.profiles add column if not exists student_id_purged_at timestamptz;
alter table public.profiles add column if not exists id_verified_by_admin boolean not null default false;
alter table public.profiles add column if not exists student_id_verified_version text;
alter table public.profiles add column if not exists reviewed_by uuid references public.profiles(id) on delete set null;
alter table public.profiles add column if not exists reviewed_at timestamptz;
create index if not exists idx_profiles_reviewed_by
  on public.profiles (reviewed_by)
  where reviewed_by is not null;

-- Profiles CHECK constraints & index (Migrations 021, 034)
alter table public.profiles drop constraint if exists profiles_aura_range_chk;
alter table public.profiles add constraint profiles_aura_range_chk check (aura between 0 and 100);
alter table public.profiles drop constraint if exists profiles_reply_minutes_nonnegative_chk;
alter table public.profiles add constraint profiles_reply_minutes_nonnegative_chk check (reply_minutes >= 0);
alter table public.profiles drop constraint if exists profiles_bio_max_len_chk;
alter table public.profiles add constraint profiles_bio_max_len_chk check (bio is null or char_length(bio) <= 1000);
alter table public.profiles drop constraint if exists profiles_edu_verified_requires_email_chk;
alter table public.profiles add constraint profiles_edu_verified_requires_email_chk
  check (
    not edu_verified
    or char_length(trim(coalesce(edu_email, ''))) > 0
    or id_verified_by_admin = true
  ) not valid;
alter table public.profiles drop constraint if exists profiles_id_verified_requires_student_id_chk;
alter table public.profiles add constraint profiles_id_verified_requires_student_id_chk
  check (
    not id_verified_by_admin
    or (
      student_id_verified_version is not null
      and char_length(trim(student_id_verified_version)) > 0
      and (
        (student_id_url is not null and char_length(trim(student_id_url)) > 0)
        or student_id_purged_at is not null
      )
    )
  ) not valid;
-- Profiles media URL constraints (Migration 023; replace REPLACE_ME_PROJECT_REF with your project ref)
alter table public.profiles drop constraint if exists profiles_student_id_url_supabase_https_chk;
alter table public.profiles add constraint profiles_student_id_url_supabase_https_chk
  check (
    student_id_url is null
    or (
      student_id_url ~ '^https://REPLACE_ME_PROJECT_REF\.supabase\.co/storage/v1/object/authenticated/mentor-ids/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      and position('..' in student_id_url) = 0
    )
  ) not valid;
alter table public.profiles drop constraint if exists profiles_avatar_url_supabase_https_chk;
alter table public.profiles add constraint profiles_avatar_url_supabase_https_chk
  check (
    avatar_url is null
    or (
      avatar_url ~ '^https://REPLACE_ME_PROJECT_REF\.supabase\.co/storage/v1/object/public/avatars/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg(\?t=[0-9]+)?$'
      and position('..' in avatar_url) = 0
    )
  ) not valid;

create index if not exists idx_profiles_status_role
  on public.profiles (status, role);

-- 2. BOOKINGS
create table if not exists public.bookings (
  id uuid default gen_random_uuid() primary key,
  student_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  tier text not null check (tier in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge')),
  price_eur integer not null default 0 check (price_eur >= 0),
  status text not null default 'pending' check (status in ('pending', 'confirmed', 'completed', 'cancelled')),
  scheduled_at timestamptz,
  completed_at timestamptz,
  slot_label text not null default '',
  notes text default '',
  created_at timestamptz not null default now(),
  constraint bookings_student_ne_mentor_chk check (student_id <> mentor_id)
);

alter table public.bookings add column if not exists completed_at timestamptz;
alter table public.bookings drop constraint if exists bookings_student_ne_mentor_chk;
alter table public.bookings add constraint bookings_student_ne_mentor_chk check (student_id <> mentor_id);
alter table public.bookings drop constraint if exists bookings_notes_len_chk;
alter table public.bookings add constraint bookings_notes_len_chk
  check (char_length(coalesce(notes, '')) <= 1000) not valid;
alter table public.bookings validate constraint bookings_notes_len_chk;
alter table public.bookings drop constraint if exists bookings_slot_label_len_chk;
alter table public.bookings add constraint bookings_slot_label_len_chk
  check (char_length(slot_label) <= 1000) not valid;
alter table public.bookings validate constraint bookings_slot_label_len_chk;

create index if not exists idx_bookings_mentor_active_scheduled
  on public.bookings (mentor_id, scheduled_at)
  where status in ('pending', 'confirmed') and scheduled_at is not null;
create index if not exists idx_bookings_mentor_scheduled_at
  on public.bookings (mentor_id, scheduled_at);
create index if not exists idx_bookings_student_id
  on public.bookings (student_id);
create index if not exists idx_bookings_student_created
  on public.bookings (student_id, created_at desc);

-- 3. CHAT THREADS & MESSAGES
create table if not exists public.chat_threads (
  id uuid default gen_random_uuid() primary key,
  student_id uuid references public.profiles(id) on delete cascade not null,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  created_at timestamptz not null default now(),
  unique(student_id, mentor_id),
  constraint chat_threads_student_ne_mentor_chk check (student_id <> mentor_id)
);

alter table public.chat_threads drop constraint if exists chat_threads_student_ne_mentor_chk;
alter table public.chat_threads add constraint chat_threads_student_ne_mentor_chk check (student_id <> mentor_id);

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

-- Chat attachment URL guard (Migrations 008 & 022):
-- Restricts image_url / pdf_url to authenticated HTTPS Supabase Storage URLs in the chat-attachments
-- bucket with a single-level <uuid>/<safe_file> path (no /public/, no %2e%2e / percent-encoding, no ..).
-- SETUP REQUIRED: Replace REPLACE_ME_PROJECT_REF with your Supabase project reference
-- (e.g. abcdefghijklmnop from https://abcdefghijklmnop.supabase.co) before deploying.
alter table public.chat_messages
  drop constraint if exists chat_messages_image_url_supabase_https_chk;
alter table public.chat_messages
  add constraint chat_messages_image_url_supabase_https_chk
  check (
    image_url is null
    or (
      image_url ~ '^https://REPLACE_ME_PROJECT_REF\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
      and position('..' in image_url) = 0
    )
  ) not valid;
alter table public.chat_messages
  validate constraint chat_messages_image_url_supabase_https_chk;

alter table public.chat_messages
  drop constraint if exists chat_messages_pdf_url_supabase_https_chk;
alter table public.chat_messages
  add constraint chat_messages_pdf_url_supabase_https_chk
  check (
    pdf_url is null
    or (
      pdf_url ~ '^https://REPLACE_ME_PROJECT_REF\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
      and position('..' in pdf_url) = 0
    )
  ) not valid;
alter table public.chat_messages
  validate constraint chat_messages_pdf_url_supabase_https_chk;

alter table public.chat_messages
  drop constraint if exists chat_messages_text_len_chk;
alter table public.chat_messages
  add constraint chat_messages_text_len_chk
  check (
    char_length(text) <= 4000
    and (
      char_length(trim(text)) >= 1
      or image_url is not null
      or pdf_url is not null
    )
  );

create index if not exists idx_chat_messages_thread_created
  on public.chat_messages (thread_id, created_at);
create index if not exists idx_chat_messages_image_url
  on public.chat_messages (image_url)
  where image_url is not null;
create index if not exists idx_chat_messages_pdf_url
  on public.chat_messages (pdf_url)
  where pdf_url is not null;
create index if not exists idx_chat_messages_sender_created
  on public.chat_messages (sender_id, created_at desc);

-- 3b. 1-ON-1 CHAT MODERATION REPORTS (Migration 024)
create table if not exists public.chat_reports (
  id uuid default gen_random_uuid() primary key,
  message_id uuid references public.chat_messages(id) on delete cascade not null,
  reporter_id uuid references public.profiles(id) on delete cascade not null,
  reason text not null default 'Inappropriate or off-platform content'
    check (char_length(trim(reason)) > 0 and char_length(reason) <= 500),
  created_at timestamptz not null default now(),
  unique(message_id, reporter_id)
);

create index if not exists idx_chat_reports_message
  on public.chat_reports (message_id);
create index if not exists idx_chat_reports_reporter
  on public.chat_reports (reporter_id);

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

alter table public.kit_tasks drop constraint if exists kit_tasks_title_max_len_chk;
alter table public.kit_tasks add constraint kit_tasks_title_max_len_chk check (char_length(title) <= 200);
alter table public.kit_tasks drop constraint if exists kit_tasks_mentor_note_max_len_chk;
alter table public.kit_tasks add constraint kit_tasks_mentor_note_max_len_chk
  check (mentor_note is null or char_length(mentor_note) <= 2000);

create index if not exists idx_kit_tasks_user_mentor
  on public.kit_tasks (user_id, mentor_id);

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

create index if not exists idx_group_memberships_user_id
  on public.group_memberships (user_id);

-- 6. PEER GROUP MESSAGES & MODERATION REPORTS (Migration 004)
create table if not exists public.peer_group_messages (
  id uuid default gen_random_uuid() primary key,
  group_id uuid references public.peer_groups(id) on delete cascade not null,
  sender_id uuid references public.profiles(id) on delete cascade not null,
  content text not null check (char_length(trim(content)) > 0 and char_length(content) <= 2000),
  created_at timestamptz not null default now()
);

create table if not exists public.peer_group_message_reports (
  id uuid default gen_random_uuid() primary key,
  message_id uuid references public.peer_group_messages(id) on delete cascade not null,
  reporter_id uuid references public.profiles(id) on delete cascade not null,
  reason text not null default 'Inappropriate or off-platform content' check (char_length(trim(reason)) > 0 and char_length(reason) <= 500),
  created_at timestamptz not null default now(),
  unique(message_id, reporter_id)
);

create index if not exists idx_group_memberships_group_status_user
  on public.group_memberships (group_id, status, user_id);
create index if not exists idx_peer_group_messages_group_created
  on public.peer_group_messages (group_id, created_at desc);
create index if not exists idx_peer_group_messages_sender
  on public.peer_group_messages (sender_id);
create index if not exists idx_peer_group_messages_sender_created
  on public.peer_group_messages (sender_id, created_at desc);
create index if not exists idx_peer_group_message_reports_message
  on public.peer_group_message_reports (message_id);
create index if not exists idx_peer_group_message_reports_reporter
  on public.peer_group_message_reports (reporter_id);

-- 7. MENTOR REVIEWS (Migration 005)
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

create index if not exists idx_mentor_reviews_mentor_created
  on public.mentor_reviews (mentor_id, created_at desc);
create index if not exists idx_mentor_reviews_student
  on public.mentor_reviews (student_id);

-- 8. MENTOR BUSY SLOTS (Migration 006 & 020)
create table if not exists public.mentor_busy_slots (
  id uuid default gen_random_uuid() primary key,
  mentor_id uuid references public.profiles(id) on delete cascade not null,
  start_at timestamptz not null,
  end_at timestamptz not null,
  created_at timestamptz not null default now(),
  constraint mentor_busy_slots_max_duration_chk check (end_at > start_at and end_at <= start_at + interval '12 hours')
);

alter table public.mentor_busy_slots drop constraint if exists mentor_busy_slots_max_duration_chk;
alter table public.mentor_busy_slots add constraint mentor_busy_slots_max_duration_chk
  check (end_at > start_at and end_at <= start_at + interval '12 hours');

create index if not exists idx_mentor_busy_slots_mentor_start
  on public.mentor_busy_slots (mentor_id, start_at);

-- 9. EDU OTP CODES (Migration 012 — service_role only; deny-by-default for clients)
create table if not exists public.edu_otp_codes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  edu_email text not null,
  code_hash text not null,
  expires_at timestamptz not null,
  attempts smallint not null default 0 check (attempts >= 0),
  consumed_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists idx_edu_otp_codes_user_email_created
  on public.edu_otp_codes (user_id, edu_email, created_at desc);
create index if not exists idx_edu_otp_codes_user_created
  on public.edu_otp_codes (user_id, created_at desc);
create index if not exists idx_edu_otp_codes_email_created
  on public.edu_otp_codes (edu_email, created_at desc);
create index if not exists idx_edu_otp_codes_expires_at
  on public.edu_otp_codes (expires_at);
create unique index if not exists uq_edu_otp_codes_active_user_email
  on public.edu_otp_codes (user_id, edu_email)
  where consumed_at is null;

-- 10. RECOVERY OTP CODES (Migration 033 — service_role only; deny-by-default for clients)
create table if not exists public.recovery_otp_codes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete cascade,
  email text not null,
  code_hash text not null,
  request_ip_hash text,
  expires_at timestamptz not null,
  attempts smallint not null default 0 check (attempts >= 0 and attempts <= 5),
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint chk_recovery_otp_email_normalized check (email = lower(btrim(email)) and email <> ''),
  constraint chk_recovery_otp_code_hash_hex check (code_hash ~ '^[0-9a-f]{64}$'),
  constraint chk_recovery_otp_ip_hash_hex check (request_ip_hash is null or request_ip_hash ~ '^[0-9a-f]{64}$'),
  constraint chk_recovery_otp_dummy_consumed check (user_id is not null or consumed_at is not null)
);

create index if not exists idx_recovery_otp_codes_email_created
  on public.recovery_otp_codes (email, created_at desc);
create index if not exists idx_recovery_otp_codes_ip_created
  on public.recovery_otp_codes (request_ip_hash, created_at desc)
  where request_ip_hash is not null;
create index if not exists idx_recovery_otp_codes_expires_at
  on public.recovery_otp_codes (expires_at);
create unique index if not exists uq_recovery_otp_codes_active_email
  on public.recovery_otp_codes (email)
  where consumed_at is null;

-- ==========================================
-- ROW LEVEL SECURITY (RLS)
-- ==========================================
alter table public.profiles enable row level security;
alter table public.bookings enable row level security;
alter table public.chat_threads enable row level security;
alter table public.chat_messages enable row level security;
alter table public.chat_reports enable row level security;
alter table public.kit_tasks enable row level security;
alter table public.peer_groups enable row level security;
alter table public.group_memberships enable row level security;
alter table public.peer_group_messages enable row level security;
alter table public.peer_group_message_reports enable row level security;
alter table public.mentor_reviews enable row level security;
alter table public.mentor_busy_slots enable row level security;
alter table public.edu_otp_codes enable row level security;
alter table public.recovery_otp_codes enable row level security;

-- Two-Tier Write Model (Migration 019):
--   Tier 1 (Onboarding — preserved for pending users): own profiles INSERT/UPDATE,
--     mentor-ids & avatars storage uploads, and .edu OTP via Edge Functions.
--   Tier 2 (Post-Approval — gated by public.is_approved()):
--     bookings, chat_threads, chat_reports, group_memberships, kit_tasks, mentor_busy_slots,
--     mentor_reviews, peer_group_message_reports, and chat-attachments storage operations
--     (chat_messages and peer_group_messages direct INSERTs are revoked in Migration 026
--     and routed exclusively via mod_insert_chat_message).

-- Helper: check whether current user's profile exists and is approved (Migration 035; no params -> no oracle)
create or replace function public.is_approved()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = (select auth.uid())
      and status = 'approved'
  );
$$;

-- Helper: check whether an arbitrary profile exists and is approved (Migration 019;
-- service_role / internal SECURITY DEFINER callers only as of Migration 035)
create or replace function public.is_approved(uid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = uid
      and status = 'approved'
  );
$$;

-- Helper: check if current user is an approved admin (Migration 019)
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = (select auth.uid())
      and role = 'admin'
      and status = 'approved'
  );
$$;

-- Helper: check if current user has a non-rejected profile (Migration 023; no params -> no oracle)
create or replace function public.is_not_rejected()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles
    where id = (select auth.uid())
      and status <> 'rejected'
  );
$$;

-- Helper: check whether current user has an approved profile and is an approved member of a peer group (Migrations 004 & 035)
-- SECURITY DEFINER avoids RLS recursion when referenced from group_memberships policies.
create or replace function public.is_approved_group_member(p_group_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select
    public.is_approved()
    and exists (
      select 1
      from public.group_memberships
      where group_id = p_group_id
        and user_id = (select auth.uid())
        and status = 'approved'
    );
$$;

-- Profiles policies (scoped TO authenticated; Migration 018)
drop policy if exists "Public can view approved profiles" on public.profiles;
create policy "Public can view approved profiles"
  on public.profiles for select
  to authenticated
  using (
    (status = 'approved' and public.is_not_rejected())
    or id = (select auth.uid())
    or public.is_admin()
    or (
      public.is_not_rejected()
      and exists (
        select 1 from public.bookings b
        where (b.student_id = profiles.id and b.mentor_id = (select auth.uid()))
           or (b.mentor_id = profiles.id and b.student_id = (select auth.uid()))
      )
    )
    or (
      public.is_not_rejected()
      and exists (
        select 1 from public.chat_threads t
        where (t.student_id = profiles.id and t.mentor_id = (select auth.uid()))
           or (t.mentor_id = profiles.id and t.student_id = (select auth.uid()))
      )
    )
  );

drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  to authenticated
  with check (
    (
      id = (select auth.uid())
      and role = 'student'
      and status = 'approved'
      and edu_verified = false
      and id_verified_by_admin = false
      and student_id_verified_version is null
      and reviewed_by is null
      and reviewed_at is null
      and aura = 0
      and coalesce(edu_email, '') = ''
      and student_id_url is null
      and avatar_url is null
    )
    or public.is_admin()
  );

-- One non-empty verified edu_email per account (case-insensitive; Migration 021 fixes empty-string collisions)
drop index if exists public.uq_profiles_verified_edu_email;
create unique index uq_profiles_verified_edu_email
  on public.profiles (lower(trim(edu_email)))
  where edu_verified = true and char_length(trim(coalesce(edu_email, ''))) > 0;

drop policy if exists "Users can update own profile, admins can update any" on public.profiles;
create policy "Users can update own profile, admins can update any"
  on public.profiles for update
  to authenticated
  using ((id = (select auth.uid()) and public.is_not_rejected()) or public.is_admin())
  with check ((id = (select auth.uid()) and public.is_not_rejected()) or public.is_admin());

drop policy if exists "Approved group members can view fellow member profiles" on public.profiles;
create policy "Approved group members can view fellow member profiles"
  on public.profiles for select
  to authenticated
  using (
    exists (
      select 1
      from public.group_memberships gm
      where gm.user_id = profiles.id
        and gm.status = 'approved'
        and public.is_approved_group_member(gm.group_id)
    )
  );

-- Prevent non-admins from escalating role/status/verification/aura, and block direct mutation
-- of sensitive/immutable columns (id, created_at, email, edu_email, student_id_url, avatar_url)
-- outside service_role, nested triggers, or the scoped media RPCs (Migration 023).
-- Note: Do NOT check `current_user` here — inside a SECURITY DEFINER function owned by
-- `postgres`, `current_user` always resolves to `'postgres'` regardless of the caller.
-- Use `auth.role()` for JWT/service_role/direct-SQL detection and `pg_trigger_depth() > 1`
-- for nested internal triggers (e.g. sync_mentor_aura_from_reviews()).
-- Storage-lock & object-version helpers for admin visual ID verification (Migration 034)
create or replace function public.can_write_own_mentor_id()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = (select auth.uid())
      and p.status <> 'rejected'
      and p.id_verified_by_admin = false
  );
$$;

revoke execute on function public.can_write_own_mentor_id() from public, anon;
grant execute on function public.can_write_own_mentor_id() to authenticated, service_role;

create or replace function public.current_mentor_id_version(p_profile_id uuid)
returns text
language sql
stable
security definer
set search_path = public, storage
as $$
  select
    coalesce(nullif(o.metadata->>'eTag', ''), '')
    || ':'
    || coalesce(extract(epoch from coalesce(o.updated_at, o.created_at))::text, '')
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
    and o.name = lower(p_profile_id::text) || '.jpg'
    and o.metadata->>'mimetype' = 'image/jpeg'
  order by o.updated_at desc nulls last, o.created_at desc nulls last
  limit 1;
$$;

revoke execute on function public.current_mentor_id_version(uuid) from public, anon, authenticated;
grant execute on function public.current_mentor_id_version(uuid) to service_role;

create or replace function public.lock_and_get_mentor_id_version(p_profile_id uuid)
returns text
language plpgsql
volatile
security definer
set search_path = public, storage
as $$
declare
  v_token text;
begin
  select
    coalesce(nullif(o.metadata->>'eTag', ''), '')
    || ':'
    || coalesce(extract(epoch from coalesce(o.updated_at, o.created_at))::text, '')
  into v_token
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
    and o.name = lower(p_profile_id::text) || '.jpg'
    and o.metadata->>'mimetype' = 'image/jpeg'
  order by o.updated_at desc nulls last, o.created_at desc nulls last
  limit 1
  for share;

  return v_token;
end;
$$;

revoke execute on function public.lock_and_get_mentor_id_version(uuid) from public, anon, authenticated;
grant execute on function public.lock_and_get_mentor_id_version(uuid) to service_role;

create or replace function public.admin_get_mentor_id_version(p_profile_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception 'Admin access required' using errcode = '42501';
  end if;
  return public.current_mentor_id_version(p_profile_id);
end;
$$;

revoke execute on function public.admin_get_mentor_id_version(uuid) from public, anon;
grant execute on function public.admin_get_mentor_id_version(uuid) to authenticated, service_role;

create or replace function public.lock_verified_mentor_id_object()
returns trigger as $$
declare
  jwt_role   text := coalesce(auth.role(), '');
  v_bucket   text := coalesce(case when tg_op = 'DELETE' then old.bucket_id else new.bucket_id end, '');
  v_name     text := coalesce(case when tg_op = 'DELETE' then old.name else new.name end, '');
  v_uid      uuid;
  v_verified boolean;
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role') then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if v_bucket <> 'mentor-ids' then
    return case when tg_op = 'DELETE' then old else new end;
  end if;

  if v_name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$' then
    v_uid := lower(left(v_name, 36))::uuid;
    select p.id_verified_by_admin
      into v_verified
      from public.profiles p
     where p.id = v_uid
       for share;

    if v_verified = true then
      raise exception 'Cannot modify or delete Student ID while id_verified_by_admin is true' using errcode = '42501';
    end if;
  end if;

  return case when tg_op = 'DELETE' then old else new end;
end;
$$ language plpgsql security definer set search_path = public, storage;

revoke execute on function public.lock_verified_mentor_id_object() from public, anon, authenticated;

drop trigger if exists trg_lock_verified_mentor_id_object on storage.objects;
create trigger trg_lock_verified_mentor_id_object
  before insert or update or delete on storage.objects
  for each row execute function public.lock_verified_mentor_id_object();

-- Enforce profile INSERT integrity for both non-admins and admins (Migration 034)
create or replace function public.enforce_profile_insert_integrity()
returns trigger as $$
declare
  jwt_role       text := coalesce(auth.role(), '');
  v_live_version text;
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role') then
    return new;
  end if;

  if new.reviewed_by is not null
     or new.reviewed_at is not null
     or new.student_id_purged_at is not null then
    raise exception 'reviewed_by, reviewed_at, and student_id_purged_at are server-managed' using errcode = '42501';
  end if;

  if public.is_admin() then
    if new.edu_verified = true and coalesce(new.id_verified_by_admin, false) is not true then
      raise exception 'Admin edu_verified requires explicit id_verified_by_admin = true' using errcode = '42501';
    end if;

    if new.id_verified_by_admin = true then
      if new.student_id_url is null or char_length(trim(new.student_id_url)) = 0 then
        raise exception 'Cannot set id_verified_by_admin without an uploaded student_id_url' using errcode = '42501';
      end if;
      v_live_version := public.lock_and_get_mentor_id_version(new.id);
      if v_live_version is null
         or new.student_id_verified_version is null
         or new.student_id_verified_version <> v_live_version then
        raise exception 'Student ID object version mismatch or missing; reload ID card and re-verify' using errcode = '42501';
      end if;
    elsif new.student_id_verified_version is not null then
      raise exception 'student_id_verified_version requires id_verified_by_admin = true' using errcode = '42501';
    end if;

    if new.status <> 'pending'
       or new.role <> 'student'
       or new.edu_verified = true
       or new.id_verified_by_admin = true then
      new.reviewed_by := (select auth.uid());
      new.reviewed_at := now();
    end if;

    return new;
  end if;

  if new.id_verified_by_admin = true
     or new.edu_verified = true
     or new.student_id_verified_version is not null
     or new.role <> 'student'
     or new.status <> 'approved' then
    raise exception 'Unauthorized profile insert fields' using errcode = '42501';
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.enforce_profile_insert_integrity() from public, anon, authenticated;

drop trigger if exists trg_enforce_profile_insert_integrity on public.profiles;
create trigger trg_enforce_profile_insert_integrity
  before insert on public.profiles
  for each row execute function public.enforce_profile_insert_integrity();

create or replace function public.prevent_role_status_escalation()
returns trigger as $$
declare
  jwt_role       text := coalesce(auth.role(), '');
  rpc_ctx        text := coalesce(current_setting('btdt.rpc_context', true), '');
  v_live_version text;
begin
  if pg_trigger_depth() > 1
     or jwt_role in ('', 'service_role') then
    return new;
  end if;

  if new.id is distinct from old.id
     or new.created_at is distinct from old.created_at then
    raise exception 'Immutable profile fields cannot be modified' using errcode = '42501';
  end if;

  if new.email is distinct from old.email then
    raise exception 'email cannot be modified directly' using errcode = '42501';
  end if;

  if new.edu_email is distinct from old.edu_email then
    raise exception 'edu_email can only be modified via verification service' using errcode = '42501';
  end if;

  if new.reviewed_by is distinct from old.reviewed_by
     or new.reviewed_at is distinct from old.reviewed_at
     or new.student_id_purged_at is distinct from old.student_id_purged_at then
    raise exception 'reviewed_by, reviewed_at, and student_id_purged_at are server-managed' using errcode = '42501';
  end if;

  if new.student_id_url is distinct from old.student_id_url then
    if rpc_ctx <> 'submit_student_id' then
      raise exception 'student_id_url can only be updated via submit_student_id()' using errcode = '42501';
    end if;
    if old.id_verified_by_admin = true then
      raise exception 'Cannot modify student_id_url after admin visual verification' using errcode = '42501';
    end if;
    new.student_id_purged_at := null;
  end if;

  if new.avatar_url is distinct from old.avatar_url then
    if rpc_ctx <> 'set_my_avatar_url' then
      raise exception 'avatar_url can only be updated via set_my_avatar_url()' using errcode = '42501';
    end if;
  end if;

  if public.is_admin() then
    if new.edu_verified = false and old.edu_verified = true then
      new.id_verified_by_admin := false;
      new.student_id_verified_version := null;
    end if;

    if new.id_verified_by_admin = false and old.id_verified_by_admin = true then
      new.student_id_verified_version := null;
    end if;

    if coalesce(new.id_verified_by_admin, false) is not true
       and new.student_id_verified_version is not null
       and new.student_id_verified_version is distinct from old.student_id_verified_version then
      raise exception 'student_id_verified_version requires id_verified_by_admin = true' using errcode = '42501';
    end if;

    if new.edu_verified = true and old.edu_verified = false then
      if coalesce(new.id_verified_by_admin, false) is not true then
        raise exception 'Admin edu_verified requires explicit id_verified_by_admin = true' using errcode = '42501';
      end if;
    end if;

    if new.id_verified_by_admin = true
       and (
         old.id_verified_by_admin is not true
         or (new.edu_verified = true and old.edu_verified = false)
         or new.student_id_verified_version is distinct from old.student_id_verified_version
       ) then
      if new.student_id_url is null or char_length(trim(new.student_id_url)) = 0 then
        raise exception 'Cannot set id_verified_by_admin without an uploaded student_id_url' using errcode = '42501';
      end if;
      v_live_version := public.lock_and_get_mentor_id_version(new.id);
      if v_live_version is null
         or new.student_id_verified_version is null
         or new.student_id_verified_version <> v_live_version then
        raise exception 'Student ID object version mismatch or missing; reload ID card and re-verify' using errcode = '42501';
      end if;
    end if;

    if new.status is distinct from old.status
       or new.role is distinct from old.role
       or new.edu_verified is distinct from old.edu_verified
       or new.id_verified_by_admin is distinct from old.id_verified_by_admin then
      new.reviewed_by := (select auth.uid());
      new.reviewed_at := now();
    end if;

    return new;
  end if;

  if new.status is distinct from old.status then
    raise exception 'Only admins can change status' using errcode = '42501';
  end if;
  if new.edu_verified is distinct from old.edu_verified then
    raise exception 'Only admins can verify academic status' using errcode = '42501';
  end if;
  if new.id_verified_by_admin is distinct from old.id_verified_by_admin then
    raise exception 'Only admins can verify Student ID' using errcode = '42501';
  end if;
  if new.student_id_verified_version is distinct from old.student_id_verified_version then
    raise exception 'Only admins can set student_id_verified_version' using errcode = '42501';
  end if;
  if new.aura is distinct from old.aura then
    raise exception 'Only admins or system can modify aura' using errcode = '42501';
  end if;
  if new.role is distinct from old.role then
    if old.status = 'rejected' then
      raise exception 'Rejected accounts cannot change role' using errcode = '42501';
    end if;
    if new.role not in ('student', 'mentor') then
      raise exception 'Only admins can assign admin role' using errcode = '42501';
    end if;
    if new.role = 'mentor' then
      new.status := 'pending';
      if old.id_verified_by_admin = true then
        new.id_verified_by_admin := false;
        new.student_id_verified_version := null;
        if char_length(trim(coalesce(old.edu_email, ''))) = 0 then
          new.edu_verified := false;
        end if;
      end if;
    end if;
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_prevent_role_status_escalation on public.profiles;
create trigger trg_prevent_role_status_escalation
  before update on public.profiles
  for each row execute function public.prevent_role_status_escalation();

-- Self-service profile media RPCs (Migration 023; replace REPLACE_ME_PROJECT_REF with your project ref)
create or replace function public.submit_student_id(key text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller       uuid := (select auth.uid());
  v_status       text;
  v_expected_key text;
  v_object_name  text;
  v_url          text;
begin
  if v_caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select p.status
    into v_status
    from public.profiles p
   where p.id = v_caller
     for update;

  if v_status is null then
    raise exception 'Profile not found' using errcode = 'P0002';
  end if;

  if v_status = 'rejected' then
    raise exception 'Rejected accounts cannot submit student ID' using errcode = '42501';
  end if;

  if key is null
     or key <> btrim(key)
     or position('/' in key) > 0
     or position('\' in key) > 0
     or position('..' in key) > 0
     or position('%' in key) > 0 then
    raise exception 'Invalid student ID object key format' using errcode = '22023';
  end if;

  v_expected_key := lower(v_caller::text) || '.jpg';
  if key <> v_expected_key then
    raise exception 'Student ID key must match caller lowercase UUID' using errcode = '42501';
  end if;

  select o.name
    into v_object_name
    from storage.objects o
   where o.bucket_id = 'mentor-ids'
     and o.name = v_expected_key
     and o.metadata->>'mimetype' = 'image/jpeg'
   order by o.updated_at desc nulls last, o.created_at desc nulls last
   limit 1;

  if v_object_name is null then
    raise exception 'Uploaded JPEG student ID object not found in mentor-ids bucket' using errcode = '23503';
  end if;

  v_url := 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/authenticated/mentor-ids/' || v_object_name;

  perform set_config('btdt.rpc_context', 'submit_student_id', true);
  update public.profiles
     set student_id_url = v_url
   where id = v_caller
     and status <> 'rejected';
  if not found then
    perform set_config('btdt.rpc_context', '', true);
    raise exception 'Rejected accounts cannot submit student ID' using errcode = '42501';
  end if;
  perform set_config('btdt.rpc_context', '', true);

  return v_url;
end;
$$;

create or replace function public.set_my_avatar_url()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_caller       uuid := (select auth.uid());
  v_status       text;
  v_expected_key text;
  v_object_name  text;
  v_url          text;
begin
  if v_caller is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select p.status
    into v_status
    from public.profiles p
   where p.id = v_caller
     for update;

  if v_status is null then
    raise exception 'Profile not found' using errcode = 'P0002';
  end if;

  if v_status = 'rejected' then
    raise exception 'Rejected accounts cannot update avatar' using errcode = '42501';
  end if;

  v_expected_key := lower(v_caller::text) || '.jpg';

  select o.name
    into v_object_name
    from storage.objects o
   where o.bucket_id = 'avatars'
     and o.name = v_expected_key
     and o.metadata->>'mimetype' = 'image/jpeg'
   order by o.updated_at desc nulls last, o.created_at desc nulls last
   limit 1;

  if v_object_name is null then
    raise exception 'Uploaded JPEG avatar object not found in avatars bucket' using errcode = '23503';
  end if;

  v_url := 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/public/avatars/'
           || v_object_name
           || '?t=' || (extract(epoch from now())::bigint)::text;

  perform set_config('btdt.rpc_context', 'set_my_avatar_url', true);
  update public.profiles
     set avatar_url = v_url
   where id = v_caller
     and status <> 'rejected';
  if not found then
    perform set_config('btdt.rpc_context', '', true);
    raise exception 'Rejected accounts cannot update avatar' using errcode = '42501';
  end if;
  perform set_config('btdt.rpc_context', '', true);

  return v_url;
end;
$$;

-- Private/admin profile RPCs (Migration 018): email, edu_email, and student_id_url are excluded
-- from authenticated column-level SELECT on public.profiles and served only via these RPCs.
create or replace function public.get_my_private_profile()
returns setof public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := (select auth.uid());
  v_row     public.profiles;
begin
  if caller_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  for v_row in
    select p.*
    from public.profiles p
    where p.id = caller_id
  loop
    if not public.is_admin() then
      v_row.reviewed_by := null;
    end if;
    return next v_row;
  end loop;
end;
$$;

create or replace function public.admin_list_profiles()
returns setof public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := (select auth.uid());
begin
  if caller_id is null
     or not public.is_admin()
     or not exists (
       select 1
       from public.profiles p
       where p.id = caller_id
         and p.role = 'admin'
         and p.status = 'approved'
     ) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  return query
  select p.*
  from public.profiles p
  order by p.created_at desc;
end;
$$;

-- Bookings policies & integrity
drop policy if exists "Users see own bookings, admins see all" on public.bookings;
create policy "Users see own bookings, admins see all"
  on public.bookings for select
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

-- Direct authenticated INSERT revoked in Migration 028 (Phase E2); all booking inserts
-- must go through create-booking -> public.mod_create_booking (Migration 027).
drop policy if exists "Students can create bookings" on public.bookings;

drop policy if exists "Participants or admins can update bookings" on public.bookings;
create policy "Participants or admins can update bookings"
  on public.bookings for update
  to authenticated
  using (
    (
      public.is_approved()
      and (student_id = (select auth.uid()) or mentor_id = (select auth.uid()))
    )
    or public.is_admin()
  )
  with check (
    (
      public.is_approved()
      and (student_id = (select auth.uid()) or mentor_id = (select auth.uid()))
    )
    or public.is_admin()
  );

-- Restricted callers = top-level trigger + untrusted JWT role (anything other than direct SQL '' or 'service_role') + not admin
-- (same fail-closed allow-list pattern as prevent_role_status_escalation; never use current_user here).
-- Enforces Free Beta price, future scheduled_at on timed tiers, atomic per-mentor overlap checks against
-- bookings and mentor_busy_slots, non-instant completion, and trigger-managed completed_at (Migration 020).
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
      -- Free Beta: no payment is collected, so client bookings must record 0 EUR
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

    -- Enforce mentor service toggle centrally across all INSERT paths (Migrations 027 & 040).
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

drop trigger if exists trg_enforce_booking_integrity on public.bookings;
create trigger trg_enforce_booking_integrity
  before insert or update on public.bookings
  for each row execute function public.enforce_booking_integrity();

-- Transactional create_booking() RPC (Migration 020 — SECURITY INVOKER so caller RLS + trigger apply)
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

-- Service-role-only moderated booking creation RPC (Migration 027; Phase E1)
-- Re-enforces strict service_role JWT, approved student & approved mentor, mentor service
-- toggles (accept_async / accept_calls / accept_pickup), self-booking, Free Beta price_eur = 0,
-- future timed-tier scheduled_at, text length bounds, atomic per-student rate limit (10/hour),
-- and mentor advisory lock; trg_enforce_booking_integrity enforces toggles & overlaps (23P01).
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

-- Chat policies
drop policy if exists "Thread participants can view threads" on public.chat_threads;
create policy "Thread participants can view threads"
  on public.chat_threads for select
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Thread participants can create threads" on public.chat_threads;
create policy "Thread participants can create threads"
  on public.chat_threads for insert
  to authenticated
  with check (
    public.is_approved()
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles mp
      where mp.id = mentor_id
        and mp.role = 'mentor'
        and mp.status = 'approved'
    )
    and exists (
      select 1
      from public.profiles sp
      where sp.id = student_id
        and sp.role = 'student'
        and sp.status = 'approved'
    )
    and (
      student_id = (select auth.uid())
      or (
        mentor_id = (select auth.uid())
        and exists (
          select 1 from public.profiles p where p.id = (select auth.uid()) and p.role in ('mentor', 'admin')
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

-- Direct authenticated INSERT revoked in Migration 026 (Phase D); all DM inserts
-- must go through send-chat-message -> public.mod_insert_chat_message (Migration 025).
drop policy if exists "Thread participants can send messages" on public.chat_messages;

-- Enforce sender folder prefix and storage.objects existence on chat_messages attachments (Migration 022)
-- Runs AFTER INSERT OR UPDATE (after RLS WITH CHECK) to prevent cross-user object-existence oracles.
create or replace function public.enforce_chat_message_attachment_integrity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prefix  constant text := 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/authenticated/chat-attachments/';
  v_pattern constant text := '^https://REPLACE_ME_PROJECT_REF\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$';
  v_caller  uuid := (select auth.uid());
  v_key     text;
  v_folder  text;
  v_file    text;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    if v_caller is null
       or new.sender_id is distinct from v_caller
       or not public.is_approved(v_caller) then
      raise exception 'Unauthorized chat message attachment sender' using errcode = '42501';
    end if;
  end if;

  if new.image_url is not null
     and (
       tg_op = 'INSERT'
       or new.image_url is distinct from old.image_url
       or new.sender_id is distinct from old.sender_id
     ) then
    if not (new.image_url ~ v_pattern and position('..' in new.image_url) = 0) then
      raise exception 'Invalid chat attachment image_url format' using errcode = '22023';
    end if;

    v_key := substr(new.image_url, length(v_prefix) + 1);
    v_folder := split_part(v_key, '/', 1);
    v_file := split_part(v_key, '/', 2);

    if new.sender_id is null
       or v_folder is distinct from lower(new.sender_id::text)
       or v_file = '' then
      raise exception 'Chat attachment image_url must reside in sender folder' using errcode = '42501';
    end if;

    if not exists (
      select 1
      from storage.objects o
      where o.bucket_id = 'chat-attachments'
        and o.name = v_key
    ) then
      raise exception 'Referenced chat attachment image object does not exist' using errcode = '23503';
    end if;
  end if;

  if new.pdf_url is not null
     and (
       tg_op = 'INSERT'
       or new.pdf_url is distinct from old.pdf_url
       or new.sender_id is distinct from old.sender_id
     ) then
    if not (new.pdf_url ~ v_pattern and position('..' in new.pdf_url) = 0) then
      raise exception 'Invalid chat attachment pdf_url format' using errcode = '22023';
    end if;

    v_key := substr(new.pdf_url, length(v_prefix) + 1);
    v_folder := split_part(v_key, '/', 1);
    v_file := split_part(v_key, '/', 2);

    if new.sender_id is null
       or v_folder is distinct from lower(new.sender_id::text)
       or v_file = '' then
      raise exception 'Chat attachment pdf_url must reside in sender folder' using errcode = '42501';
    end if;

    if not exists (
      select 1
      from storage.objects o
      where o.bucket_id = 'chat-attachments'
        and o.name = v_key
    ) then
      raise exception 'Referenced chat attachment PDF object does not exist' using errcode = '23503';
    end if;
  end if;

  return null;
end;
$$;

revoke execute on function public.enforce_chat_message_attachment_integrity() from public, anon, authenticated;

drop trigger if exists trg_enforce_chat_message_attachment_integrity on public.chat_messages;
create trigger trg_enforce_chat_message_attachment_integrity
  after insert or update on public.chat_messages
  for each row execute function public.enforce_chat_message_attachment_integrity();

-- Service-role-only moderated chat insert RPC (Migration 025; Phase B of SafeChat write-proxy)
-- Re-checks strict service_role JWT, sender approval, DM participant + recipient approval / group
-- membership, and atomic per-kind rate limit (20 DM/min + 20 group/min); returns single jsonb row.
create or replace function public.mod_insert_chat_message(
  p_kind text,
  p_target_id uuid,
  p_sender_id uuid,
  p_text text,
  p_image_url text default null,
  p_pdf_name text default null,
  p_pdf_url text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_max_per_minute constant integer := 20;
  v_text           text;
  v_image_url      text;
  v_pdf_name       text;
  v_pdf_url        text;
  v_student_id     uuid;
  v_mentor_id      uuid;
  v_other_id       uuid;
  v_recent_count   integer;
  v_dm_row         public.chat_messages%rowtype;
  v_group_row      public.peer_group_messages%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: mod_insert_chat_message is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_kind is null or p_kind not in ('dm', 'group') then
    raise exception 'Invalid message kind; expected dm or group'
      using errcode = '22023';
  end if;

  if p_target_id is null or p_sender_id is null then
    raise exception 'target_id and sender_id are required'
      using errcode = '22023';
  end if;

  v_text := btrim(coalesce(p_text, ''));
  v_image_url := nullif(btrim(coalesce(p_image_url, '')), '');
  v_pdf_name := nullif(btrim(coalesce(p_pdf_name, '')), '');
  v_pdf_url := nullif(btrim(coalesce(p_pdf_url, '')), '');

  if p_kind = 'group' then
    if p_image_url is not null or p_pdf_name is not null or p_pdf_url is not null then
      raise exception 'Attachments are not supported for group messages'
        using errcode = '22023';
    end if;
    if char_length(v_text) = 0 or char_length(v_text) > 2000 then
      raise exception 'Group message content must be between 1 and 2000 characters'
        using errcode = '22023';
    end if;
  else
    if char_length(v_text) > 4000 then
      raise exception 'Message exceeds maximum length (4000)'
        using errcode = '22023';
    end if;
    if (v_pdf_url is null) <> (v_pdf_name is null) then
      raise exception 'pdf_url and pdf_name must be provided together'
        using errcode = '22023';
    end if;
    if v_pdf_name is not null and char_length(v_pdf_name) > 255 then
      raise exception 'Attachment filename exceeds maximum length (255)'
        using errcode = '22023';
    end if;
    if char_length(v_text) = 0 and v_image_url is null and v_pdf_url is null then
      raise exception 'Message text or attachment is required'
        using errcode = '22023';
    end if;
  end if;

  if not public.is_approved(p_sender_id) then
    raise exception 'Sender is not approved'
      using errcode = '42501';
  end if;

  if p_kind = 'dm' then
    select t.student_id, t.mentor_id
      into v_student_id, v_mentor_id
    from public.chat_threads t
    where t.id = p_target_id;

    if not found
       or (v_student_id is distinct from p_sender_id and v_mentor_id is distinct from p_sender_id) then
      raise exception 'Sender is not a participant in this chat thread'
        using errcode = '42501';
    end if;

    v_other_id := case when v_student_id = p_sender_id then v_mentor_id else v_student_id end;
    if not public.is_approved(v_other_id) then
      raise exception 'Recipient is not approved'
        using errcode = '42501';
    end if;
  else
    if not exists (
      select 1
      from public.group_memberships gm
      where gm.group_id = p_target_id
        and gm.user_id = p_sender_id
        and gm.status = 'approved'
    ) then
      raise exception 'Sender is not an approved member of this peer group'
        using errcode = '42501';
    end if;
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('mod_insert_chat_message:' || p_kind || ':' || p_sender_id::text, 0)
  );

  if p_kind = 'dm' then
    select count(*)
      into v_recent_count
    from (
      select 1
      from public.chat_messages m
      where m.sender_id = p_sender_id
        and m.created_at >= now() - interval '1 minute'
      limit v_max_per_minute
    ) recent;

    if v_recent_count >= v_max_per_minute then
      raise exception 'Rate limit exceeded: max % messages per minute', v_max_per_minute
        using errcode = 'P0429';
    end if;

    insert into public.chat_messages (
      thread_id,
      sender_id,
      text,
      image_url,
      pdf_name,
      pdf_url
    )
    values (
      p_target_id,
      p_sender_id,
      v_text,
      v_image_url,
      v_pdf_name,
      v_pdf_url
    )
    returning * into v_dm_row;

    return to_jsonb(v_dm_row);
  else
    select count(*)
      into v_recent_count
    from (
      select 1
      from public.peer_group_messages m
      where m.sender_id = p_sender_id
        and m.created_at >= now() - interval '1 minute'
      limit v_max_per_minute
    ) recent;

    if v_recent_count >= v_max_per_minute then
      raise exception 'Rate limit exceeded: max % messages per minute', v_max_per_minute
        using errcode = 'P0429';
    end if;

    insert into public.peer_group_messages (
      group_id,
      sender_id,
      content
    )
    values (
      p_target_id,
      p_sender_id,
      v_text
    )
    returning * into v_group_row;

    return to_jsonb(v_group_row);
  end if;
end;
$$;

revoke all on function public.mod_insert_chat_message(text, uuid, uuid, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.mod_insert_chat_message(text, uuid, uuid, text, text, text, text)
  to service_role;

-- 1-on-1 chat reports RLS policies (Migration 024)
drop policy if exists "Reporters see own chat reports and admins see all" on public.chat_reports;
create policy "Reporters see own chat reports and admins see all"
  on public.chat_reports for select
  to authenticated
  using (
    reporter_id = (select auth.uid())
    or public.is_admin()
  );

drop policy if exists "Approved thread participants can report chat messages" on public.chat_reports;
create policy "Approved thread participants can report chat messages"
  on public.chat_reports for insert
  to authenticated
  with check (
    public.is_approved()
    and reporter_id = (select auth.uid())
    and exists (
      select 1
      from public.chat_messages m
      join public.chat_threads t on t.id = m.thread_id
      where m.id = message_id
        and (t.student_id = (select auth.uid()) or t.mentor_id = (select auth.uid()))
    )
  );

drop policy if exists "Admins can dismiss chat reports" on public.chat_reports;
create policy "Admins can dismiss chat reports"
  on public.chat_reports for delete
  to authenticated
  using (public.is_admin());

-- Group memberships policies
drop policy if exists "Users see own memberships, admins see all" on public.group_memberships;
create policy "Users see own memberships, admins see all"
  on public.group_memberships for select
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists "Users can request to join a group" on public.group_memberships;
create policy "Users can request to join a group"
  on public.group_memberships for insert
  to authenticated
  with check (
    public.is_approved()
    and user_id = (select auth.uid())
    and status = 'pending'
    and reviewed_by is null
  );

drop policy if exists "Users can re-request group join after rejection" on public.group_memberships;
create policy "Users can re-request group join after rejection"
  on public.group_memberships for update
  to authenticated
  using (
    public.is_approved()
    and user_id = (select auth.uid())
    and status = 'rejected'
  )
  with check (
    public.is_approved()
    and user_id = (select auth.uid())
    and status = 'pending'
    and reviewed_by is null
  );

drop policy if exists "Admins can approve or reject group memberships" on public.group_memberships;
create policy "Admins can approve or reject group memberships"
  on public.group_memberships for update
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "Approved group members can view group member list" on public.group_memberships;
create policy "Approved group members can view group member list"
  on public.group_memberships for select
  to authenticated
  using (
    status = 'approved'
    and public.is_approved_group_member(group_id)
  );

-- Prevent non-admin group_memberships UPDATE from changing user_id/group_id, setting reviewed_by, or jumping status (Migration 021)
create or replace function public.enforce_group_membership_update_integrity()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
begin
  if restricted then
    if new.user_id is distinct from old.user_id
       or new.group_id is distinct from old.group_id then
      raise exception 'Group membership user and group cannot be modified';
    end if;

    if new.reviewed_by is distinct from old.reviewed_by then
      raise exception 'Only admins can set reviewed_by';
    end if;

    if new.status is distinct from old.status then
      if old.status = 'rejected' and new.status = 'pending' then
        new.reviewed_by := null;
      else
        raise exception 'Only rejected memberships may be re-requested to pending';
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_enforce_group_membership_update_integrity on public.group_memberships;
create trigger trg_enforce_group_membership_update_integrity
  before update on public.group_memberships
  for each row execute function public.enforce_group_membership_update_integrity();

-- Peer group messages & moderation report policies (Migration 004)
drop policy if exists "Approved group members and admins can read group messages" on public.peer_group_messages;
create policy "Approved group members and admins can read group messages"
  on public.peer_group_messages for select
  to authenticated
  using (
    public.is_approved_group_member(group_id)
    or public.is_admin()
  );

-- Direct authenticated INSERT revoked in Migration 026 (Phase D); all group inserts
-- must go through send-chat-message -> public.mod_insert_chat_message (Migration 025).
drop policy if exists "Approved group members can send group messages" on public.peer_group_messages;

drop policy if exists "Admins can delete group messages" on public.peer_group_messages;
create policy "Admins can delete group messages"
  on public.peer_group_messages for delete
  to authenticated
  using (public.is_admin());

drop policy if exists "Reporters see own reports and admins see all" on public.peer_group_message_reports;
create policy "Reporters see own reports and admins see all"
  on public.peer_group_message_reports for select
  to authenticated
  using (
    reporter_id = (select auth.uid())
    or public.is_admin()
  );

drop policy if exists "Approved members can report group messages" on public.peer_group_message_reports;
create policy "Approved members can report group messages"
  on public.peer_group_message_reports for insert
  to authenticated
  with check (
    reporter_id = (select auth.uid())
    and exists (
      select 1
      from public.peer_group_messages m
      where m.id = message_id
        and public.is_approved_group_member(m.group_id)
    )
  );

drop policy if exists "Admins can dismiss group message reports" on public.peer_group_message_reports;
create policy "Admins can dismiss group message reports"
  on public.peer_group_message_reports for delete
  to authenticated
  using (public.is_admin());

-- Mentor reviews policies & Bayesian-damped Aura sync trigger (Migration 005)
drop policy if exists "Authenticated users can read mentor reviews" on public.mentor_reviews;
create policy "Authenticated users can read mentor reviews"
  on public.mentor_reviews for select
  to authenticated
  using (
    student_id = (select auth.uid())
    or mentor_id = (select auth.uid())
    or public.is_admin()
    or (
      public.is_not_rejected()
      and exists (
        select 1
        from public.profiles p
        where p.id = mentor_reviews.mentor_id
          and p.status = 'approved'
      )
    )
  );

-- Direct INSERT on public.mentor_reviews is revoked (Migration 037);
-- all review submissions route via create-review -> public.mod_create_review (service_role).
drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;

-- Service-role-only moderated review creation RPC (Migration 037).
create or replace function public.mod_create_review(
  p_booking_id uuid,
  p_student_id uuid,
  p_mentor_id uuid,
  p_rating smallint,
  p_comment text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_comment      text;
  v_student_name text;
  v_review       public.mentor_reviews;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: mod_create_review is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_booking_id is null or p_student_id is null or p_mentor_id is null then
    raise exception 'booking_id, student_id, and mentor_id are required'
      using errcode = '22023';
  end if;

  if p_student_id = p_mentor_id then
    raise exception 'Cannot review yourself'
      using errcode = '22023';
  end if;

  if p_rating is null or p_rating < 1 or p_rating > 10 then
    raise exception 'Rating must be between 1 and 10'
      using errcode = '22023';
  end if;

  v_comment := btrim(coalesce(p_comment, ''));
  if char_length(v_comment) > 600 then
    raise exception 'comment exceeds maximum length (600)'
      using errcode = '22023';
  end if;

  select p.full_name
    into v_student_name
  from public.profiles p
  where p.id = p_student_id
    and p.role = 'student'
    and p.status = 'approved';

  if not found then
    raise exception 'Caller is not an approved student'
      using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.profiles mp
    where mp.id = p_mentor_id
      and mp.role = 'mentor'
      and mp.status = 'approved'
  ) then
    raise exception 'Target is not an approved mentor'
      using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.bookings b
    where b.id = p_booking_id
      and b.student_id = p_student_id
      and b.mentor_id = p_mentor_id
      and b.status = 'completed'
      and b.completed_at is not null
      and b.completed_at < now()
  ) then
    raise exception 'Booking is not eligible for review'
      using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('mod_create_review:mentor:' || p_mentor_id::text, 0)
  );

  insert into public.mentor_reviews (
    booking_id,
    student_id,
    mentor_id,
    rating,
    comment
  )
  values (
    p_booking_id,
    p_student_id,
    p_mentor_id,
    p_rating,
    v_comment
  )
  returning * into v_review;

  return jsonb_build_object(
    'id', v_review.id,
    'booking_id', v_review.booking_id,
    'student_id', v_review.student_id,
    'mentor_id', v_review.mentor_id,
    'rating', v_review.rating,
    'comment', v_review.comment,
    'created_at', v_review.created_at,
    'student', jsonb_build_object(
      'id', p_student_id,
      'full_name', coalesce(v_student_name, '')
    )
  );
end;
$$;

drop policy if exists "Admins can delete mentor reviews" on public.mentor_reviews;
create policy "Admins can delete mentor reviews"
  on public.mentor_reviews for delete
  to authenticated
  using (public.is_admin());

-- Runs as a nested trigger (pg_trigger_depth() > 1), satisfying prevent_role_status_escalation().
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

drop trigger if exists trg_sync_mentor_aura_from_reviews on public.mentor_reviews;
create trigger trg_sync_mentor_aura_from_reviews
  after insert or update or delete on public.mentor_reviews
  for each row execute function public.sync_mentor_aura_from_reviews();

-- Mentor busy slots policies (Migration 006 + Migration 038)
drop policy if exists "Authenticated users can read approved mentor busy slots" on public.mentor_busy_slots;
create policy "Authenticated users can read approved mentor busy slots"
  on public.mentor_busy_slots for select
  to authenticated
  using (
    mentor_id = (select auth.uid())
    or public.is_admin()
    or (
      public.is_approved()
      and exists (
        select 1
        from public.profiles p
        where p.id = mentor_busy_slots.mentor_id
          and p.role = 'mentor'
          and p.status = 'approved'
          and p.calendar_connected = true
      )
    )
  );

drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
create policy "Mentors can insert own busy slots"
  on public.mentor_busy_slots for insert
  to authenticated
  with check (
    public.is_approved()
    and mentor_id = (select auth.uid())
    and exists (
      select 1
      from public.profiles p
      where p.id = (select auth.uid())
        and p.role = 'mentor'
        and p.status = 'approved'
        and p.calendar_connected = true
    )
  );

drop policy if exists "Mentors and admins can delete busy slots" on public.mentor_busy_slots;
create policy "Mentors and admins can delete busy slots"
  on public.mentor_busy_slots for delete
  to authenticated
  using (
    mentor_id = (select auth.uid())
    or public.is_admin()
  );

-- Peer groups policies
drop policy if exists "Anyone can view peer groups" on public.peer_groups;
create policy "Anyone can view peer groups"
  on public.peer_groups for select
  to authenticated
  using (public.is_not_rejected() or public.is_admin());

drop policy if exists "Admins can manage peer groups" on public.peer_groups;
create policy "Admins can manage peer groups"
  on public.peer_groups for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Kit tasks policies
drop policy if exists "Users see own kit tasks" on public.kit_tasks;
create policy "Users see own kit tasks"
  on public.kit_tasks for select
  to authenticated
  using (
    (public.is_not_rejected() and (user_id = (select auth.uid()) or mentor_id = (select auth.uid())))
    or public.is_admin()
  );

drop policy if exists "Users and mentors can insert kit tasks" on public.kit_tasks;
create policy "Users and mentors can insert kit tasks"
  on public.kit_tasks for insert
  to authenticated
  with check (
    public.is_approved()
    and (
      user_id = (select auth.uid())
      or public.is_admin()
      or (
        mentor_id = (select auth.uid())
        and (
          exists (select 1 from public.chat_threads t where t.mentor_id = (select auth.uid()) and t.student_id = user_id)
          or exists (select 1 from public.bookings b where b.mentor_id = (select auth.uid()) and b.student_id = user_id)
        )
      )
    )
  );

drop policy if exists "Users and mentors can update kit tasks" on public.kit_tasks;
create policy "Users and mentors can update kit tasks"
  on public.kit_tasks for update
  to authenticated
  using (
    (
      public.is_approved()
      and (user_id = (select auth.uid()) or mentor_id = (select auth.uid()))
    )
    or public.is_admin()
  )
  with check (
    (
      public.is_approved()
      and (user_id = (select auth.uid()) or mentor_id = (select auth.uid()))
    )
    or public.is_admin()
  );

drop policy if exists "Users and mentors can delete kit tasks" on public.kit_tasks;
create policy "Users and mentors can delete kit tasks"
  on public.kit_tasks for delete
  to authenticated
  using (
    (
      public.is_approved()
      and (user_id = (select auth.uid()) or mentor_id = (select auth.uid()))
    )
    or public.is_admin()
  );

-- Prevent non-admin kit_tasks UPDATE from reassigning identity/owner/mentor or cross-role fields (Migrations 021 & 039)
create or replace function public.enforce_kit_task_immutability()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
begin
  if restricted then
    if new.id is distinct from old.id
       or new.created_at is distinct from old.created_at
       or new.user_id is distinct from old.user_id
       or new.mentor_id is distinct from old.mentor_id then
      raise exception 'Kit task identity, owner, and mentor cannot be modified';
    end if;

    if old.mentor_id is not null and old.user_id <> old.mentor_id then
      if (select auth.uid()) = old.user_id then
        if new.title is distinct from old.title
           or new.subtitle is distinct from old.subtitle
           or new.mentor_note is distinct from old.mentor_note
           or new.phase is distinct from old.phase then
          raise exception 'Students cannot alter mentor-authored kit task fields';
        end if;
      elsif (select auth.uid()) = old.mentor_id then
        if new.is_done is distinct from old.is_done
           or new.decision is distinct from old.decision then
          raise exception 'Mentors cannot alter student completion or decision fields';
        end if;
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists trg_enforce_kit_task_immutability on public.kit_tasks;
create trigger trg_enforce_kit_task_immutability
  before update on public.kit_tasks
  for each row execute function public.enforce_kit_task_immutability();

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
    'approved',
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

-- Schema & table grants for Supabase anon/authenticated/service_role roles
grant usage on schema public to anon, authenticated, service_role;
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
grant select, insert, update, delete on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;
alter default privileges in schema public grant select, insert, update, delete on tables to service_role;
alter default privileges in schema public grant usage, select on sequences to service_role;
grant select, insert, update on all tables in schema public to authenticated;
grant delete on public.kit_tasks to authenticated;
grant delete on public.peer_groups to authenticated;

-- Restrict authenticated SELECT on public.profiles to non-PII display columns (Migration 018);
-- MUST follow the blanket grant above (excludes email, edu_email, student_id_url).
revoke select on public.profiles from public, anon, authenticated;
grant select (
  id,
  full_name,
  role,
  status,
  home_country,
  target_country,
  target_university,
  degree,
  year,
  bio,
  languages,
  aura,
  is_online,
  last_online_at,
  reply_minutes,
  edu_verified,
  avatar_url,
  student_stage,
  accept_async,
  accept_calls,
  accept_pickup,
  available_days,
  available_start,
  available_end,
  available_tz,
  calendar_connected,
  created_at
) on public.profiles to authenticated;

-- Restrict authenticated UPDATE on public.profiles to non-sensitive columns (Migration 023);
-- MUST follow the blanket grant above (excludes id, email, edu_email, student_id_url, avatar_url, created_at).
revoke update on public.profiles from public, anon, authenticated;
grant update (
  full_name,
  role,
  status,
  home_country,
  target_country,
  target_university,
  degree,
  year,
  bio,
  languages,
  aura,
  is_online,
  last_online_at,
  reply_minutes,
  edu_verified,
  id_verified_by_admin,
  student_id_verified_version,
  student_stage,
  accept_async,
  accept_calls,
  accept_pickup,
  available_days,
  available_start,
  available_end,
  available_tz,
  calendar_connected
) on public.profiles to authenticated;

-- Narrow/explicit table grants (Migrations 011, 012, 015, 024, 026, 028):
-- Tables with SELECT/INSERT/DELETE policies only (no UPDATE policy):
revoke update on public.chat_reports, public.peer_group_messages, public.peer_group_message_reports, public.mentor_reviews, public.mentor_busy_slots from authenticated;
grant select, insert, delete on public.chat_reports to authenticated;
grant select, delete on public.peer_group_messages to authenticated;
grant select, insert, delete on public.peer_group_message_reports to authenticated;
grant select, delete on public.mentor_reviews to authenticated;
grant select, insert, delete on public.mentor_busy_slots to authenticated;

-- Direct chat INSERT revoked (Migration 026; MUST follow the blanket grant above).
-- All inserts route via send-chat-message -> public.mod_insert_chat_message (service_role).
revoke insert on public.chat_messages, public.peer_group_messages from public, anon, authenticated;

-- Direct bookings INSERT revoked (Migration 028; MUST follow the blanket grant above).
-- All inserts route via create-booking -> public.mod_create_booking (service_role).
revoke insert on public.bookings from public, anon, authenticated;

-- Direct mentor_reviews INSERT revoked (Migration 037; MUST follow the blanket grant above).
-- All inserts route via create-review -> public.mod_create_review (service_role).
revoke insert on public.mentor_reviews from public, anon, authenticated;

-- edu_otp_codes & recovery_otp_codes are service_role-only; revokes MUST follow the blanket grant above.
revoke all on table public.edu_otp_codes from public, anon, authenticated;
grant select, insert, update, delete on table public.edu_otp_codes to service_role;

revoke all on table public.recovery_otp_codes from public, anon, authenticated;
grant select, insert, update, delete on table public.recovery_otp_codes to service_role;

-- Atomic EDU OTP RPCs (Migration 031 — service_role only)
create or replace function public.timing_safe_equal_hex(
  p_a text,
  p_b text
)
returns boolean
language plpgsql
immutable
strict
set search_path = public
as $$
declare
  v_a    bytea;
  v_b    bytea;
  v_diff integer := 0;
  v_i    integer;
begin
  if length(p_a) <> 64 or length(p_b) <> 64
     or p_a !~ '^[0-9a-f]{64}$'
     or p_b !~ '^[0-9a-f]{64}$' then
    return false;
  end if;

  v_a := decode(p_a, 'hex');
  v_b := decode(p_b, 'hex');

  for v_i in 0..31 loop
    v_diff := v_diff | (get_byte(v_a, v_i) # get_byte(v_b, v_i));
  end loop;

  return v_diff = 0;
end;
$$;

create or replace function public.issue_edu_otp_code(
  p_user_id    uuid,
  p_edu_email  text,
  p_code_hash  text,
  p_expires_at timestamptz
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cooldown_sec  constant integer := 60;
  v_max_user_hour constant integer := 5;
  v_max_mail_hour constant integer := 3;
  v_email         text;
  v_lock_a        bigint;
  v_lock_b        bigint;
  v_last_created  timestamptz;
  v_user_count    integer;
  v_email_count   integer;
  v_wait_sec      integer;
  v_id            uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: issue_edu_otp_code is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_edu_email, '')));

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  if v_email = '' or position('@' in v_email) = 0 then
    raise exception 'Valid edu_email is required'
      using errcode = '22023';
  end if;

  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid code_hash format'
      using errcode = '22023';
  end if;

  if p_expires_at is null or p_expires_at <= now() or p_expires_at > now() + interval '30 minutes' then
    raise exception 'Invalid expires_at window'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.profiles
    where id = p_user_id
      and status = 'rejected'
  ) then
    return jsonb_build_object(
      'ok', false,
      'status', 'account_rejected'
    );
  end if;

  v_lock_a := hashtextextended('edu_otp_user:' || p_user_id::text, 0);
  v_lock_b := hashtextextended('edu_otp_email:' || v_email, 0);

  if v_lock_a <= v_lock_b then
    perform pg_advisory_xact_lock(v_lock_a);
    if v_lock_b <> v_lock_a then
      perform pg_advisory_xact_lock(v_lock_b);
    end if;
  else
    perform pg_advisory_xact_lock(v_lock_b);
    perform pg_advisory_xact_lock(v_lock_a);
  end if;

  select max(created_at)
    into v_last_created
  from public.edu_otp_codes
  where user_id = p_user_id
    and created_at > now() - make_interval(secs => v_cooldown_sec);

  if v_last_created is not null then
    v_wait_sec := greatest(
      1,
      ceil(extract(epoch from (v_last_created + make_interval(secs => v_cooldown_sec) - now())))::integer
    );
    return jsonb_build_object(
      'ok', false,
      'status', 'cooldown',
      'retry_after_seconds', v_wait_sec
    );
  end if;

  select count(*)::integer
    into v_user_count
  from public.edu_otp_codes
  where user_id = p_user_id
    and created_at > now() - interval '1 hour';

  if v_user_count >= v_max_user_hour then
    return jsonb_build_object(
      'ok', false,
      'status', 'user_rate_limit'
    );
  end if;

  select count(*)::integer
    into v_email_count
  from public.edu_otp_codes
  where edu_email = v_email
    and created_at > now() - interval '1 hour';

  if v_email_count >= v_max_mail_hour then
    return jsonb_build_object(
      'ok', false,
      'status', 'email_rate_limit'
    );
  end if;

  update public.edu_otp_codes
  set consumed_at = now()
  where user_id = p_user_id
    and edu_email = v_email
    and consumed_at is null;

  insert into public.edu_otp_codes (user_id, edu_email, code_hash, expires_at)
  values (p_user_id, v_email, p_code_hash, p_expires_at)
  returning id into v_id;

  return jsonb_build_object(
    'ok', true,
    'id', v_id,
    'expires_at', p_expires_at
  );
end;
$$;

create or replace function public.consume_otp_attempt(
  p_user_id   uuid,
  p_edu_email text,
  p_code_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_max_attempts constant integer := 5;
  v_email        text;
  v_id           uuid;
  v_attempts     smallint;
  v_consumed_at  timestamptz;
  v_matched      boolean;
  v_diag_att     smallint;
  v_diag_exp     timestamptz;
  v_diag_cons    timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: consume_otp_attempt is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_edu_email, '')));

  if p_user_id is null or v_email = '' or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid consume_otp_attempt arguments'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.profiles
    where id = p_user_id
      and status = 'rejected'
  ) then
    return jsonb_build_object(
      'ok', false,
      'status', 'account_rejected'
    );
  end if;

  update public.edu_otp_codes
  set
    attempts = attempts + 1,
    consumed_at = case
      when public.timing_safe_equal_hex(code_hash, p_code_hash) or attempts + 1 >= v_max_attempts
        then now()
      else null
    end
  where user_id = p_user_id
    and edu_email = v_email
    and attempts < v_max_attempts
    and consumed_at is null
    and expires_at > now()
  returning
    id,
    attempts,
    consumed_at,
    public.timing_safe_equal_hex(code_hash, p_code_hash)
  into v_id, v_attempts, v_consumed_at, v_matched;

  if not found then
    select attempts, expires_at, consumed_at
      into v_diag_att, v_diag_exp, v_diag_cons
    from public.edu_otp_codes
    where user_id = p_user_id
      and edu_email = v_email
    order by created_at desc, id desc
    limit 1;

    if not found then
      return jsonb_build_object('ok', false, 'status', 'no_active_code');
    end if;

    if v_diag_att >= v_max_attempts then
      return jsonb_build_object('ok', false, 'status', 'too_many_attempts', 'attempts_remaining', 0);
    end if;

    if v_diag_cons is null and v_diag_exp <= now() then
      return jsonb_build_object('ok', false, 'status', 'expired');
    end if;

    return jsonb_build_object('ok', false, 'status', 'no_active_code');
  end if;

  if v_matched then
    begin
      update public.profiles
      set
        edu_verified = true,
        edu_email = v_email
      where id = p_user_id
        and status <> 'rejected';

      if not found then
        update public.edu_otp_codes
        set consumed_at = null, attempts = greatest(0, attempts - 1)
        where id = v_id;

        return jsonb_build_object(
          'ok', false,
          'status', 'account_rejected'
        );
      end if;
    exception
      when unique_violation then
        update public.edu_otp_codes
        set consumed_at = null, attempts = greatest(0, attempts - 1)
        where id = v_id;

        return jsonb_build_object(
          'ok', false,
          'status', 'email_already_verified'
        );
    end;

    return jsonb_build_object(
      'ok', true,
      'status', 'verified',
      'id', v_id
    );
  end if;

  return jsonb_build_object(
    'ok', false,
    'status', case when v_attempts >= v_max_attempts then 'too_many_attempts' else 'invalid_code' end,
    'attempts_remaining', greatest(0, v_max_attempts - v_attempts)
  );
end;
$$;

-- Atomic Password Recovery OTP RPCs (Migration 033 — service_role only)
create or replace function public.issue_recovery_otp_code(
  p_email      text,
  p_code_hash  text,
  p_expires_at timestamptz,
  p_ip_hash    text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cooldown_sec   constant integer := 60;
  v_max_email_hour constant integer := 3;
  v_max_ip_hour    constant integer := 20;
  v_email          text;
  v_ip_hash        text;
  v_lock_a         bigint;
  v_lock_b         bigint;
  v_last_created   timestamptz;
  v_email_count    integer;
  v_ip_count       integer;
  v_wait_sec       integer;
  v_user_id        uuid;
  v_profile_status text;
  v_id             uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: issue_recovery_otp_code is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));
  v_ip_hash := nullif(lower(btrim(coalesce(p_ip_hash, ''))), '');

  if v_email = '' or position('@' in v_email) <= 1 or length(v_email) > 320 then
    raise exception 'Valid email is required'
      using errcode = '22023';
  end if;

  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid code_hash format'
      using errcode = '22023';
  end if;

  if v_ip_hash is not null and v_ip_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid ip_hash format'
      using errcode = '22023';
  end if;

  if p_expires_at is null or p_expires_at <= now() or p_expires_at > now() + interval '15 minutes' then
    raise exception 'Invalid expires_at window'
      using errcode = '22023';
  end if;

  v_lock_a := hashtextextended('recovery_otp_email:' || v_email, 0);
  if v_ip_hash is not null then
    v_lock_b := hashtextextended('recovery_otp_ip:' || v_ip_hash, 0);
    if v_lock_a <= v_lock_b then
      perform pg_advisory_xact_lock(v_lock_a);
      if v_lock_b <> v_lock_a then
        perform pg_advisory_xact_lock(v_lock_b);
      end if;
    else
      perform pg_advisory_xact_lock(v_lock_b);
      perform pg_advisory_xact_lock(v_lock_a);
    end if;
  else
    perform pg_advisory_xact_lock(v_lock_a);
  end if;

  select max(created_at)
    into v_last_created
  from public.recovery_otp_codes
  where email = v_email
    and created_at > now() - make_interval(secs => v_cooldown_sec);

  if v_last_created is not null then
    v_wait_sec := greatest(
      1,
      ceil(extract(epoch from (v_last_created + make_interval(secs => v_cooldown_sec) - now())))::integer
    );
    return jsonb_build_object(
      'ok', false,
      'status', 'cooldown',
      'retry_after_seconds', v_wait_sec
    );
  end if;

  select count(*)::integer
    into v_email_count
  from public.recovery_otp_codes
  where email = v_email
    and created_at > now() - interval '1 hour';

  if v_email_count >= v_max_email_hour then
    return jsonb_build_object(
      'ok', false,
      'status', 'email_rate_limit'
    );
  end if;

  if v_ip_hash is not null then
    select count(*)::integer
      into v_ip_count
    from public.recovery_otp_codes
    where request_ip_hash = v_ip_hash
      and created_at > now() - interval '1 hour';

    if v_ip_count >= v_max_ip_hour then
      return jsonb_build_object(
        'ok', false,
        'status', 'ip_rate_limit'
      );
    end if;
  end if;

  select u.id
    into v_user_id
  from auth.users u
  where lower(u.email) = v_email
    and u.deleted_at is null
    and coalesce(u.is_sso_user, false) = false
    and (u.banned_until is null or u.banned_until <= now())
  order by u.created_at asc
  limit 1;

  if v_user_id is not null then
    select p.status
      into v_profile_status
    from public.profiles p
    where p.id = v_user_id;
  end if;

  update public.recovery_otp_codes
  set consumed_at = now()
  where email = v_email
    and consumed_at is null;

  if v_user_id is null
     or v_profile_status is null
     or v_profile_status = 'rejected'
     or exists (select 1 from public.account_deletion_jobs j where j.user_id = v_user_id) then
    insert into public.recovery_otp_codes (
      user_id, email, code_hash, request_ip_hash, expires_at, consumed_at
    )
    values (
      null, v_email, repeat('0', 64), v_ip_hash, p_expires_at, now()
    );

    return jsonb_build_object(
      'ok', true,
      'should_send', false
    );
  end if;

  insert into public.recovery_otp_codes (
    user_id, email, code_hash, request_ip_hash, expires_at
  )
  values (
    v_user_id, v_email, p_code_hash, v_ip_hash, p_expires_at
  )
  returning id into v_id;

  return jsonb_build_object(
    'ok', true,
    'should_send', true,
    'id', v_id,
    'expires_at', p_expires_at
  );
end;
$$;

create or replace function public.consume_recovery_otp_attempt(
  p_email     text,
  p_code_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_max_attempts constant integer := 5;
  v_email        text;
  v_id           uuid;
  v_user_id      uuid;
  v_attempts     smallint;
  v_consumed_at  timestamptz;
  v_matched      boolean;
  v_diag_att     smallint;
  v_diag_exp     timestamptz;
  v_diag_cons    timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: consume_recovery_otp_attempt is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));

  if v_email = '' or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid consume_recovery_otp_attempt arguments'
      using errcode = '22023';
  end if;

  update public.recovery_otp_codes
  set
    attempts = attempts + 1,
    consumed_at = case
      when public.timing_safe_equal_hex(code_hash, p_code_hash) or attempts + 1 >= v_max_attempts
        then now()
      else null
    end
  where email = v_email
    and user_id is not null
    and attempts < v_max_attempts
    and consumed_at is null
    and expires_at > now()
  returning
    id,
    user_id,
    attempts,
    consumed_at,
    public.timing_safe_equal_hex(code_hash, p_code_hash)
  into v_id, v_user_id, v_attempts, v_consumed_at, v_matched;

  if not found then
    select attempts, expires_at, consumed_at
      into v_diag_att, v_diag_exp, v_diag_cons
    from public.recovery_otp_codes
    where email = v_email
      and user_id is not null
    order by created_at desc, id desc
    limit 1;

    if not found then
      return jsonb_build_object('ok', false, 'status', 'no_active_code');
    end if;

    if v_diag_att >= v_max_attempts then
      return jsonb_build_object('ok', false, 'status', 'too_many_attempts', 'attempts_remaining', 0);
    end if;

    if v_diag_cons is null and v_diag_exp <= now() then
      return jsonb_build_object('ok', false, 'status', 'expired');
    end if;

    return jsonb_build_object('ok', false, 'status', 'no_active_code');
  end if;

  if v_matched then
    if exists (
      select 1
      from public.profiles p
      where p.id = v_user_id
        and p.status = 'rejected'
    ) or not exists (
      select 1
      from auth.users u
      where u.id = v_user_id
        and lower(u.email) = v_email
        and u.deleted_at is null
        and coalesce(u.is_sso_user, false) = false
        and (u.banned_until is null or u.banned_until <= now())
    ) then
      return jsonb_build_object(
        'ok', false,
        'status', 'account_rejected'
      );
    end if;

    return jsonb_build_object(
      'ok', true,
      'status', 'verified',
      'id', v_id,
      'user_id', v_user_id
    );
  end if;

  return jsonb_build_object(
    'ok', false,
    'status', case when v_attempts >= v_max_attempts then 'too_many_attempts' else 'invalid_code' end,
    'attempts_remaining', greatest(0, v_max_attempts - v_attempts)
  );
end;
$$;

-- Function EXECUTE privileges (Supabase grants EXECUTE to anon by default; hardened in 015, 018, 019 & 035)
revoke all on function public.is_approved() from public, anon;
grant execute on function public.is_approved() to authenticated, service_role;
revoke all on function public.is_approved(uuid) from public, anon, authenticated;
grant execute on function public.is_approved(uuid) to service_role;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;
revoke all on function public.is_not_rejected() from public, anon;
grant execute on function public.is_not_rejected() to authenticated, service_role;
revoke execute on function public.is_approved_group_member(uuid) from public, anon;
grant execute on function public.is_approved_group_member(uuid) to authenticated, service_role;
revoke execute on function public.get_my_private_profile() from public, anon;
grant execute on function public.get_my_private_profile() to authenticated, service_role;
revoke execute on function public.admin_list_profiles() from public, anon;
grant execute on function public.admin_list_profiles() to authenticated, service_role;
revoke all on function public.submit_student_id(text) from public, anon;
grant execute on function public.submit_student_id(text) to authenticated, service_role;
revoke all on function public.set_my_avatar_url() from public, anon;
grant execute on function public.set_my_avatar_url() to authenticated, service_role;
revoke execute on function public.create_booking(uuid, text, timestamptz, text, text, integer) from public, anon;
grant execute on function public.create_booking(uuid, text, timestamptz, text, text, integer) to authenticated, service_role;
revoke all on function public.mod_create_booking(uuid, uuid, text, timestamptz, text, text, integer) from public, anon, authenticated;
grant execute on function public.mod_create_booking(uuid, uuid, text, timestamptz, text, text, integer) to service_role;
revoke all on function public.mod_create_review(uuid, uuid, uuid, smallint, text) from public, anon, authenticated;
grant execute on function public.mod_create_review(uuid, uuid, uuid, smallint, text) to service_role;
revoke all on function public.mod_insert_chat_message(text, uuid, uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function public.mod_insert_chat_message(text, uuid, uuid, text, text, text, text) to service_role;
revoke all on function public.timing_safe_equal_hex(text, text) from public, anon, authenticated;
grant execute on function public.timing_safe_equal_hex(text, text) to service_role;
revoke all on function public.issue_edu_otp_code(uuid, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.issue_edu_otp_code(uuid, text, text, timestamptz) to service_role;
revoke all on function public.consume_otp_attempt(uuid, text, text) from public, anon, authenticated;
grant execute on function public.consume_otp_attempt(uuid, text, text) to service_role;
revoke all on function public.issue_recovery_otp_code(text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.issue_recovery_otp_code(text, text, timestamptz, text) to service_role;
revoke all on function public.consume_recovery_otp_attempt(text, text) from public, anon, authenticated;
grant execute on function public.consume_recovery_otp_attempt(text, text) to service_role;
revoke execute on function public.enforce_booking_integrity() from public, anon, authenticated;
revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;
revoke execute on function public.enforce_kit_task_immutability() from public, anon, authenticated;
revoke execute on function public.enforce_group_membership_update_integrity() from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.sync_mentor_aura_from_reviews() from public, anon, authenticated;

-- Private storage bucket policies (mentor-ids, chat-attachments) and public avatars (Migrations 010 & 012)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('mentor-ids', 'mentor-ids', false, 10485760, array['image/jpeg', 'image/png', 'image/webp', 'image/heic'])
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;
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

-- Ensure legacy rogue generic storage policies never coexist with scoped policies (Migration 016)
drop policy if exists "Public read mentor-ids" on storage.objects;
drop policy if exists "Authenticated upload chat-attachments" on storage.objects;
drop policy if exists "Authenticated read chat-attachments" on storage.objects;
drop policy if exists "Authenticated upload mentor-ids" on storage.objects;

-- Hardened mentor-ids RLS policies (Migrations 012 & 023: TO authenticated, exact lowercase <uid>.jpg, non-rejected writes)
drop policy if exists "Users upload own mentor ID, admins read all" on storage.objects;
create policy "Users upload own mentor ID, admins read all"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      (name = lower((select auth.uid())::text) || '.jpg' and public.is_not_rejected())
      or public.is_admin()
    )
  );

drop policy if exists "Users insert own mentor ID" on storage.objects;
create policy "Users insert own mentor ID"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'mentor-ids'
    and public.can_write_own_mentor_id()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

drop policy if exists "Users update own mentor ID" on storage.objects;
create policy "Users update own mentor ID"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and public.can_write_own_mentor_id()
    and name = lower((select auth.uid())::text) || '.jpg'
  )
  with check (
    bucket_id = 'mentor-ids'
    and public.can_write_own_mentor_id()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

-- Hardened chat-attachments RLS policies (Migrations 019, 022 & 035: TO authenticated, single-level folder, sender match)
drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
create policy "Authenticated users upload chat attachments"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'chat-attachments'
    and public.is_approved()
    and array_length(storage.foldername(name), 1) = 1
    and (storage.foldername(name))[1] = lower((select auth.uid())::text)
    and split_part(name, '/', 2) ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*$'
    and position('..' in name) = 0
  );

drop policy if exists "Authenticated users read chat attachments" on storage.objects;
create policy "Authenticated users read chat attachments"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'chat-attachments'
    and (
      public.is_admin()
      or (
        public.is_approved()
        and (
          lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
          or exists (
            select 1
            from public.chat_messages m
            join public.chat_threads t on t.id = m.thread_id
            where (t.student_id = (select auth.uid()) or t.mentor_id = (select auth.uid()))
              and lower(m.sender_id::text) = lower((storage.foldername(name))[1])
              and (
                m.image_url = 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
                or m.pdf_url = 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
              )
          )
        )
      )
    )
  );

-- Scoped avatars SELECT policy (Migration 036: prevents bucket listing/UUID enumeration while
-- keeping public /object/public/avatars/<uid>.jpg URLs working via storage.buckets.public = true)
drop policy if exists "Anyone reads avatars" on storage.objects;
drop policy if exists "Users read own avatar, admins read all" on storage.objects;
create policy "Users read own avatar, admins read all"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'avatars'
    and (
      public.is_admin()
      or (
        public.is_not_rejected()
        and name = lower((select auth.uid())::text) || '.jpg'
      )
    )
  );

drop policy if exists "Users upload own avatar" on storage.objects;
create policy "Users upload own avatar"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'avatars'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

drop policy if exists "Users update own avatar" on storage.objects;
create policy "Users update own avatar"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'avatars'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  )
  with check (
    bucket_id = 'avatars'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  );

-- Owner and approved-admin DELETE policies across all 3 buckets (Migration 029 / F-15)
drop policy if exists "Users delete own mentor ID, admins delete any" on storage.objects;
create policy "Users delete own mentor ID, admins delete any"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      public.is_admin()
      or (
        public.can_write_own_mentor_id()
        and name = lower((select auth.uid())::text) || '.jpg'
      )
    )
  );

drop policy if exists "Users delete own avatar, admins delete any" on storage.objects;
create policy "Users delete own avatar, admins delete any"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'avatars'
    and (
      public.is_admin()
      or (
        public.is_not_rejected()
        and name = lower((select auth.uid())::text) || '.jpg'
      )
    )
  );

drop policy if exists "Approved owners delete own chat attachments, admins delete any" on storage.objects;
create policy "Approved owners delete own chat attachments, admins delete any"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'chat-attachments'
    and (
      public.is_admin()
      or (
        public.is_approved()
        and array_length(storage.foldername(name), 1) = 1
        and lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
        and position('..' in name) = 0
        and not exists (
          select 1
          from public.chat_messages m
          where m.sender_id = (select auth.uid())
            and (
              m.image_url = 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
              or m.pdf_url = 'https://REPLACE_ME_PROJECT_REF.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
            )
        )
      )
    )
  );

-- Per-user storage usage view (Migration 029 / F-15: security_invoker = true, service_role only)
create or replace view public.storage_usage_by_user
with (security_invoker = true) as
select
  coalesce(
    case
      when o.bucket_id in ('mentor-ids', 'avatars')
           and o.name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$'
        then lower(left(o.name, 36))::uuid
      when o.bucket_id = 'chat-attachments'
           and split_part(o.name, '/', 1) ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        then lower(split_part(o.name, '/', 1))::uuid
      else null
    end,
    o.owner
  ) as user_id,
  o.bucket_id,
  count(*)::bigint as object_count,
  coalesce(
    sum(
      case
        when char_length(o.metadata ->> 'size') <= 18
             and (o.metadata ->> 'size') ~ '^[0-9]+$'
          then (o.metadata ->> 'size')::bigint
        else 0::bigint
      end
    ),
    0::bigint
  )::bigint as total_bytes,
  max(o.created_at) as last_upload_at
from storage.objects o
where o.bucket_id in ('mentor-ids', 'chat-attachments', 'avatars')
group by 1, o.bucket_id;

revoke all on public.storage_usage_by_user from public, anon, authenticated;
grant select on public.storage_usage_by_user to service_role;

-- ==========================================
-- ACCOUNT DELETION QUEUE, RPCS, LAST-ADMIN GUARDS, CALENDAR CLEANUP & RETENTION VIEW (Migration 038 / F-23)
-- ==========================================
create table if not exists public.account_deletion_jobs (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.account_deletion_jobs enable row level security;
revoke all on public.account_deletion_jobs from public, anon, authenticated;
grant select, insert, update, delete on public.account_deletion_jobs to service_role;

create table if not exists public.account_deletion_storage_queue (
  user_id uuid not null references public.account_deletion_jobs(user_id) on delete cascade,
  bucket_id text not null check (bucket_id in ('mentor-ids', 'avatars', 'chat-attachments')),
  object_name text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, bucket_id, object_name)
);

create index if not exists idx_account_deletion_storage_queue_bucket_object
  on public.account_deletion_storage_queue (bucket_id, object_name);

alter table public.account_deletion_storage_queue enable row level security;
revoke all on public.account_deletion_storage_queue from public, anon, authenticated;
grant select, insert, update, delete on public.account_deletion_storage_queue to service_role;

create or replace function public.block_profile_insert_during_deletion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || lower(new.id::text)));

  if exists (
    select 1
    from public.account_deletion_jobs j
    where j.user_id = new.id
  ) then
    raise exception 'Account deletion is in progress'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.block_profile_insert_during_deletion() from public, anon, authenticated;

drop trigger if exists trg_block_profile_insert_during_deletion on public.profiles;
create trigger trg_block_profile_insert_during_deletion
  before insert on public.profiles
  for each row execute function public.block_profile_insert_during_deletion();

create or replace function public.block_storage_write_during_deletion()
returns trigger
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_uid uuid;
begin
  if coalesce(auth.role(), '') in ('', 'service_role') then
    return new;
  end if;

  v_uid := (select auth.uid());
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || lower(v_uid::text)));

    if exists (
      select 1
      from public.account_deletion_jobs j
      where j.user_id = v_uid
    ) then
      raise exception 'Account deletion is in progress'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.block_storage_write_during_deletion() from public, anon, authenticated;

drop trigger if exists trg_block_storage_write_during_deletion on storage.objects;
create trigger trg_block_storage_write_during_deletion
  before insert or update on storage.objects
  for each row execute function public.block_storage_write_during_deletion();

create or replace function public.block_queued_attachment_reuse()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_img_path text;
  v_pdf_path text;
  v_lock_path text;
begin
  if new.image_url is not null then
    v_img_path := substring(new.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)');
  end if;
  if new.pdf_url is not null then
    v_pdf_path := substring(new.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)');
  end if;

  for v_lock_path in
    select distinct p
    from (values (v_img_path), (v_pdf_path)) as t(p)
    where p is not null and p <> ''
    order by p asc
  loop
    perform pg_advisory_xact_lock(hashtext('btdt_chat_attachment:' || v_lock_path));
  end loop;

  if v_img_path is not null and exists (
    select 1
    from public.account_deletion_storage_queue q
    where q.bucket_id = 'chat-attachments'
      and q.object_name = v_img_path
  ) then
    raise exception 'Chat image attachment is no longer available'
      using errcode = '23503';
  end if;

  if v_pdf_path is not null and exists (
    select 1
    from public.account_deletion_storage_queue q
    where q.bucket_id = 'chat-attachments'
      and q.object_name = v_pdf_path
  ) then
    raise exception 'Chat PDF attachment is no longer available'
      using errcode = '23503';
  end if;

  return new;
end;
$$;

revoke all on function public.block_queued_attachment_reuse() from public, anon, authenticated;

drop trigger if exists trg_block_queued_attachment_reuse on public.chat_messages;
create trigger trg_block_queued_attachment_reuse
  before insert or update of image_url, pdf_url on public.chat_messages
  for each row execute function public.block_queued_attachment_reuse();

create or replace function public.delete_user_account(
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_role            text;
  v_status          text;
  v_auth_email      text;
  v_uid_lower       text;
  v_deleted_profile boolean := false;
  v_other_admins    bigint;
  v_candidate_urls  text[] := '{}'::text[];
  v_lock_path       text;
  v_mentor_ids      text[] := '{}'::text[];
  v_avatars         text[] := '{}'::text[];
  v_chat_files      text[] := '{}'::text[];
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: delete_user_account is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  v_uid_lower := lower(p_user_id::text);
  perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || v_uid_lower));

  select lower(btrim(u.email))
    into v_auth_email
  from auth.users u
  where u.id = p_user_id;

  if not found then
    return jsonb_build_object(
      'user_id', p_user_id,
      'deleted_profile', false,
      'auth_user_exists', false,
      'storage_objects', jsonb_build_object(
        'mentor-ids', '[]'::jsonb,
        'avatars', '[]'::jsonb,
        'chat-attachments', '[]'::jsonb
      )
    );
  end if;

  select p.role, p.status
    into v_role, v_status
  from public.profiles p
  where p.id = p_user_id;

  if found and v_role = 'admin' and v_status = 'approved' then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));
  end if;

  select p.role, p.status
    into v_role, v_status
  from public.profiles p
  where p.id = p_user_id
  for update;

  if found then
    if v_role = 'admin' and v_status = 'approved' then
      perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));

      select count(*)
        into v_other_admins
      from public.profiles p
      where p.role = 'admin'
        and p.status = 'approved'
        and p.id <> p_user_id;

      if v_other_admins = 0 then
        raise exception 'Cannot delete the last approved admin account'
          using errcode = 'P0001';
      end if;
    end if;

    perform 1
    from public.chat_threads t
    where t.student_id = p_user_id
       or t.mentor_id = p_user_id
    order by t.id asc
    for update;

    select coalesce(array_agg(distinct u), '{}'::text[])
      into v_candidate_urls
    from (
      select m.image_url as u
      from public.chat_messages m
      join public.chat_threads t on t.id = m.thread_id
      where (t.student_id = p_user_id or t.mentor_id = p_user_id)
        and m.image_url is not null
      union
      select m.pdf_url as u
      from public.chat_messages m
      join public.chat_threads t on t.id = m.thread_id
      where (t.student_id = p_user_id or t.mentor_id = p_user_id)
        and m.pdf_url is not null
    ) urls;

    insert into public.account_deletion_jobs (user_id)
    values (p_user_id)
    on conflict (user_id) do nothing;

    delete from public.profiles
    where id = p_user_id;

    v_deleted_profile := true;
  else
    insert into public.account_deletion_jobs (user_id)
    values (p_user_id)
    on conflict (user_id) do nothing;
  end if;

  delete from public.edu_otp_codes where user_id = p_user_id;
  delete from public.recovery_otp_codes
  where user_id = p_user_id
     or (v_auth_email is not null and v_auth_email <> '' and email = v_auth_email);

  insert into public.account_deletion_storage_queue (user_id, bucket_id, object_name)
  select p_user_id, 'mentor-ids', o.name
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
    and (
      o.owner = p_user_id
      or lower(o.name) = v_uid_lower || '.jpg'
      or lower(o.name) like v_uid_lower || '.%'
      or lower(split_part(o.name, '/', 1)) = v_uid_lower
    )
  on conflict (user_id, bucket_id, object_name) do nothing;

  insert into public.account_deletion_storage_queue (user_id, bucket_id, object_name)
  select p_user_id, 'avatars', o.name
  from storage.objects o
  where o.bucket_id = 'avatars'
    and (
      o.owner = p_user_id
      or lower(o.name) = v_uid_lower || '.jpg'
      or lower(o.name) like v_uid_lower || '.%'
      or lower(o.name) like v_uid_lower || '_%'
      or lower(o.name) like v_uid_lower || '-%'
      or lower(split_part(o.name, '/', 1)) = v_uid_lower
    )
  on conflict (user_id, bucket_id, object_name) do nothing;

  for v_lock_path in
    select distinct path
    from (
      select o.name as path
      from storage.objects o
      where o.bucket_id = 'chat-attachments'
        and (
          o.owner = p_user_id
          or lower(split_part(o.name, '/', 1)) = v_uid_lower
        )
      union
      select substring(c.url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') as path
      from unnest(v_candidate_urls) as c(url)
      union
      select q.object_name as path
      from public.account_deletion_storage_queue q
      where q.user_id = p_user_id
        and q.bucket_id = 'chat-attachments'
    ) candidates
    where path is not null
      and path <> ''
      and position('..' in path) = 0
    order by path asc
  loop
    perform pg_advisory_xact_lock(hashtext('btdt_chat_attachment:' || v_lock_path));
  end loop;

  with own_chat_objects as (
    select o.name
    from storage.objects o
    where o.bucket_id = 'chat-attachments'
      and (
        o.owner = p_user_id
        or lower(split_part(o.name, '/', 1)) = v_uid_lower
      )
      and not exists (
        select 1
        from public.chat_messages m
        where substring(m.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
           or substring(m.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
      )
  ),
  unreferenced_thread_objects as (
    select o.name
    from unnest(v_candidate_urls) as c(url)
    cross join lateral (
      select substring(c.url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') as extracted_path
    ) p
    join storage.objects o
      on o.bucket_id = 'chat-attachments'
     and o.name = p.extracted_path
    where p.extracted_path is not null
      and p.extracted_path <> ''
      and position('..' in p.extracted_path) = 0
      and not exists (
        select 1
        from public.chat_messages m
        where m.image_url = c.url
           or m.pdf_url = c.url
           or substring(m.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
           or substring(m.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
      )
  )
  insert into public.account_deletion_storage_queue (user_id, bucket_id, object_name)
  select p_user_id, 'chat-attachments', name
  from (
    select name from own_chat_objects
    union
    select name from unreferenced_thread_objects
  ) all_chat
  on conflict (user_id, bucket_id, object_name) do nothing;

  delete from public.account_deletion_storage_queue q
  where q.user_id = p_user_id
    and (
      not exists (
        select 1
        from storage.objects o
        where o.bucket_id = q.bucket_id
          and o.name = q.object_name
      )
      or (
        q.bucket_id = 'chat-attachments'
        and exists (
          select 1
          from public.chat_messages m
          where substring(m.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = q.object_name
             or substring(m.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = q.object_name
        )
      )
    );

  select coalesce(array_agg(q.object_name order by q.object_name), '{}'::text[])
    into v_mentor_ids
  from public.account_deletion_storage_queue q
  where q.user_id = p_user_id and q.bucket_id = 'mentor-ids';

  select coalesce(array_agg(q.object_name order by q.object_name), '{}'::text[])
    into v_avatars
  from public.account_deletion_storage_queue q
  where q.user_id = p_user_id and q.bucket_id = 'avatars';

  select coalesce(array_agg(q.object_name order by q.object_name), '{}'::text[])
    into v_chat_files
  from public.account_deletion_storage_queue q
  where q.user_id = p_user_id and q.bucket_id = 'chat-attachments';

  return jsonb_build_object(
    'user_id', p_user_id,
    'deleted_profile', v_deleted_profile,
    'auth_user_exists', true,
    'storage_objects', jsonb_build_object(
      'mentor-ids', to_jsonb(v_mentor_ids),
      'avatars', to_jsonb(v_avatars),
      'chat-attachments', to_jsonb(v_chat_files)
    )
  );
end;
$$;

revoke all on function public.delete_user_account(uuid) from public, anon, authenticated;
grant execute on function public.delete_user_account(uuid) to service_role;

create or replace function public.finalize_user_account_deletion(
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: finalize_user_account_deletion is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  delete from public.account_deletion_jobs
  where user_id = p_user_id;

  return jsonb_build_object(
    'user_id', p_user_id,
    'finalized', true
  );
end;
$$;

revoke all on function public.finalize_user_account_deletion(uuid) from public, anon, authenticated;
grant execute on function public.finalize_user_account_deletion(uuid) to service_role;

create or replace function public.prevent_last_admin_demotion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_other_admins bigint;
begin
  if old.role = 'admin'
     and old.status = 'approved'
     and (new.role is distinct from 'admin' or new.status is distinct from 'approved') then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));

    select count(*)
      into v_other_admins
    from public.profiles p
    where p.role = 'admin'
      and p.status = 'approved'
      and p.id <> old.id;

    if v_other_admins = 0 then
      raise exception 'Cannot demote or reject the last approved admin account'
        using errcode = 'P0001';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.prevent_last_admin_demotion() from public, anon, authenticated;

drop trigger if exists trg_prevent_last_admin_demotion on public.profiles;
create trigger trg_prevent_last_admin_demotion
  before update of role, status on public.profiles
  for each row
  when (
    old.role = 'admin'
    and old.status = 'approved'
    and (new.role is distinct from 'admin' or new.status is distinct from 'approved')
  )
  execute function public.prevent_last_admin_demotion();

create or replace function public.prevent_last_admin_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_other_admins bigint;
begin
  if old.role = 'admin' and old.status = 'approved' then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));

    select count(*)
      into v_other_admins
    from public.profiles p
    where p.role = 'admin'
      and p.status = 'approved'
      and p.id <> old.id;

    if v_other_admins = 0 then
      raise exception 'Cannot delete the last approved admin account'
        using errcode = 'P0001';
    end if;
  end if;

  return old;
end;
$$;

revoke all on function public.prevent_last_admin_delete() from public, anon, authenticated;

drop trigger if exists trg_prevent_last_admin_delete on public.profiles;
create trigger trg_prevent_last_admin_delete
  before delete on public.profiles
  for each row
  when (old.role = 'admin' and old.status = 'approved')
  execute function public.prevent_last_admin_delete();

create or replace function public.cleanup_busy_slots_on_calendar_disconnect()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (old.calendar_connected is true and new.calendar_connected is distinct from true)
     or (old.role = 'mentor' and new.role is distinct from 'mentor')
     or (old.status = 'approved' and new.status is distinct from 'approved') then
    delete from public.mentor_busy_slots
    where mentor_id = new.id;
  end if;
  return new;
end;
$$;

revoke all on function public.cleanup_busy_slots_on_calendar_disconnect() from public, anon, authenticated;

drop trigger if exists trg_cleanup_busy_slots_on_calendar_disconnect on public.profiles;
create trigger trg_cleanup_busy_slots_on_calendar_disconnect
  after update of calendar_connected, role, status on public.profiles
  for each row
  when (
    (old.calendar_connected is true and new.calendar_connected is distinct from true)
    or (old.role = 'mentor' and new.role is distinct from 'mentor')
    or (old.status = 'approved' and new.status is distinct from 'approved')
  )
  execute function public.cleanup_busy_slots_on_calendar_disconnect();

create or replace function public.enforce_busy_slot_calendar_connected()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_status text;
  v_connected boolean;
begin
  if coalesce(auth.role(), '') in ('', 'service_role') then
    return new;
  end if;

  select p.role, p.status, p.calendar_connected
    into v_role, v_status, v_connected
  from public.profiles p
  where p.id = new.mentor_id
  for share;

  if not found
     or v_role <> 'mentor'
     or v_status <> 'approved'
     or coalesce(v_connected, false) is not true then
    raise exception 'Busy slots require an approved mentor with calendar_connected = true'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke all on function public.enforce_busy_slot_calendar_connected() from public, anon, authenticated;

drop trigger if exists trg_enforce_busy_slot_calendar_connected on public.mentor_busy_slots;
create trigger trg_enforce_busy_slot_calendar_connected
  before insert on public.mentor_busy_slots
  for each row execute function public.enforce_busy_slot_calendar_connected();

create or replace view public.mentor_id_retention_due
with (security_invoker = true) as
with mentor_id_objects as (
  select
    o.id as object_id,
    o.bucket_id,
    o.name as object_name,
    o.created_at as object_created_at,
    o.updated_at as object_updated_at,
    greatest(coalesce(o.updated_at, o.created_at), o.created_at) as object_last_modified_at,
    coalesce(
      case
        when o.name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$'
          then lower(left(o.name, 36))::uuid
        when split_part(o.name, '/', 1) ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
          then lower(split_part(o.name, '/', 1))::uuid
        else null
      end,
      o.owner
    ) as user_id
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
)
select
  m.object_id,
  m.bucket_id,
  m.object_name,
  m.user_id,
  coalesce(p.status, 'orphaned') as profile_status,
  coalesce(p.id_verified_by_admin, false) as id_verified_by_admin,
  p.reviewed_by,
  p.reviewed_at,
  m.object_created_at,
  m.object_updated_at,
  greatest(coalesce(p.reviewed_at, m.object_last_modified_at), m.object_last_modified_at) as decision_at,
  floor(
    extract(
      epoch from (
        now() - greatest(coalesce(p.reviewed_at, m.object_last_modified_at), m.object_last_modified_at)
      )
    ) / 86400.0
  )::integer as days_since_decision
from mentor_id_objects m
left join public.profiles p
  on p.id = m.user_id
where (
  p.id is null
  and m.object_last_modified_at < now() - interval '30 days'
) or (
  p.status in ('approved', 'rejected')
  and greatest(coalesce(p.reviewed_at, m.object_last_modified_at), m.object_last_modified_at) < now() - interval '30 days'
);

revoke all on public.mentor_id_retention_due from public, anon, authenticated;
grant select on public.mentor_id_retention_due to service_role;

-- Service-role-only retention purge audit log & finalizer RPC (Migration 041)
create table if not exists public.mentor_id_purge_log (
  id uuid primary key default gen_random_uuid(),
  object_name text not null,
  user_id uuid references public.profiles(id) on delete set null,
  profile_status text not null,
  decision_at timestamptz not null,
  profile_cleared boolean not null default false,
  purged_at timestamptz not null default now()
);

create index if not exists idx_mentor_id_purge_log_purged_at
  on public.mentor_id_purge_log (purged_at desc);

create index if not exists idx_mentor_id_purge_log_user_id
  on public.mentor_id_purge_log (user_id)
  where user_id is not null;

alter table public.mentor_id_purge_log enable row level security;

revoke all on public.mentor_id_purge_log from public, anon, authenticated;
grant select, insert on public.mentor_id_purge_log to service_role;

create or replace function public.finalize_mentor_id_retention_purge(
  p_object_name text,
  p_user_id uuid default null,
  p_profile_status text default 'orphaned',
  p_decision_at timestamptz default now()
)
returns jsonb
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_object_exists   boolean;
  v_profile_cleared boolean := false;
  v_effective_uid   uuid := p_user_id;
  v_profile_exists  boolean := false;
  v_lower_name      text;
begin
  if coalesce(auth.role(), '') not in ('', 'service_role') then
    raise exception 'finalize_mentor_id_retention_purge requires service_role' using errcode = '42501';
  end if;

  if p_object_name is null
     or char_length(btrim(p_object_name)) = 0
     or p_object_name <> btrim(p_object_name)
     or position('..' in p_object_name) > 0 then
    raise exception 'Invalid object_name' using errcode = '22023';
  end if;

  v_lower_name := lower(p_object_name);

  perform pg_advisory_xact_lock(hashtext('btdt_mentor_id_purge:' || v_lower_name));

  select exists(
    select 1
      from storage.objects o
     where o.bucket_id = 'mentor-ids'
       and o.name = p_object_name
  ) into v_object_exists;

  if v_object_exists then
    return jsonb_build_object(
      'object_name', p_object_name,
      'status', 'skipped_object_still_present',
      'profile_cleared', false
    );
  end if;

  if v_effective_uid is null
     and p_object_name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$' then
    v_effective_uid := lower(left(p_object_name, 36))::uuid;
  end if;

  if v_effective_uid is not null then
    select exists(select 1 from public.profiles where id = v_effective_uid)
      into v_profile_exists;

    if v_profile_exists then
      update public.profiles
         set student_id_url = case
               when student_id_url is not null
                    and split_part(lower(student_id_url), '/storage/v1/object/authenticated/mentor-ids/', 2) = v_lower_name
                 then null
               else student_id_url
             end,
             student_id_purged_at = now()
       where id = v_effective_uid
         and (
           (
             student_id_url is not null
             and split_part(lower(student_id_url), '/storage/v1/object/authenticated/mentor-ids/', 2) = v_lower_name
           )
           or (
             student_id_url is null
             and v_lower_name = lower(v_effective_uid::text) || '.jpg'
           )
         );
      v_profile_cleared := found;
    end if;
  end if;

  insert into public.mentor_id_purge_log (
    object_name,
    user_id,
    profile_status,
    decision_at,
    profile_cleared,
    purged_at
  ) values (
    p_object_name,
    case when v_profile_exists then v_effective_uid else null end,
    coalesce(nullif(btrim(p_profile_status), ''), 'orphaned'),
    coalesce(p_decision_at, now()),
    v_profile_cleared,
    now()
  );

  return jsonb_build_object(
    'object_name', p_object_name,
    'status', 'purged',
    'profile_cleared', v_profile_cleared
  );
end;
$$;

revoke all on function public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz) from public, anon, authenticated;
grant execute on function public.finalize_mentor_id_retention_purge(text, uuid, text, timestamptz) to service_role;
