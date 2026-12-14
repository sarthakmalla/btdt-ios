-- Migration 016: Drop legacy rogue generic storage.objects policies if present.
-- Run in Supabase Dashboard -> SQL Editor -> New Query (or forward migration runner).
--
-- Why:
-- Permissive RLS policies on the same table/command combine with OR in Postgres.
-- Any leftover generic storage policies on `mentor-ids` or `chat-attachments`
-- bypass the scoped owner/participant/admin policies defined in docs/supabase_schema.sql
-- and migration 012. This forward migration drops those 4 exact generic policy names
-- safely via IF EXISTS without touching any intended policies.

drop policy if exists "Public read mentor-ids" on storage.objects;
drop policy if exists "Authenticated upload chat-attachments" on storage.objects;
drop policy if exists "Authenticated read chat-attachments" on storage.objects;
drop policy if exists "Authenticated upload mentor-ids" on storage.objects;
