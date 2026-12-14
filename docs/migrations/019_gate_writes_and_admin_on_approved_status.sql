-- Migration 019: Gate non-onboarding API writes and is_admin() behind status = 'approved'
-- via public.is_approved(uid).
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- Two-Tier Write Model:
--   Tier 1 (Onboarding — PRESERVED for pending users):
--     - Own public.profiles INSERT / UPDATE (trigger still blocks rejected role switches & escalation)
--     - storage.objects uploads to mentor-ids and avatars
--     - .edu OTP verification via Edge Functions (send-edu-otp / verify-edu-otp using service_role)
--   Tier 2 (Post-Approval — GATED by public.is_approved((select auth.uid()))):
--     - bookings INSERT (also requires target mentor_id to have role = 'mentor' and status = 'approved')
--     - chat_threads INSERT (also requires target mentor_id to have role = 'mentor' and status = 'approved')
--     - chat_messages INSERT
--     - kit_tasks INSERT
--     - mentor_busy_slots INSERT
--     - peer_group_messages INSERT
--     - storage.objects chat-attachments INSERT

-- 1. Helper: check whether a user profile exists and is approved.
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

revoke execute on function public.is_approved(uuid) from public, anon;
grant execute on function public.is_approved(uuid) to authenticated, service_role;

-- 2. Harden is_admin(): require BOTH role = 'admin' AND status = 'approved'.
--    Rejecting or setting an admin to pending immediately revokes all admin RLS & RPC access.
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

revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated, service_role;

-- 3. Tier 2 INSERT policies (all scoped TO authenticated + gated by is_approved((select auth.uid()))):

-- 3a. bookings INSERT: caller must be approved; target mentor must be an approved mentor.
drop policy if exists "Students can create bookings" on public.bookings;
create policy "Students can create bookings"
  on public.bookings for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and student_id = (select auth.uid())
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles mp
      where mp.id = mentor_id
        and mp.role = 'mentor'
        and mp.status = 'approved'
    )
  );

-- 3b. chat_threads INSERT: caller must be approved; target mentor must be an approved mentor.
drop policy if exists "Thread participants can create threads" on public.chat_threads;
create policy "Thread participants can create threads"
  on public.chat_threads for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles mp
      where mp.id = mentor_id
        and mp.role = 'mentor'
        and mp.status = 'approved'
    )
    and (
      student_id = (select auth.uid())
      or (
        mentor_id = (select auth.uid())
        and exists (
          select 1
          from public.profiles p
          where p.id = (select auth.uid())
            and p.role in ('mentor', 'admin')
        )
      )
      or public.is_admin()
    )
  );

-- 3c. chat_messages INSERT: caller must be approved and a participant in the thread.
drop policy if exists "Thread participants can send messages" on public.chat_messages;
create policy "Thread participants can send messages"
  on public.chat_messages for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and sender_id = (select auth.uid())
    and exists (
      select 1
      from public.chat_threads t
      where t.id = thread_id
        and (t.student_id = (select auth.uid()) or t.mentor_id = (select auth.uid()))
    )
  );

-- 3d. peer_group_messages INSERT: caller must be approved and an approved member of the group.
drop policy if exists "Approved group members can send group messages" on public.peer_group_messages;
create policy "Approved group members can send group messages"
  on public.peer_group_messages for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and sender_id = (select auth.uid())
    and public.is_approved_group_member(group_id)
  );

-- 3e. mentor_busy_slots INSERT: caller must be approved.
drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
create policy "Mentors can insert own busy slots"
  on public.mentor_busy_slots for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and mentor_id = (select auth.uid())
  );

-- 3f. kit_tasks INSERT: caller must be approved.
drop policy if exists "Users and mentors can insert kit tasks" on public.kit_tasks;
create policy "Users and mentors can insert kit tasks"
  on public.kit_tasks for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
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

-- 3g. storage.objects chat-attachments INSERT: caller must be approved and upload to own folder.
drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
create policy "Authenticated users upload chat attachments"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'chat-attachments'
    and public.is_approved((select auth.uid()))
    and lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
  );
