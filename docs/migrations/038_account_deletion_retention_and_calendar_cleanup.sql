-- Migration 038: Account deletion RPC + durable deletion queue, last-admin UPDATE/DELETE guards,
-- >30-day mentor-ID retention view, and race-free calendar-disconnect busy-slot cleanup (F-23)
-- Run in Supabase Dashboard -> SQL Editor -> New Query (staging first, then prod).
--
-- PRE-REQUISITES (DEPLOY ORDER / ADOPTION GATE):
--   1. Apply this migration AFTER Migration 037.
--   2. ADOPTION GATE: Ship and adopt the updated iOS build (which persists
--      `calendar_connected = true` BEFORE calling `replaceMyBusySlots`) BEFORE applying
--      this migration in production; older iOS builds insert busy slots before flipping
--      `calendar_connected = true` and will receive 42501 on Apple Calendar opt-in.
--   3. Deploy Edge Function `supabase/functions/delete-account` alongside this migration.
--
-- Approved deletion policy (Cascade Delete) + Partial-Failure Lockdown:
--   - `public.account_deletion_jobs` (`user_id` FK `references auth.users(id) on delete cascade`)
--     and `public.account_deletion_storage_queue` (`primary key (user_id, bucket_id, object_name)`)
--     durably record an in-flight deletion and its queued storage objects across retries, and
--     atomically cascade away when `auth.admin.deleteUser(uid, false)` completes (zero zombie rows):
--     * `trg_block_profile_insert_during_deletion` blocks recreating a `profiles` row while
--       deletion is in progress (eliminates rejected-user self-unban during partial failures).
--     * `trg_block_storage_write_during_deletion` blocks new `storage.objects` writes by a user
--       whose deletion is in progress (eliminates post-snapshot storage orphans).
--     * `trg_block_queued_attachment_reuse` acquires the per-path advisory lock
--       (`btdt_chat_attachment:<path>`) shared with `delete_user_account`, eliminating write-skew
--       races between deleting a thread and reusing a counterparty attachment in another thread.
--   - OPS NOTE: If an account deletion fails transiently during Storage removal and an operator
--     needs to delete that `auth.users` row manually from Supabase Dashboard, drain its rows
--     from `public.account_deletion_storage_queue` via the Storage API FIRST (because
--     `ON DELETE CASCADE` from `auth.users` will immediately clear the queue).

-- ==========================================
-- 1. DURABLE ACCOUNT DELETION QUEUE (SERVICE_ROLE ONLY)
-- ==========================================
create table if not exists public.account_deletion_jobs (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.account_deletion_jobs enable row level security;
revoke all on public.account_deletion_jobs from public, anon, authenticated;
grant select, insert, update, delete on public.account_deletion_jobs to service_role;

create table if not exists public.account_deletion_storage_queue (
  user_id uuid not null references public.account_deletion_jobs(user_id) on delete cascade,
  bucket_id text not null check (bucket_id in ('mentor-ids', 'avatars', 'chat-attachments')),
  object_name text not null,
  created_at timestamptz not null default now(),
  primary key (user_id, bucket_id, object_name)
);

create index if not exists idx_account_deletion_storage_queue_bucket_object
  on public.account_deletion_storage_queue (bucket_id, object_name);

alter table public.account_deletion_storage_queue enable row level security;
revoke all on public.account_deletion_storage_queue from public, anon, authenticated;
grant select, insert, update, delete on public.account_deletion_storage_queue to service_role;

-- 1a. Block recreating a profile while account deletion is in progress.
--     Acquires the per-user `btdt_delete_account:<uid>` advisory lock shared with
--     `delete_user_account` to eliminate MVCC write-skew races during deletion.
create or replace function public.block_profile_insert_during_deletion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || lower(new.id::text)));

  if exists (
    select 1
    from public.account_deletion_jobs j
    where j.user_id = new.id
  ) then
    raise exception 'Account deletion is in progress'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.block_profile_insert_during_deletion() from public, anon, authenticated;

