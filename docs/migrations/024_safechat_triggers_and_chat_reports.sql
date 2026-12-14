-- Migration 024: 1-on-1 chat_reports table/RLS and booking text length constraints
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- What this migration enforces:
--   1. Cleans up any draft SafeChat SQL triggers/functions if previously applied on staging
--      (text/PII/profanity moderation is handled via an Edge Function using openredaction +
--      obscenity instead of hardcoded SQL rules).
--   2. Validated length CHECK constraints on public.bookings (notes <= 1000, slot_label <= 1000).
--   3. public.chat_reports table, FK indexes, RLS, and explicit grants mirroring
--      public.peer_group_message_reports so approved thread participants can report
--      1-on-1 messages (text or attachment abuse) for admin moderation.

-- ==========================================
-- 0. CLEAN UP DRAFT SAFECHAT SQL TRIGGERS (IF PRESENT)
-- ==========================================
drop trigger if exists trg_safechat_chat_messages on public.chat_messages;
drop trigger if exists trg_safechat_peer_group_messages on public.peer_group_messages;
drop trigger if exists trg_safechat_bookings on public.bookings;
drop trigger if exists trg_safechat_mentor_reviews on public.mentor_reviews;
drop function if exists public.enforce_safechat();
drop function if exists public.safechat_block(text);

-- ==========================================
-- 1. BOUND BOOKING TEXT LENGTHS
-- ==========================================
alter table public.bookings
  drop constraint if exists bookings_notes_len_chk;
alter table public.bookings
  add constraint bookings_notes_len_chk
  check (char_length(coalesce(notes, '')) <= 1000) not valid;
alter table public.bookings
  validate constraint bookings_notes_len_chk;

alter table public.bookings
  drop constraint if exists bookings_slot_label_len_chk;
alter table public.bookings
  add constraint bookings_slot_label_len_chk
  check (char_length(slot_label) <= 1000) not valid;
alter table public.bookings
  validate constraint bookings_slot_label_len_chk;

-- ==========================================
-- 2. 1-ON-1 CHAT REPORTS TABLE & RLS
-- ==========================================
create table if not exists public.chat_reports (
  id uuid default gen_random_uuid() primary key,
  message_id uuid references public.chat_messages(id) on delete cascade not null,
  reporter_id uuid references public.profiles(id) on delete cascade not null,
  reason text not null default 'Inappropriate or off-platform content'
    check (char_length(trim(reason)) > 0 and char_length(reason) <= 500),
  created_at timestamptz not null default now(),
  unique(message_id, reporter_id)
);

create index if not exists idx_chat_reports_message
  on public.chat_reports (message_id);
create index if not exists idx_chat_reports_reporter
  on public.chat_reports (reporter_id);

alter table public.chat_reports enable row level security;

drop policy if exists "Reporters see own chat reports and admins see all" on public.chat_reports;
create policy "Reporters see own chat reports and admins see all"
  on public.chat_reports for select
  to authenticated
  using (
    reporter_id = (select auth.uid())
    or public.is_admin()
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

drop policy if exists "Admins can dismiss chat reports" on public.chat_reports;
create policy "Admins can dismiss chat reports"
  on public.chat_reports for delete
  to authenticated
  using (public.is_admin());

revoke all on table public.chat_reports from public, anon, authenticated;
grant select, insert, delete on table public.chat_reports to authenticated;
grant select, insert, update, delete on table public.chat_reports to service_role;
