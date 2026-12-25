-- Migration 035: Close rejected/pending-user RLS gaps, group_memberships INSERT spoof/oracle, and is_approved(uuid) status oracle
-- Run in Supabase Dashboard -> SQL Editor AFTER Migration 034.
-- Note: Update the default project host (pfyswwiwbzbzkiuignxw.supabase.co) in Section 4 if applying to a different project.
-- Rollback script: docs/migrations/rollbacks/035_harden_rejected_pending_rls_and_is_approved_rollback.sql
--
-- What this migration enforces:
--   1. Adds parameterless SECURITY DEFINER helper public.is_approved() (checking auth.uid() only;
--      no parameter -> no cross-user status oracle), granted to authenticated & service_role.
--   2. Hardens public.is_approved_group_member(uuid) to require public.is_approved(), blocking
--      rejected/pending prior group members from reading peer_group_messages, group member lists,
--      fellow member profiles, and inserting peer_group_message_reports.
--   3. Hardens group_memberships INSERT/UPDATE policies (TO authenticated, public.is_approved(),
--      reviewed_by IS NULL on INSERT and UPDATE WITH CHECK), bookings UPDATE, and kit_tasks
--      UPDATE/DELETE (TO authenticated + public.is_approved() on participant/owner/mentor branches).
--   4. Repoints all 8 existing RLS policies calling public.is_approved((select auth.uid()))
--      to parameterless public.is_approved().
--   5. Revokes EXECUTE on public.is_approved(uuid) from public, anon, and authenticated
--      (retaining service_role and internal SECURITY DEFINER callers), closing the status oracle.

begin;

-- =====================================================================
-- 1. Parameterless public.is_approved() helper (no params -> no oracle)
-- =====================================================================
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

revoke all on function public.is_approved() from public, anon;
grant execute on function public.is_approved() to authenticated, service_role;

-- =====================================================================
-- 2. Harden public.is_approved_group_member(uuid) with public.is_approved()
-- =====================================================================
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

revoke execute on function public.is_approved_group_member(uuid) from public, anon;
grant execute on function public.is_approved_group_member(uuid) to authenticated, service_role;

-- =====================================================================
-- 3. Close the 4 rejected/pending RLS gaps & group_memberships INSERT spoof/oracle
-- =====================================================================

-- 3a. group_memberships INSERT & UPDATE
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

-- 3b. bookings UPDATE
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

-- 3c. kit_tasks UPDATE & DELETE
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

-- =====================================================================
-- 4. Repoint all 8 existing RLS policies from is_approved(auth.uid()) to is_approved()
-- =====================================================================

-- 4a. chat_threads INSERT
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

-- 4b. chat_reports INSERT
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

-- 4c. mentor_reviews INSERT
drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;
create policy "Students can review completed bookings once"
  on public.mentor_reviews for insert
  to authenticated
  with check (
    public.is_approved()
    and student_id = (select auth.uid())
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles p
      where p.id = (select auth.uid())
        and p.role = 'student'
    )
    and exists (
      select 1
      from public.profiles mp
      where mp.id = mentor_reviews.mentor_id
        and mp.role = 'mentor'
        and mp.status = 'approved'
    )
    and exists (
      select 1
      from public.bookings b
      where b.id = booking_id
        and b.student_id = (select auth.uid())
        and b.mentor_id = mentor_reviews.mentor_id
        and b.status = 'completed'
        and b.completed_at is not null
        and b.completed_at < now()
    )
  );

-- 4d. mentor_busy_slots INSERT
drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
create policy "Mentors can insert own busy slots"
  on public.mentor_busy_slots for insert
  to authenticated
  with check (
    public.is_approved()
    and mentor_id = (select auth.uid())
  );

-- 4e. kit_tasks INSERT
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

-- 4f. storage.objects chat-attachments INSERT
drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
create policy "Authenticated users upload chat attachments"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'chat-attachments'
    and public.is_approved()
    and array_length(storage.foldername(name), 1) = 1
    and lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
    and split_part(name, '/', 2) ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*$'
    and position('..' in name) = 0
  );

-- 4g. storage.objects chat-attachments SELECT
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
                m.image_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
                or m.pdf_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
              )
          )
        )
      )
    )
  );

-- 4h. storage.objects chat-attachments DELETE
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
              m.image_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
              or m.pdf_url = 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/' || name
            )
        )
      )
    )
  );

-- =====================================================================
-- 5. Close public.is_approved(uuid) status oracle for authenticated/anon/public
--    (Executed AFTER all RLS policies have moved to parameterless public.is_approved())
-- =====================================================================
revoke all on function public.is_approved(uuid) from public, anon, authenticated;
grant execute on function public.is_approved(uuid) to service_role;

commit;
