-- Migration 021: Add kit_tasks and group_memberships UPDATE immutability triggers,
-- DB CHECK constraints (fixing uq_profiles_verified_edu_email empty-string collision),
-- and RLS policy indexes.
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- Note on legacy rows:
-- `profiles_edu_verified_requires_email_chk` is added NOT VALID so existing rows
-- with edu_verified = true and empty edu_email do not abort migration apply, while
-- all new/updated rows are strictly validated immediately. After cleaning any legacy
-- rows, run:
--   alter table public.profiles validate constraint profiles_edu_verified_requires_email_chk;

-- 1. Trigger: make kit_tasks (user_id, mentor_id) immutable for non-admins.
create or replace function public.enforce_kit_task_immutability()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
begin
  if restricted then
    if new.user_id is distinct from old.user_id
       or new.mentor_id is distinct from old.mentor_id then
      raise exception 'Kit task owner and mentor cannot be reassigned';
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.enforce_kit_task_immutability() from public, anon, authenticated;

drop trigger if exists trg_enforce_kit_task_immutability on public.kit_tasks;
create trigger trg_enforce_kit_task_immutability
  before update on public.kit_tasks
  for each row execute function public.enforce_kit_task_immutability();

-- 2. Trigger: prevent non-admin group_memberships UPDATE from changing user_id/group_id,
--    setting reviewed_by, or jumping status (only rejected -> pending re-request allowed).
create or replace function public.enforce_group_membership_update_integrity()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
begin
  if restricted then
    if new.user_id is distinct from old.user_id
       or new.group_id is distinct from old.group_id then
      raise exception 'Group membership user and group cannot be modified';
    end if;

    if new.reviewed_by is distinct from old.reviewed_by then
      raise exception 'Only admins can set reviewed_by';
    end if;

    if new.status is distinct from old.status then
      if old.status = 'rejected' and new.status = 'pending' then
        new.reviewed_by := null;
      else
        raise exception 'Only rejected memberships may be re-requested to pending';
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

revoke execute on function public.enforce_group_membership_update_integrity() from public, anon, authenticated;

drop trigger if exists trg_enforce_group_membership_update_integrity on public.group_memberships;
create trigger trg_enforce_group_membership_update_integrity
  before update on public.group_memberships
  for each row execute function public.enforce_group_membership_update_integrity();

-- 3. DB CHECK constraints on profiles, chat_messages, and kit_tasks.
alter table public.profiles
  drop constraint if exists profiles_aura_range_chk;
alter table public.profiles
  add constraint profiles_aura_range_chk check (aura between 0 and 100);

alter table public.profiles
  drop constraint if exists profiles_reply_minutes_nonnegative_chk;
alter table public.profiles
  add constraint profiles_reply_minutes_nonnegative_chk check (reply_minutes >= 0);

alter table public.profiles
  drop constraint if exists profiles_bio_max_len_chk;
alter table public.profiles
  add constraint profiles_bio_max_len_chk check (bio is null or char_length(bio) <= 1000);

-- Added NOT VALID to protect existing deployments with legacy verified rows having empty edu_email.
alter table public.profiles
  drop constraint if exists profiles_edu_verified_requires_email_chk;
alter table public.profiles
  add constraint profiles_edu_verified_requires_email_chk
  check (not edu_verified or char_length(trim(coalesce(edu_email, ''))) > 0) not valid;

-- Fix partial unique index so empty strings never collide.
drop index if exists public.uq_profiles_verified_edu_email;
create unique index uq_profiles_verified_edu_email
  on public.profiles (lower(trim(edu_email)))
  where edu_verified = true and char_length(trim(coalesce(edu_email, ''))) > 0;

-- Allow attachment-only messages (image_url / pdf_url present) while enforcing 1..4000 on text messages.
alter table public.chat_messages
  drop constraint if exists chat_messages_text_len_chk;
alter table public.chat_messages
  add constraint chat_messages_text_len_chk
  check (
    char_length(text) <= 4000
    and (
      char_length(trim(text)) >= 1
      or image_url is not null
      or pdf_url is not null
    )
  );

alter table public.kit_tasks
  drop constraint if exists kit_tasks_title_max_len_chk;
alter table public.kit_tasks
  add constraint kit_tasks_title_max_len_chk check (char_length(title) <= 200);

alter table public.kit_tasks
  drop constraint if exists kit_tasks_mentor_note_max_len_chk;
alter table public.kit_tasks
  add constraint kit_tasks_mentor_note_max_len_chk
  check (mentor_note is null or char_length(mentor_note) <= 2000);

-- 4. RLS & query-path indexes.
-- Note: group_memberships(group_id, status) is already covered by leftmost prefix of
-- idx_group_memberships_group_status_user (group_id, status, user_id), and
-- mentor_reviews(mentor_id) is already covered by idx_mentor_reviews_mentor_created (mentor_id, created_at desc).
create index if not exists idx_bookings_mentor_scheduled_at
  on public.bookings (mentor_id, scheduled_at);

create index if not exists idx_bookings_student_id
  on public.bookings (student_id);

create index if not exists idx_chat_messages_thread_created
  on public.chat_messages (thread_id, created_at);

create index if not exists idx_kit_tasks_user_mentor
  on public.kit_tasks (user_id, mentor_id);

create index if not exists idx_group_memberships_user_id
  on public.group_memberships (user_id);

create index if not exists idx_profiles_status_role
  on public.profiles (status, role);
