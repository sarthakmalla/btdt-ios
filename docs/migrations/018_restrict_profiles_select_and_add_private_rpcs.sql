-- Migration 018: Restrict authenticated SELECT on public.profiles to non-PII display columns,
-- scope profiles RLS policies to TO authenticated, and expose private/admin profile reads
-- via SECURITY DEFINER RPCs (get_my_private_profile, admin_list_profiles).
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- IMPORTANT ROLLOUT NOTE:
-- Revoking table-wide SELECT on public.profiles causes unprojected REST queries
-- (e.g. GET /rest/v1/profiles without ?select=...) to return 42501. Deploy this
-- migration to production together with the client PublicProfile/PrivateProfile split.

-- 1. Restrict authenticated SELECT on public.profiles to the 27 public display columns
--    (excludes PII columns: email, edu_email, student_id_url).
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

-- 2. Scope public.profiles RLS policies from PUBLIC to TO authenticated.
drop policy if exists "Public can view approved profiles" on public.profiles;
create policy "Public can view approved profiles"
  on public.profiles for select
  to authenticated
  using (
    status = 'approved'
    or id = (select auth.uid())
    or public.is_admin()
    or exists (
      select 1 from public.bookings b
      where (b.student_id = profiles.id and b.mentor_id = (select auth.uid()))
         or (b.mentor_id = profiles.id and b.student_id = (select auth.uid()))
    )
    or exists (
      select 1 from public.chat_threads t
      where (t.student_id = profiles.id and t.mentor_id = (select auth.uid()))
         or (t.mentor_id = profiles.id and t.student_id = (select auth.uid()))
    )
  );

drop policy if exists "Users can insert own profile" on public.profiles;
create policy "Users can insert own profile"
  on public.profiles for insert
  to authenticated
  with check (
    (id = (select auth.uid()) and role = 'student' and status = 'pending' and edu_verified = false and aura = 0)
    or public.is_admin()
  );

drop policy if exists "Users can update own profile, admins can update any" on public.profiles;
create policy "Users can update own profile, admins can update any"
  on public.profiles for update
  to authenticated
  using (id = (select auth.uid()) or public.is_admin())
  with check (id = (select auth.uid()) or public.is_admin());

-- 3. Self private profile RPC: returns the caller's own full profile row (including email, edu_email, student_id_url).
create or replace function public.get_my_private_profile()
returns setof public.profiles
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := (select auth.uid());
begin
  if caller_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  return query
  select p.*
  from public.profiles p
  where p.id = caller_id;
end;
$$;

-- 4. Admin profiles listing RPC: gated by is_admin() AND approved status.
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

-- 5. Function EXECUTE privileges (revoke from public/anon; grant to authenticated/service_role).
revoke execute on function public.get_my_private_profile() from public, anon;
grant execute on function public.get_my_private_profile() to authenticated, service_role;

revoke execute on function public.admin_list_profiles() from public, anon;
grant execute on function public.admin_list_profiles() to authenticated, service_role;
