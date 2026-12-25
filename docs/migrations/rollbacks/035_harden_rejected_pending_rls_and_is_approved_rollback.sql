-- Rollback for Migration 035 (docs/migrations/035_harden_rejected_pending_rls_and_is_approved.sql)
-- Located under docs/migrations/rollbacks/ so alphabetical migration runners never execute it.
-- WARNING: Running this rollback reopens the rejected/pending RLS gaps, group_memberships
-- INSERT reviewed_by spoof/oracle, and public.is_approved(uuid) status oracle. Run ONLY for
-- break-glass recovery of Migration 035.
-- Note: Update the default project host (pfyswwiwbzbzkiuignxw.supabase.co) in Section 2 if
-- rolling back on a non-default project.
--
-- Safe ordering:
--   1. Re-grant EXECUTE on public.is_approved(uuid) to authenticated FIRST before restoring
--      any RLS policy that invokes public.is_approved((select auth.uid())).
--   2. Restore the 8 existing RLS policies back to public.is_approved((select auth.uid())).
--   3. Restore group_memberships, bookings, kit_tasks policies and is_approved_group_member(uuid)
--      to their exact pre-035 definitions.
--   4. Drop parameterless public.is_approved() last (no remaining dependents).

begin;

-- 1. Restore EXECUTE on public.is_approved(uuid) to authenticated FIRST
revoke execute on function public.is_approved(uuid) from public, anon;
grant execute on function public.is_approved(uuid) to authenticated, service_role;

-- 2. Restore the 8 existing RLS policies to public.is_approved((select auth.uid()))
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
          select 1 from public.profiles p where p.id = (select auth.uid()) and p.role in ('mentor', 'admin')
        )
      )
      or public.is_admin()
    )
  );

drop policy if exists "Approved thread participants can report chat messages" on public.chat_reports;
create policy "Approved thread participants can report chat messages"
  on public.chat_reports for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and reporter_id = (select auth.uid())
    and exists (
      select 1
      from public.chat_messages m
      join public.chat_threads t on t.id = m.thread_id
      where m.id = message_id
        and (t.student_id = (select auth.uid()) or t.mentor_id = (select auth.uid()))
    )
  );

drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;
create policy "Students can review completed bookings once"
  on public.mentor_reviews for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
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

drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
create policy "Mentors can insert own busy slots"
  on public.mentor_busy_slots for insert
  to authenticated
  with check (
    public.is_approved((select auth.uid()))
    and mentor_id = (select auth.uid())
  );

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

drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
create policy "Authenticated users upload chat attachments"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'chat-attachments'
    and public.is_approved((select auth.uid()))
    and array_length(storage.foldername(name), 1) = 1
    and lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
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
        public.is_approved((select auth.uid()))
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

drop policy if exists "Approved owners delete own chat attachments, admins delete any" on storage.objects;
create policy "Approved owners delete own chat attachments, admins delete any"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'chat-attachments'
    and (
      public.is_admin()
      or (
        public.is_approved((select auth.uid()))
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

-- 3. Restore group_memberships, bookings, kit_tasks policies & is_approved_group_member(uuid)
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

drop policy if exists "Participants or admins can update bookings" on public.bookings;
create policy "Participants or admins can update bookings"
  on public.bookings for update
  using (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin())
  with check (student_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Users and mentors can update kit tasks" on public.kit_tasks;
create policy "Users and mentors can update kit tasks"
  on public.kit_tasks for update
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin())
  with check (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

drop policy if exists "Users and mentors can delete kit tasks" on public.kit_tasks;
create policy "Users and mentors can delete kit tasks"
  on public.kit_tasks for delete
  using (user_id = auth.uid() or mentor_id = auth.uid() or public.is_admin());

create or replace function public.is_approved_group_member(p_group_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.group_memberships
    where group_id = p_group_id
      and user_id = (select auth.uid())
      and status = 'approved'
  );
$$;

revoke execute on function public.is_approved_group_member(uuid) from public, anon;
grant execute on function public.is_approved_group_member(uuid) to authenticated, service_role;

-- 4. Drop parameterless public.is_approved()
drop function if exists public.is_approved();

commit;
