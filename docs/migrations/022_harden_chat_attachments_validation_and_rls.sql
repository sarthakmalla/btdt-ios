-- Migration 022: Harden chat_messages attachment URL validation and chat-attachments storage RLS (F-08)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
-- Update pfyswwiwbzbzkiuignxw.supabase.co below if deploying against a different Supabase project host.
--
-- Format decision: Option A (keep full authenticated Supabase Storage HTTPS URLs for iOS compatibility;
-- ASCII filename sanitization in BTDT/SupabaseService.swift tracked separately for Unicode/'..' filenames).
--
-- What this migration enforces:
--   1. Re-asserts chat-attachments bucket is private (public = false).
--   2. Strict CHECK constraints (NOT VALID initially so legacy rows do not abort apply) restricting
--      image_url / pdf_url to https://<host>/storage/v1/object/authenticated/chat-attachments/<uuid>/<safe_file>
--      (rejecting external URLs, /public/, %2e%2e / any percent-encoding, .., and nested folders).
--   3. AFTER INSERT OR UPDATE trigger public.enforce_chat_message_attachment_integrity() (runs after
--      RLS WITH CHECK to prevent cross-user existence oracles) requiring that any non-null
--      image_url / pdf_url matches the strict authenticated URL format, resides under <sender_id>/,
--      and references an existing storage.objects row in bucket 'chat-attachments'.
--   4. Idempotent DROP POLICY IF EXISTS for the 4 legacy rogue generic storage.objects policies.
--   5. Scoped TO authenticated storage.objects policies for chat-attachments upload (approved user,
--      own single-level <uid>/<safe_file> folder) and read (approved admin, or approved owner /
--      approved thread participant with sender_id matching the object's folder owner).
--   6. Partial indexes on chat_messages(image_url) and chat_messages(pdf_url) for storage SELECT RLS.

-- 0. Ensure chat-attachments bucket remains private.
update storage.buckets
   set public = false
 where id = 'chat-attachments'
   and public is distinct from false;

-- 1. Tighten chat_messages attachment URL CHECK constraints (added NOT VALID; validate after dry-run).
alter table public.chat_messages
  drop constraint if exists chat_messages_image_url_supabase_https_chk;

alter table public.chat_messages
  add constraint chat_messages_image_url_supabase_https_chk
  check (
    image_url is null
    or (
      image_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
      and position('..' in image_url) = 0
    )
  ) not valid;

alter table public.chat_messages
  drop constraint if exists chat_messages_pdf_url_supabase_https_chk;

alter table public.chat_messages
  add constraint chat_messages_pdf_url_supabase_https_chk
  check (
    pdf_url is null
    or (
      pdf_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
      and position('..' in pdf_url) = 0
    )
  ) not valid;

-- 2. Partial indexes to support storage.objects SELECT RLS lookups on chat-attachments.
create index if not exists idx_chat_messages_image_url
  on public.chat_messages (image_url)
  where image_url is not null;

create index if not exists idx_chat_messages_pdf_url
  on public.chat_messages (pdf_url)
  where pdf_url is not null;

-- 3. Trigger: enforce sender folder ownership and storage.objects existence on chat_messages attachments.
--    Runs AFTER INSERT OR UPDATE (after RLS WITH CHECK) and validates caller identity/approval before
--    reading storage.objects so unapproved or spoofed-sender requests cannot probe private object existence.
--    SECURITY DEFINER with pinned search_path avoids RLS recursion when reading storage.objects.
create or replace function public.enforce_chat_message_attachment_integrity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prefix  constant text := 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/';
  v_pattern constant text := '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$';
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
       or lower(v_folder) is distinct from lower(new.sender_id::text)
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
       or lower(v_folder) is distinct from lower(new.sender_id::text)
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

-- 4. Drop legacy rogue generic storage.objects policies if present (idempotent).
drop policy if exists "Public read mentor-ids" on storage.objects;
drop policy if exists "Authenticated upload chat-attachments" on storage.objects;
drop policy if exists "Authenticated read chat-attachments" on storage.objects;
drop policy if exists "Authenticated upload mentor-ids" on storage.objects;

-- 5. Intended chat-attachments storage policies (TO authenticated).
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

-- =============================================================================
-- POST-MIGRATION DRY-RUN AUDIT, OPTIONAL BACKFILL, AND CONSTRAINT VALIDATION
-- (Run manually in SQL Editor after applying this migration; never run blind.)
-- =============================================================================
--
-- A. Read-only dry-run audit:
--   with refs as (
--     select id, sender_id, 'image_url' as col, image_url as url
--     from public.chat_messages where image_url is not null
--     union all
--     select id, sender_id, 'pdf_url' as col, pdf_url as url
--     from public.chat_messages where pdf_url is not null
--   )
--   select
--     r.id, r.sender_id, r.col, r.url,
--     case
--       when r.url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
--            and position('..' in r.url) = 0
--            and lower(split_part(split_part(r.url, '/authenticated/chat-attachments/', 2), '/', 1)) = lower(r.sender_id::text)
--            and exists (
--              select 1 from storage.objects o
--              where o.bucket_id = 'chat-attachments'
--                and o.name = split_part(r.url, '/authenticated/chat-attachments/', 2)
--            )
--         then 'valid'
--       when r.url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
--            and position('..' in r.url) = 0
--            and lower(split_part(split_part(r.url, '/public/chat-attachments/', 2), '/', 1)) = lower(r.sender_id::text)
--            and exists (
--              select 1 from storage.objects o
--              where o.bucket_id = 'chat-attachments'
--                and o.name = split_part(r.url, '/public/chat-attachments/', 2)
--            )
--         then 'rewrite_public_to_authenticated'
--       else 'invalid_or_orphaned'
--     end as classification
--   from refs r
--   order by classification, r.id;
--
-- B. Safe atomic backfill (rewrites both columns in a single UPDATE so dual-attachment rows
--    never trip NOT VALID CHECK constraints, and skips rows where either column is invalid/orphaned):
--   with candidates as (
--     select
--       m.id,
--       (
--         m.image_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
--         and position('..' in m.image_url) = 0
--         and lower(split_part(split_part(m.image_url, '/public/chat-attachments/', 2), '/', 1)) = lower(m.sender_id::text)
--         and exists (
--           select 1 from storage.objects o
--           where o.bucket_id = 'chat-attachments'
--             and o.name = split_part(m.image_url, '/public/chat-attachments/', 2)
--         )
--       ) as rewrite_img,
--       (
--         m.pdf_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/public/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
--         and position('..' in m.pdf_url) = 0
--         and lower(split_part(split_part(m.pdf_url, '/public/chat-attachments/', 2), '/', 1)) = lower(m.sender_id::text)
--         and exists (
--           select 1 from storage.objects o
--           where o.bucket_id = 'chat-attachments'
--             and o.name = split_part(m.pdf_url, '/public/chat-attachments/', 2)
--         )
--       ) as rewrite_pdf,
--       (
--         m.image_url is null
--         or (
--           m.image_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
--           and position('..' in m.image_url) = 0
--         )
--       ) as img_ok,
--       (
--         m.pdf_url is null
--         or (
--           m.pdf_url ~ '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$'
--           and position('..' in m.pdf_url) = 0
--         )
--       ) as pdf_ok
--     from public.chat_messages m
--     where m.image_url like 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/public/chat-attachments/%'
--        or m.pdf_url like 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/public/chat-attachments/%'
--   )
--   update public.chat_messages m
--      set image_url = case
--            when c.rewrite_img then replace(m.image_url, '/storage/v1/object/public/chat-attachments/', '/storage/v1/object/authenticated/chat-attachments/')
--            else m.image_url
--          end,
--          pdf_url = case
--            when c.rewrite_pdf then replace(m.pdf_url, '/storage/v1/object/public/chat-attachments/', '/storage/v1/object/authenticated/chat-attachments/')
--            else m.pdf_url
--          end
--     from candidates c
--    where m.id = c.id
--      and (c.rewrite_img or c.rewrite_pdf)
--      and (c.img_ok or c.rewrite_img)
--      and (c.pdf_ok or c.rewrite_pdf);
--
-- C. Validate CHECK constraints once dry-run reports zero 'invalid_or_orphaned' rows:
--   alter table public.chat_messages validate constraint chat_messages_image_url_supabase_https_chk;
--   alter table public.chat_messages validate constraint chat_messages_pdf_url_supabase_https_chk;
--
-- D. Rollback note (if ever needed):
--   drop trigger if exists trg_enforce_chat_message_attachment_integrity on public.chat_messages;
--   drop function if exists public.enforce_chat_message_attachment_integrity();
--   -- Re-apply Migration 008 CHECK constraints if relaxing /public/ or regex rules.
--   -- Restore prior (Migration 019) storage.objects policies if rolling back strict filename/URL rules:
--   drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
--   create policy "Authenticated users upload chat attachments"
--     on storage.objects for insert
--     to authenticated
--     with check (
--       bucket_id = 'chat-attachments'
--       and public.is_approved((select auth.uid()))
--       and lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
--     );
--   drop policy if exists "Authenticated users read chat attachments" on storage.objects;
--   create policy "Authenticated users read chat attachments"
--     on storage.objects for select
--     to authenticated
--     using (
--       bucket_id = 'chat-attachments'
--       and (
--         lower((select auth.uid())::text) = lower((storage.foldername(name))[1])
--         or public.is_admin()
--         or exists (
--           select 1
--           from public.chat_messages m
--           join public.chat_threads t on t.id = m.thread_id
--           where (t.student_id = (select auth.uid()) or t.mentor_id = (select auth.uid()))
--             and lower(m.sender_id::text) = lower((storage.foldername(name))[1])
--             and (
--               split_part(coalesce(m.image_url, ''), '/chat-attachments/', 2) = name
--               or split_part(coalesce(m.pdf_url, ''), '/chat-attachments/', 2) = name
--             )
--         )
--       )
--     );
--   -- Note: keeping /public/ -> /authenticated/ rewritten rows is safe because chat-attachments is private.
