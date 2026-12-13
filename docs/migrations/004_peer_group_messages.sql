-- Migration 004: Campus Peer Group chat messages, member listing RLS, and moderation reports
-- Run in Supabase Dashboard -> SQL Editor -> New Query

-- 1. Helper: check whether the current user is an approved member of a peer group
-- SECURITY DEFINER avoids RLS recursion when referenced from group_memberships policies.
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

revoke all on function public.is_approved_group_member(uuid) from public;
grant execute on function public.is_approved_group_member(uuid) to authenticated;

-- 2. Peer group messages table
create table if not exists public.peer_group_messages (
  id uuid default gen_random_uuid() primary key,
  group_id uuid references public.peer_groups(id) on delete cascade not null,
  sender_id uuid references public.profiles(id) on delete cascade not null,
  content text not null check (char_length(trim(content)) > 0 and char_length(content) <= 2000),
  created_at timestamptz not null default now()
);

-- 3. Peer group message reports table (moderation)
create table if not exists public.peer_group_message_reports (
  id uuid default gen_random_uuid() primary key,
  message_id uuid references public.peer_group_messages(id) on delete cascade not null,
  reporter_id uuid references public.profiles(id) on delete cascade not null,
  reason text not null default 'Inappropriate or off-platform content' check (char_length(trim(reason)) > 0 and char_length(reason) <= 500),
  created_at timestamptz not null default now(),
  unique(message_id, reporter_id)
);

-- 4. Indexes for FK joins, chat pagination, and RLS checks
create index if not exists idx_group_memberships_group_status_user
  on public.group_memberships (group_id, status, user_id);

create index if not exists idx_peer_group_messages_group_created
  on public.peer_group_messages (group_id, created_at desc);

create index if not exists idx_peer_group_messages_sender
  on public.peer_group_messages (sender_id);

create index if not exists idx_peer_group_message_reports_message
  on public.peer_group_message_reports (message_id);

create index if not exists idx_peer_group_message_reports_reporter
  on public.peer_group_message_reports (reporter_id);

-- 5. Enable RLS
alter table public.peer_group_messages enable row level security;
alter table public.peer_group_message_reports enable row level security;

-- 6. RLS policies: peer_group_messages
drop policy if exists "Approved group members and admins can read group messages" on public.peer_group_messages;
create policy "Approved group members and admins can read group messages"
  on public.peer_group_messages for select
  to authenticated
  using (
    public.is_approved_group_member(group_id)
    or public.is_admin()
  );

drop policy if exists "Approved group members can send group messages" on public.peer_group_messages;
create policy "Approved group members can send group messages"
  on public.peer_group_messages for insert
  to authenticated
  with check (
    sender_id = (select auth.uid())
    and public.is_approved_group_member(group_id)
  );

drop policy if exists "Admins can delete group messages" on public.peer_group_messages;
create policy "Admins can delete group messages"
  on public.peer_group_messages for delete
  to authenticated
  using (public.is_admin());

-- 7. RLS policies: peer_group_message_reports
drop policy if exists "Reporters see own reports and admins see all" on public.peer_group_message_reports;
create policy "Reporters see own reports and admins see all"
  on public.peer_group_message_reports for select
  to authenticated
  using (
    reporter_id = (select auth.uid())
    or public.is_admin()
  );

drop policy if exists "Approved members can report group messages" on public.peer_group_message_reports;
create policy "Approved members can report group messages"
  on public.peer_group_message_reports for insert
  to authenticated
  with check (
    reporter_id = (select auth.uid())
    and exists (
      select 1
      from public.peer_group_messages m
      where m.id = message_id
        and public.is_approved_group_member(m.group_id)
    )
  );

drop policy if exists "Admins can dismiss group message reports" on public.peer_group_message_reports;
create policy "Admins can dismiss group message reports"
  on public.peer_group_message_reports for delete
  to authenticated
  using (public.is_admin());

-- 8. Additive RLS policies so approved members can view fellow approved members in their group
drop policy if exists "Approved group members can view group member list" on public.group_memberships;
create policy "Approved group members can view group member list"
  on public.group_memberships for select
  to authenticated
  using (
    status = 'approved'
    and public.is_approved_group_member(group_id)
  );

drop policy if exists "Approved group members can view fellow member profiles" on public.profiles;
create policy "Approved group members can view fellow member profiles"
  on public.profiles for select
  to authenticated
  using (
    exists (
      select 1
      from public.group_memberships gm
      where gm.user_id = profiles.id
        and gm.status = 'approved'
        and public.is_approved_group_member(gm.group_id)
    )
  );
