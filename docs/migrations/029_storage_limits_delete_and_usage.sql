-- Migration 029: Codify storage bucket limits, UPDATE WITH CHECKs, owner/admin DELETE policies,
-- and service-role-only per-user storage usage view (F-15).
-- Run in Supabase Dashboard -> SQL Editor -> New Query (staging first, then prod).
-- Update pfyswwiwbzbzkiuignxw.supabase.co below if deploying against a different Supabase project host.
--
-- Product decision (avatars):
--   `avatars` remains PUBLIC (`public = true`, 5 MB max, image/jpeg|png|webp) for MVP so
--   students and mentors can view profile pictures without signed-URL round-trips.
--   `mentor-ids` (10 MB) and `chat-attachments` (15 MB) remain PRIVATE (`public = false`).
--   `chat-attachments` intentionally has NO UPDATE policy so moderated attachments stay immutable.
--   Owners can only DELETE unreferenced `chat-attachments` objects (prevents destroying reported
--   message evidence); approved admins can delete any object across all 3 buckets.
--
-- What this migration enforces:
--   1. Idempotently enforces bucket privacy, byte limits, and MIME allow-lists on all 3 buckets.
--   2. Re-drops the 4 legacy rogue generic storage.objects policies if present.
--   3. Re-asserts explicit lower() owner USING + WITH CHECK on mentor-ids and avatars UPDATE.
--   4. Adds scoped TO authenticated FOR DELETE policies on all 3 buckets (owner deletes own
--      mentor-id/avatar or unreferenced chat-attachment; approved admin deletes any; rejected
--      users blocked from deleting; pending users blocked from deleting chat-attachments).
--   5. Adds `public.storage_usage_by_user` (WITH (security_invoker = true)) revoked from
--      public/anon/authenticated and granted SELECT to service_role only.

-- 1. Codify storage bucket privacy, size limits, and allowed MIME types.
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

-- 2. Re-assert removal of legacy rogue generic storage.objects policies.
drop policy if exists "Public read mentor-ids" on storage.objects;
drop policy if exists "Authenticated upload chat-attachments" on storage.objects;
drop policy if exists "Authenticated read chat-attachments" on storage.objects;
drop policy if exists "Authenticated upload mentor-ids" on storage.objects;

-- 3. Re-assert public avatars SELECT policy (required by Postgres for authenticated
--    UPDATE/DELETE WHERE matching on avatars) and lower() owner checks with explicit
--    USING + WITH CHECK on storage UPDATE policies.
--    Note: chat-attachments intentionally has no UPDATE policy (attachments are immutable once uploaded).
drop policy if exists "Anyone reads avatars" on storage.objects;
create policy "Anyone reads avatars"
  on storage.objects for select
  using (bucket_id = 'avatars');

drop policy if exists "Users update own mentor ID" on storage.objects;
create policy "Users update own mentor ID"
  on storage.objects for update
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and public.is_not_rejected()
    and name = lower((select auth.uid())::text) || '.jpg'
  )
  with check (
    bucket_id = 'mentor-ids'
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

-- 4. Owner and approved-admin DELETE policies across all 3 buckets.
drop policy if exists "Users delete own mentor ID, admins delete any" on storage.objects;
create policy "Users delete own mentor ID, admins delete any"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      public.is_admin()
      or (
        public.is_not_rejected()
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

-- 5. Per-user storage object/byte usage monitoring view (service_role / SQL Editor only).
--    Uses security_invoker = true and revokes access from public/anon/authenticated so
--    regular users cannot enumerate other accounts' storage footprints.
--    Prefers canonical path-derived UUID over o.owner and guards size length <= 18 digits
--    against bigint overflow.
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

-- Break-glass rollback (commented — never run automatically):
--   drop view if exists public.storage_usage_by_user;
--   drop policy if exists "Users delete own mentor ID, admins delete any" on storage.objects;
--   drop policy if exists "Users delete own avatar, admins delete any" on storage.objects;
--   drop policy if exists "Approved owners delete own chat attachments, admins delete any" on storage.objects;
