-- Migration 030: Auto-approve student accounts (mentors remain pending until EDU/ID verified or admin-approved)
-- Run in Supabase Dashboard -> SQL Editor AFTER Migration 029.
--
-- Changes:
--   1. public.handle_new_user(): creates new student profiles with status = 'approved'.
--   2. "Users can insert own profile" INSERT RLS policy on public.profiles: allows self-insert
--      with role = 'student' and status = 'approved' (still blocks mentor/admin/verified/aura/media spoofing).
--   3. public.prevent_role_status_escalation(): preserves status = 'pending' enforcement when
--      switching role to 'mentor', keeps existing status if switching back to 'student' (only
--      admins can move pending -> approved), and keeps rejected accounts unable to change role.
--   4. Atomic backfill: transitions existing rows with role = 'student' and status = 'pending'
--      to 'approved' and records ONLY actually updated rows in public.migration_030_backfill_audit
--      (does not touch mentors, admins, or rejected accounts).

begin;

-- 1. Auto-approve new student signups in handle_new_user()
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

revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- 2. Allow authenticated self-insert of own student profile with status = 'approved'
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
      and aura = 0
      and coalesce(edu_email, '') = ''
      and student_id_url is null
      and avatar_url is null
    )
    or public.is_admin()
  );

-- 3. Keep mentor self-promotion gated at status = 'pending'; preserve existing status when switching back to student
create or replace function public.prevent_role_status_escalation()
returns trigger as $$
declare
  jwt_role text := coalesce(auth.role(), '');
  rpc_ctx  text := coalesce(current_setting('btdt.rpc_context', true), '');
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

  if new.student_id_url is distinct from old.student_id_url then
    if rpc_ctx <> 'submit_student_id' then
      raise exception 'student_id_url can only be updated via submit_student_id()' using errcode = '42501';
    end if;
  end if;

  if new.avatar_url is distinct from old.avatar_url then
    if rpc_ctx <> 'set_my_avatar_url' then
      raise exception 'avatar_url can only be updated via set_my_avatar_url()' using errcode = '42501';
    end if;
  end if;

  if public.is_admin() then
    return new;
  end if;

  if new.status is distinct from old.status then
    raise exception 'Only admins can change status' using errcode = '42501';
  end if;
  if new.edu_verified is distinct from old.edu_verified then
    raise exception 'Only admins can verify academic status' using errcode = '42501';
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
    end if;
  end if;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.prevent_role_status_escalation() from public, anon, authenticated;

-- 4. Atomically backfill existing pending students to approved and record ONLY actually updated rows
create table if not exists public.migration_030_backfill_audit (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  previous_status text not null,
  backfilled_at timestamptz not null default now()
);
alter table public.migration_030_backfill_audit enable row level security;
revoke all on table public.migration_030_backfill_audit from public, anon, authenticated;

with updated as (
  update public.profiles
     set status = 'approved'
   where role = 'student'
     and status = 'pending'
  returning id
)
insert into public.migration_030_backfill_audit (user_id, previous_status)
select id, 'pending'
  from updated
on conflict (user_id) do nothing;

commit;

-- ============================================================================
-- Emergency break-glass rollback (run manually ONLY if 030 must be reverted).
-- Restores pre-030 handle_new_user() ('pending'), pre-030 INSERT RLS policy
-- ('pending'), and status = 'pending' ONLY for rows actually backfilled above.
-- WARNING: Do NOT re-run docs/supabase_schema.sql while 030 is rolled back,
-- because canonical schema includes 030 auto-approval.
--
-- begin;
-- create or replace function public.handle_new_user()
-- returns trigger as $$
-- begin
--   insert into public.profiles (id, email, full_name, role, status, home_country)
--   values (
--     new.id,
--     coalesce(new.email, ''),
--     coalesce(
--       nullif(new.raw_user_meta_data->>'full_name', ''),
--       nullif(new.raw_user_meta_data->>'name', ''),
--       split_part(coalesce(new.email, ''), '@', 1)
--     ),
--     'student',
--     'pending',
--     coalesce(new.raw_user_meta_data->>'home_country', '')
--   )
--   on conflict (id) do nothing;
--   return new;
-- end;
-- $$ language plpgsql security definer set search_path = public;
-- revoke execute on function public.handle_new_user() from public, anon, authenticated;
--
-- drop policy if exists "Users can insert own profile" on public.profiles;
-- create policy "Users can insert own profile"
--   on public.profiles for insert
--   to authenticated
--   with check (
--     (
--       id = (select auth.uid())
--       and role = 'student'
--       and status = 'pending'
--       and edu_verified = false
--       and aura = 0
--       and coalesce(edu_email, '') = ''
--       and student_id_url is null
--       and avatar_url is null
--     )
--     or public.is_admin()
--   );
--
-- update public.profiles p
--    set status = a.previous_status
--   from public.migration_030_backfill_audit a
--  where p.id = a.user_id
--    and p.role = 'student'
--    and p.status = 'approved';
-- commit;
-- ============================================================================
