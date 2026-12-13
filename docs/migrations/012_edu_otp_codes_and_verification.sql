-- Migration 012: Add edu_otp_codes table for university email OTP verification
-- and harden mentor-ids storage bucket limits + RLS policies for Student ID uploads.
-- Run in Supabase Dashboard -> SQL Editor -> New Query

-- 1. Create edu_otp_codes table (accessed exclusively by Edge Functions via service_role)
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

create index if not exists idx_edu_otp_codes_expires_at
  on public.edu_otp_codes (expires_at);

-- Enable RLS with no anon/authenticated policies (deny-by-default) and revoke direct privileges
alter table public.edu_otp_codes enable row level security;
revoke all on table public.edu_otp_codes from public, anon, authenticated;
grant select, insert, update, delete on table public.edu_otp_codes to service_role;

-- 2. Harden mentor-ids bucket (private, size limit 10 MB, image MIME types only)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'mentor-ids',
  'mentor-ids',
  false,
  10485760,
  array['image/jpeg', 'image/png', 'image/webp', 'image/heic']
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- 3. Harden mentor-ids RLS policies:
--    - Use TO authenticated
--    - Case-insensitive UUID match via lower((select auth.uid())::text)
--    - Explicit WITH CHECK on UPDATE so x-upsert: true works reliably
drop policy if exists "Users upload own mentor ID, admins read all" on storage.objects;
create policy "Users upload own mentor ID, admins read all"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      lower((select auth.uid())::text) = lower(split_part(name, '.', 1))
      or public.is_admin()
    )
  );

drop policy if exists "Users insert own mentor ID" on storage.objects;
create policy "Users insert own mentor ID"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'mentor-ids'
    and lower((select auth.uid())::text) = lower(split_part(name, '.', 1))
  );

drop policy if exists "Users update own mentor ID" on storage.objects;
create policy "Users update own mentor ID"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and lower((select auth.uid())::text) = lower(split_part(name, '.', 1))
  )
  with check (
    bucket_id = 'mentor-ids'
    and lower((select auth.uid())::text) = lower(split_part(name, '.', 1))
  );
