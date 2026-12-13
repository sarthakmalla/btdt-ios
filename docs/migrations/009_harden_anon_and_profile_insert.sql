-- Migration 009: Revoke anon privileges on public tables/sequences and harden profile self-insert RLS
-- Run in Supabase Dashboard -> SQL Editor -> New Query

-- 1. Strip all table and sequence privileges in schema public from the anon role.
--    Authenticated (and privileged/service) roles remain unchanged, and all public tables
--    still require a valid authenticated session + RLS check.
--    (REVOKE is idempotent in PostgreSQL.)
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;

-- 2. Replace the INSERT policy on public.profiles so non-admin users can only create
--    their own profile row as role = 'student' and status = 'pending', preventing
--    privilege escalation (e.g. self-assigning 'admin' or 'approved') on insert.
--    Admins (public.is_admin()) retain unrestricted insert capability.
drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  with check (
    (id = auth.uid() and role = 'student' and status = 'pending')
    or public.is_admin()
  );