drop trigger if exists trg_block_profile_insert_during_deletion on public.profiles;
create trigger trg_block_profile_insert_during_deletion
  before insert on public.profiles
  for each row execute function public.block_profile_insert_during_deletion();

-- 1b. Block client storage writes while account deletion is in progress.
--     Acquires `btdt_delete_account:<uid>` before checking `account_deletion_jobs`
--     (lock order matches `delete_user_account`: `btdt_delete_account:<uid>` -> `profiles`).
create or replace function public.block_storage_write_during_deletion()
returns trigger
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_uid uuid;
begin
  if coalesce(auth.role(), '') in ('', 'service_role') then
    return new;
  end if;

  v_uid := (select auth.uid());
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || lower(v_uid::text)));

    if exists (
      select 1
      from public.account_deletion_jobs j
      where j.user_id = v_uid
    ) then
      raise exception 'Account deletion is in progress'
        using errcode = '42501';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.block_storage_write_during_deletion() from public, anon, authenticated;

drop trigger if exists trg_block_storage_write_during_deletion on storage.objects;
create trigger trg_block_storage_write_during_deletion
  before insert or update on storage.objects
  for each row execute function public.block_storage_write_during_deletion();

-- 1c. Block attaching a chat-attachment object queued for deletion to a new message.
--     Acquires per-path advisory locks in deterministic sorted order matching
--     `delete_user_account`, eliminating write-skew races with concurrent thread deletion.
create or replace function public.block_queued_attachment_reuse()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_img_path text;
  v_pdf_path text;
  v_lock_path text;
begin
  if new.image_url is not null then
    v_img_path := substring(new.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)');
  end if;
  if new.pdf_url is not null then
    v_pdf_path := substring(new.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)');
  end if;

  for v_lock_path in
    select distinct p
    from (values (v_img_path), (v_pdf_path)) as t(p)
    where p is not null and p <> ''
    order by p asc
  loop
    perform pg_advisory_xact_lock(hashtext('btdt_chat_attachment:' || v_lock_path));
  end loop;

  if v_img_path is not null and exists (
    select 1
    from public.account_deletion_storage_queue q
    where q.bucket_id = 'chat-attachments'
      and q.object_name = v_img_path
  ) then
    raise exception 'Chat image attachment is no longer available'
      using errcode = '23503';
  end if;

  if v_pdf_path is not null and exists (
    select 1
    from public.account_deletion_storage_queue q
    where q.bucket_id = 'chat-attachments'
      and q.object_name = v_pdf_path
  ) then
    raise exception 'Chat PDF attachment is no longer available'
      using errcode = '23503';
  end if;

  return new;
end;
$$;

revoke all on function public.block_queued_attachment_reuse() from public, anon, authenticated;

drop trigger if exists trg_block_queued_attachment_reuse on public.chat_messages;
create trigger trg_block_queued_attachment_reuse
  before insert or update of image_url, pdf_url on public.chat_messages
  for each row execute function public.block_queued_attachment_reuse();

