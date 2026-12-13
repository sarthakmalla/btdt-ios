-- Migration 011: Grant table privileges to authenticated for mentor_reviews, peer_group_messages, and peer_group_message_reports
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- Context:
--   Migrations 004 and 005 created these tables with RLS policies (SELECT, INSERT, DELETE)
--   but omitted table-level GRANTs for `authenticated` (the blanket GRANT in
--   docs/supabase_schema.sql only covered tables that existed when it ran).
--   None of these tables have an UPDATE RLS policy, so only SELECT, INSERT, DELETE are granted.

grant select, insert, delete on public.peer_group_messages to authenticated;
grant select, insert, delete on public.peer_group_message_reports to authenticated;
grant select, insert, delete on public.mentor_reviews to authenticated;
