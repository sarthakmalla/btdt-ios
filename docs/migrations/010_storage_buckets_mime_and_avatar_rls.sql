-- Migration 010: Configure storage bucket MIME types/size limits and fix avatar RLS policies
-- Run in Supabase Dashboard -> SQL Editor -> New Query

-- 1. Configure allowed_mime_types and file_size_limit on chat-attachments and avatars buckets
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'chat-attachments',
  'chat-attachments',
  false,
  15728640,
  array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'application/pdf']
)
on conflict (id) do update set
  public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'avatars',
  'avatars',
  true,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update set
  public = true,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- 2. Fix storage.objects INSERT/UPDATE policies on avatars:
--    - Compare lower(auth.uid()::text) = lower(split_part(name, '.', 1)) to handle UUID casing
--    - Add explicit WITH CHECK on UPDATE (required for x-upsert: true)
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