-- ==========================================
-- 2. SERVICE-ROLE-ONLY ACCOUNT DELETION & FINALIZE RPCS
-- ==========================================
create or replace function public.delete_user_account(
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, storage
as $$
declare
  v_role            text;
  v_status          text;
  v_uid_lower       text;
  v_deleted_profile boolean := false;
  v_other_admins    bigint;
  v_candidate_urls  text[] := '{}'::text[];
  v_lock_path       text;
  v_mentor_ids      text[] := '{}'::text[];
  v_avatars         text[] := '{}'::text[];
  v_chat_files      text[] := '{}'::text[];
begin
  -- Strict defense-in-depth JWT role guard (fail-closed even if grants were widened)
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: delete_user_account is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  -- Serialize concurrent deletion attempts and profile/storage writes for the same user.
  v_uid_lower := lower(p_user_id::text);
  perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || v_uid_lower));

  -- Short-circuit cleanly if auth.users(p_user_id) was already deleted (e.g. double-submit race):
  -- prevents re-inserting zombie rows into account_deletion_jobs.
  if not exists (
    select 1
    from auth.users u
    where u.id = p_user_id
  ) then
    return jsonb_build_object(
      'user_id', p_user_id,
      'deleted_profile', false,
      'auth_user_exists', false,
      'storage_objects', jsonb_build_object(
        'mentor-ids', '[]'::jsonb,
        'avatars', '[]'::jsonb,
        'chat-attachments', '[]'::jsonb
      )
    );
  end if;

  -- Peek role/status without FOR UPDATE first; if approved admin, acquire the global
  -- `btdt_last_admin_delete_guard` BEFORE locking `profiles FOR UPDATE` so concurrent deletions
  -- of two admins linked by `profiles.reviewed_by` cannot deadlock (40P01).
  select p.role, p.status
    into v_role, v_status
  from public.profiles p
  where p.id = p_user_id;

  if found and v_role = 'admin' and v_status = 'approved' then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));
  end if;

  -- Lock target profile row if present to serialize concurrent mutations/deletions.
  select p.role, p.status
    into v_role, v_status
  from public.profiles p
  where p.id = p_user_id
  for update;

  if found then
    -- Prevent deleting the last approved admin account (re-acquires idempotently if promoted concurrently).
    if v_role = 'admin' and v_status = 'approved' then
      perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));

      select count(*)
        into v_other_admins
      from public.profiles p
      where p.role = 'admin'
        and p.status = 'approved'
        and p.id <> p_user_id;

      if v_other_admins = 0 then
        raise exception 'Cannot delete the last approved admin account'
          using errcode = 'P0001';
      end if;
    end if;

    -- Lock all chat_threads for this user in deterministic ID order BEFORE snapshotting
    -- `v_candidate_urls` so concurrent `mod_insert_chat_message` calls cannot insert a new
    -- attachment between snapshot and cascade delete.
    perform 1
    from public.chat_threads t
    where t.student_id = p_user_id
       or t.mentor_id = p_user_id
    order by t.id asc
    for update;

    -- Capture all chat attachment URLs referenced in threads that are about to cascade.
    select coalesce(array_agg(distinct u), '{}'::text[])
      into v_candidate_urls
    from (
      select m.image_url as u
      from public.chat_messages m
      join public.chat_threads t on t.id = m.thread_id
      where (t.student_id = p_user_id or t.mentor_id = p_user_id)
        and m.image_url is not null
      union
      select m.pdf_url as u
      from public.chat_messages m
      join public.chat_threads t on t.id = m.thread_id
      where (t.student_id = p_user_id or t.mentor_id = p_user_id)
        and m.pdf_url is not null
    ) urls;

    -- Record active deletion job BEFORE cascade delete so the user cannot recreate a profile
    -- or upload new files while Storage API removal and auth.admin.deleteUser complete.
    insert into public.account_deletion_jobs (user_id)
    values (p_user_id)
    on conflict (user_id) do nothing;

    -- Cascades bookings, chat_threads, chat_messages, chat_reports, kit_tasks,
    -- group_memberships, peer_group_messages, peer_group_message_reports,
    -- mentor_reviews (trigger recomputes counterparty aura), and mentor_busy_slots.
    delete from public.profiles
    where id = p_user_id;

    v_deleted_profile := true;
  else
    -- Ensure job row exists on retry or auth-only user deletion.
    insert into public.account_deletion_jobs (user_id)
    values (p_user_id)
    on conflict (user_id) do nothing;
  end if;

  -- Clear OTP tables immediately (also ON DELETE CASCADE from auth.users).
  delete from public.edu_otp_codes where user_id = p_user_id;
  delete from public.recovery_otp_codes where user_id = p_user_id;

  -- Persist all matching mentor-ids & avatars objects case-insensitively.
  insert into public.account_deletion_storage_queue (user_id, bucket_id, object_name)
  select p_user_id, 'mentor-ids', o.name
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
    and (
      o.owner = p_user_id
      or lower(o.name) = v_uid_lower || '.jpg'
      or lower(o.name) like v_uid_lower || '.%'
      or lower(split_part(o.name, '/', 1)) = v_uid_lower
    )
  on conflict (user_id, bucket_id, object_name) do nothing;

  insert into public.account_deletion_storage_queue (user_id, bucket_id, object_name)
  select p_user_id, 'avatars', o.name
  from storage.objects o
  where o.bucket_id = 'avatars'
    and (
      o.owner = p_user_id
      or lower(o.name) = v_uid_lower || '.jpg'
      or lower(o.name) like v_uid_lower || '.%'
      or lower(o.name) like v_uid_lower || '_%'
      or lower(o.name) like v_uid_lower || '-%'
      or lower(split_part(o.name, '/', 1)) = v_uid_lower
    )
  on conflict (user_id, bucket_id, object_name) do nothing;

  -- Acquire per-path advisory locks in deterministic sorted order across all candidate
  -- `chat-attachments` paths BEFORE checking `NOT EXISTS (SELECT 1 FROM chat_messages ...)`
  -- and inserting into `account_deletion_storage_queue`. Serializes against
  -- `trg_block_queued_attachment_reuse` to eliminate write-skew races.
  for v_lock_path in
    select distinct path
    from (
      select o.name as path
      from storage.objects o
      where o.bucket_id = 'chat-attachments'
        and (
          o.owner = p_user_id
          or lower(split_part(o.name, '/', 1)) = v_uid_lower
        )
      union
      select substring(c.url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') as path
      from unnest(v_candidate_urls) as c(url)
      union
      select q.object_name as path
      from public.account_deletion_storage_queue q
      where q.user_id = p_user_id
        and q.bucket_id = 'chat-attachments'
    ) candidates
    where path is not null
      and path <> ''
      and position('..' in path) = 0
    order by path asc
  loop
    perform pg_advisory_xact_lock(hashtext('btdt_chat_attachment:' || v_lock_path));
  end loop;

  with own_chat_objects as (
    select o.name
    from storage.objects o
    where o.bucket_id = 'chat-attachments'
      and (
        o.owner = p_user_id
        or lower(split_part(o.name, '/', 1)) = v_uid_lower
      )
      and not exists (
        select 1
        from public.chat_messages m
        where substring(m.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
           or substring(m.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
      )
  ),
  unreferenced_thread_objects as (
    select o.name
    from unnest(v_candidate_urls) as c(url)
    cross join lateral (
      select substring(c.url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') as extracted_path
    ) p
    join storage.objects o
      on o.bucket_id = 'chat-attachments'
     and o.name = p.extracted_path
    where p.extracted_path is not null
      and p.extracted_path <> ''
      and position('..' in p.extracted_path) = 0
      and not exists (
        select 1
        from public.chat_messages m
        where m.image_url = c.url
           or m.pdf_url = c.url
           or substring(m.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
           or substring(m.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = o.name
      )
  )
  insert into public.account_deletion_storage_queue (user_id, bucket_id, object_name)
  select p_user_id, 'chat-attachments', name
  from (
    select name from own_chat_objects
    union
    select name from unreferenced_thread_objects
  ) all_chat
  on conflict (user_id, bucket_id, object_name) do nothing;

  -- Prune queue entries already removed from storage (on retry) or still referenced in chat_messages.
  delete from public.account_deletion_storage_queue q
  where q.user_id = p_user_id
    and (
      not exists (
        select 1
        from storage.objects o
        where o.bucket_id = q.bucket_id
          and o.name = q.object_name
      )
      or (
        q.bucket_id = 'chat-attachments'
        and exists (
          select 1
          from public.chat_messages m
          where substring(m.image_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = q.object_name
             or substring(m.pdf_url from '/storage/v1/object/authenticated/chat-attachments/([^?#]+)') = q.object_name
        )
      )
    );

  select coalesce(array_agg(q.object_name order by q.object_name), '{}'::text[])
    into v_mentor_ids
  from public.account_deletion_storage_queue q
  where q.user_id = p_user_id and q.bucket_id = 'mentor-ids';

  select coalesce(array_agg(q.object_name order by q.object_name), '{}'::text[])
    into v_avatars
  from public.account_deletion_storage_queue q
  where q.user_id = p_user_id and q.bucket_id = 'avatars';

  select coalesce(array_agg(q.object_name order by q.object_name), '{}'::text[])
    into v_chat_files
  from public.account_deletion_storage_queue q
  where q.user_id = p_user_id and q.bucket_id = 'chat-attachments';

  return jsonb_build_object(
    'user_id', p_user_id,
    'deleted_profile', v_deleted_profile,
    'auth_user_exists', true,
    'storage_objects', jsonb_build_object(
      'mentor-ids', to_jsonb(v_mentor_ids),
      'avatars', to_jsonb(v_avatars),
      'chat-attachments', to_jsonb(v_chat_files)
    )
  );
end;
$$;

revoke all on function public.delete_user_account(uuid) from public, anon, authenticated;
grant execute on function public.delete_user_account(uuid) to service_role;

create or replace function public.finalize_user_account_deletion(
  p_user_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: finalize_user_account_deletion is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  -- Idempotent safety net (auth.users ON DELETE CASCADE already clears this row).
  delete from public.account_deletion_jobs
  where user_id = p_user_id;

  return jsonb_build_object(
    'user_id', p_user_id,
    'finalized', true
  );
end;
$$;

revoke all on function public.finalize_user_account_deletion(uuid) from public, anon, authenticated;
grant execute on function public.finalize_user_account_deletion(uuid) to service_role;

-- ==========================================
-- 3. LAST-APPROVED-ADMIN UPDATE & DELETE GUARDS
-- ==========================================
create or replace function public.prevent_last_admin_demotion()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_other_admins bigint;
begin
  if old.role = 'admin'
     and old.status = 'approved'
     and (new.role is distinct from 'admin' or new.status is distinct from 'approved') then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));

    select count(*)
      into v_other_admins
    from public.profiles p
    where p.role = 'admin'
      and p.status = 'approved'
      and p.id <> old.id;

    if v_other_admins = 0 then
      raise exception 'Cannot demote or reject the last approved admin account'
        using errcode = 'P0001';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.prevent_last_admin_demotion() from public, anon, authenticated;

drop trigger if exists trg_prevent_last_admin_demotion on public.profiles;
create trigger trg_prevent_last_admin_demotion
  before update of role, status on public.profiles
  for each row
  when (
    old.role = 'admin'
    and old.status = 'approved'
    and (new.role is distinct from 'admin' or new.status is distinct from 'approved')
  )
  execute function public.prevent_last_admin_demotion();

create or replace function public.prevent_last_admin_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_other_admins bigint;
begin
  if old.role = 'admin' and old.status = 'approved' then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));

    select count(*)
      into v_other_admins
    from public.profiles p
    where p.role = 'admin'
      and p.status = 'approved'
      and p.id <> old.id;

    if v_other_admins = 0 then
      raise exception 'Cannot delete the last approved admin account'
        using errcode = 'P0001';
    end if;
  end if;

  return old;
end;
$$;

revoke all on function public.prevent_last_admin_delete() from public, anon, authenticated;

drop trigger if exists trg_prevent_last_admin_delete on public.profiles;
create trigger trg_prevent_last_admin_delete
  before delete on public.profiles
  for each row
  when (old.role = 'admin' and old.status = 'approved')
  execute function public.prevent_last_admin_delete();

-- ==========================================
-- 4. RACE-FREE CALENDAR DISCONNECT CLEANUP, BACKFILL & BUSY-SLOT POLICIES
-- ==========================================
create or replace function public.cleanup_busy_slots_on_calendar_disconnect()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if (old.calendar_connected is true and new.calendar_connected is distinct from true)
     or (old.role = 'mentor' and new.role is distinct from 'mentor')
     or (old.status = 'approved' and new.status is distinct from 'approved') then
    delete from public.mentor_busy_slots
    where mentor_id = new.id;
  end if;
  return new;
end;
$$;

revoke all on function public.cleanup_busy_slots_on_calendar_disconnect() from public, anon, authenticated;

drop trigger if exists trg_cleanup_busy_slots_on_calendar_disconnect on public.profiles;
create trigger trg_cleanup_busy_slots_on_calendar_disconnect
  after update of calendar_connected, role, status on public.profiles
  for each row
  when (
    (old.calendar_connected is true and new.calendar_connected is distinct from true)
    or (old.role = 'mentor' and new.role is distinct from 'mentor')
    or (old.status = 'approved' and new.status is distinct from 'approved')
  )
  execute function public.cleanup_busy_slots_on_calendar_disconnect();

-- Serializes busy-slot INSERTs against concurrent `profiles` disconnect/demotion UPDATEs via
-- `SELECT ... FOR SHARE` so a racing INSERT cannot commit stale slots after disconnect.
create or replace function public.enforce_busy_slot_calendar_connected()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_status text;
  v_connected boolean;
begin
  if coalesce(auth.role(), '') in ('', 'service_role') then
    return new;
  end if;

  select p.role, p.status, p.calendar_connected
    into v_role, v_status, v_connected
  from public.profiles p
  where p.id = new.mentor_id
  for share;

  if not found
     or v_role <> 'mentor'
     or v_status <> 'approved'
     or coalesce(v_connected, false) is not true then
    raise exception 'Busy slots require an approved mentor with calendar_connected = true'
      using errcode = '42501';
  end if;

  return new;
end;
$$;

revoke all on function public.enforce_busy_slot_calendar_connected() from public, anon, authenticated;

drop trigger if exists trg_enforce_busy_slot_calendar_connected on public.mentor_busy_slots;
create trigger trg_enforce_busy_slot_calendar_connected
  before insert on public.mentor_busy_slots
  for each row execute function public.enforce_busy_slot_calendar_connected();

drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
create policy "Mentors can insert own busy slots"
  on public.mentor_busy_slots for insert
  to authenticated
  with check (
    public.is_approved()
    and mentor_id = (select auth.uid())
    and exists (
      select 1
      from public.profiles p
      where p.id = (select auth.uid())
        and p.role = 'mentor'
        and p.status = 'approved'
        and p.calendar_connected = true
    )
  );

drop policy if exists "Authenticated users can read approved mentor busy slots" on public.mentor_busy_slots;
create policy "Authenticated users can read approved mentor busy slots"
  on public.mentor_busy_slots for select
  to authenticated
  using (
    mentor_id = (select auth.uid())
    or public.is_admin()
    or (
      public.is_approved()
      and exists (
        select 1
        from public.profiles p
        where p.id = mentor_busy_slots.mentor_id
          and p.role = 'mentor'
          and p.status = 'approved'
          and p.calendar_connected = true
      )
    )
  );

-- One-time backfill cleanup for pre-038 stale busy slots belonging to disconnected,
-- non-mentor, or unapproved profiles so hidden rows cannot block bookings (23P01).
delete from public.mentor_busy_slots s
where not exists (
  select 1
  from public.profiles p
  where p.id = s.mentor_id
    and p.role = 'mentor'
    and p.status = 'approved'
    and p.calendar_connected = true
);

-- ==========================================
-- 5. ADMIN RETENTION VIEW: MENTOR IDS > 30 DAYS POST-DECISION (AND ORPHANS)
-- ==========================================
-- Uses `greatest(coalesce(o.updated_at, o.created_at), o.created_at)` (consistent with
-- `current_mentor_id_version`) so freshly re-uploaded (`x-upsert: true`) Student IDs
-- are NEVER flagged for immediate purge even when `o.created_at` and `p.reviewed_at` are >30d old.
create or replace view public.mentor_id_retention_due
with (security_invoker = true) as
with mentor_id_objects as (
  select
    o.id as object_id,
    o.bucket_id,
    o.name as object_name,
    o.created_at as object_created_at,
    o.updated_at as object_updated_at,
    greatest(coalesce(o.updated_at, o.created_at), o.created_at) as object_last_modified_at,
    coalesce(
      case
        when o.name ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.jpg$'
          then lower(left(o.name, 36))::uuid
        when split_part(o.name, '/', 1) ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
          then lower(split_part(o.name, '/', 1))::uuid
        else null
      end,
      o.owner
    ) as user_id
  from storage.objects o
  where o.bucket_id = 'mentor-ids'
)
select
  m.object_id,
  m.bucket_id,
  m.object_name,
  m.user_id,
  coalesce(p.status, 'orphaned') as profile_status,
  coalesce(p.id_verified_by_admin, false) as id_verified_by_admin,
  p.reviewed_by,
  p.reviewed_at,
  m.object_created_at,
  m.object_updated_at,
  greatest(coalesce(p.reviewed_at, m.object_last_modified_at), m.object_last_modified_at) as decision_at,
  floor(
    extract(
      epoch from (
        now() - greatest(coalesce(p.reviewed_at, m.object_last_modified_at), m.object_last_modified_at)
      )
    ) / 86400.0
  )::integer as days_since_decision
from mentor_id_objects m
left join public.profiles p
  on p.id = m.user_id
where (
  p.id is null
  and m.object_last_modified_at < now() - interval '30 days'
) or (
  p.status in ('approved', 'rejected')
  and greatest(coalesce(p.reviewed_at, m.object_last_modified_at), m.object_last_modified_at) < now() - interval '30 days'
);

revoke all on public.mentor_id_retention_due from public, anon, authenticated;
grant select on public.mentor_id_retention_due to service_role;

-- =====================================================================
-- Break-glass rollback (commented — never run automatically):
-- ROLLBACK ORDER WARNING:
--   1. Undeploy or disable `delete-account` Edge Function FIRST.
--   2. Verify `select count(*) from public.account_deletion_jobs` is 0 (drain any
--      in-flight retries) BEFORE dropping the queue tables/RPCs.
--
--   drop view if exists public.mentor_id_retention_due;
--   drop policy if exists "Authenticated users can read approved mentor busy slots" on public.mentor_busy_slots;
--   create policy "Authenticated users can read approved mentor busy slots"
--     on public.mentor_busy_slots for select to authenticated
--     using (
--       mentor_id = (select auth.uid())
--       or public.is_admin()
--       or (
--         public.is_approved()
--         and exists (select 1 from public.profiles p where p.id = mentor_busy_slots.mentor_id and p.status = 'approved')
--       )
--     );
--   drop policy if exists "Mentors can insert own busy slots" on public.mentor_busy_slots;
--   create policy "Mentors can insert own busy slots"
--     on public.mentor_busy_slots for insert to authenticated
--     with check (public.is_approved() and mentor_id = (select auth.uid()));
--   drop trigger if exists trg_enforce_busy_slot_calendar_connected on public.mentor_busy_slots;
--   drop function if exists public.enforce_busy_slot_calendar_connected();
--   drop trigger if exists trg_cleanup_busy_slots_on_calendar_disconnect on public.profiles;
--   drop function if exists public.cleanup_busy_slots_on_calendar_disconnect();
--   drop trigger if exists trg_prevent_last_admin_delete on public.profiles;
--   drop function if exists public.prevent_last_admin_delete();
--   drop trigger if exists trg_prevent_last_admin_demotion on public.profiles;
--   drop function if exists public.prevent_last_admin_demotion();
--   drop function if exists public.finalize_user_account_deletion(uuid);
--   drop function if exists public.delete_user_account(uuid);
--   drop trigger if exists trg_block_queued_attachment_reuse on public.chat_messages;
--   drop function if exists public.block_queued_attachment_reuse();
--   drop trigger if exists trg_block_storage_write_during_deletion on storage.objects;
--   drop function if exists public.block_storage_write_during_deletion();
--   drop trigger if exists trg_block_profile_insert_during_deletion on public.profiles;
--   drop function if exists public.block_profile_insert_during_deletion();
--   drop table if exists public.account_deletion_storage_queue;
--   drop table if exists public.account_deletion_jobs;
-- =====================================================================
