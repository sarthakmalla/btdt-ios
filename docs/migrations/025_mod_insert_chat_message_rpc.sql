-- Migration 025: Service-role-only moderated chat insert RPC (Phase B of SafeChat write-proxy)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- What this migration enforces:
--   1. Adds composite (sender_id, created_at desc) indexes on public.chat_messages and
--      public.peer_group_messages to support fast per-sender rate-limit lookups.
--   2. Adds public.mod_insert_chat_message(...) SECURITY DEFINER RPC (returning a single jsonb
--      row object, not an array) callable strictly by service_role (REVOKE ALL FROM PUBLIC,
--      anon, authenticated; GRANT EXECUTE TO service_role).
--   3. Re-enforces server-side trust boundaries inside Postgres:
--      - Defense-in-depth auth.role() guard (strictly 'service_role' JWT claim only).
--      - Input validation (kind in ('dm', 'group'), non-null target/sender, length & attachment rules).
--      - Sender approval (public.is_approved(p_sender_id)).
--      - DM: thread participant check + other-party approval (public.is_approved(v_other_id)).
--      - Group: approved membership check in public.group_memberships.
--      - Atomic per-minute stored-message rate limit (20 messages / 60s per sender per kind —
--        20 DM/min + 20 group/min, matching send-chat-message/index.ts) serialized with
--        pg_advisory_xact_lock(hashtextextended(...)).
--      - Existing chat_messages CHECK constraints and Migration 022 attachment integrity trigger
--        continue to execute on INSERT.
--   4. Does NOT revoke direct INSERT or drop existing INSERT policies yet (deferred to Phase D /
--      Migration 026 after iOS clients migrate to send-chat-message).

-- ==========================================
-- 1. RATE-LIMIT SUPPORT INDEXES
-- ==========================================
create index if not exists idx_chat_messages_sender_created
  on public.chat_messages (sender_id, created_at desc);

create index if not exists idx_peer_group_messages_sender_created
  on public.peer_group_messages (sender_id, created_at desc);

-- ==========================================
-- 2. SERVICE-ROLE-ONLY MODERATED INSERT RPC
-- ==========================================
create or replace function public.mod_insert_chat_message(
  p_kind text,
  p_target_id uuid,
  p_sender_id uuid,
  p_text text,
  p_image_url text default null,
  p_pdf_name text default null,
  p_pdf_url text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_max_per_minute constant integer := 20;
  v_text           text;
  v_image_url      text;
  v_pdf_name       text;
  v_pdf_url        text;
  v_student_id     uuid;
  v_mentor_id      uuid;
  v_other_id       uuid;
  v_recent_count   integer;
  v_dm_row         public.chat_messages%rowtype;
  v_group_row      public.peer_group_messages%rowtype;
begin
  -- Defense-in-depth alongside REVOKE/GRANT ACLs: fail closed unless JWT role is strictly 'service_role'.
  -- Do NOT use current_user here (always resolves to function owner inside SECURITY DEFINER).
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: mod_insert_chat_message is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_kind is null or p_kind not in ('dm', 'group') then
    raise exception 'Invalid message kind; expected dm or group'
      using errcode = '22023';
  end if;

  if p_target_id is null or p_sender_id is null then
    raise exception 'target_id and sender_id are required'
      using errcode = '22023';
  end if;

  v_text := btrim(coalesce(p_text, ''));
  v_image_url := nullif(btrim(coalesce(p_image_url, '')), '');
  v_pdf_name := nullif(btrim(coalesce(p_pdf_name, '')), '');
  v_pdf_url := nullif(btrim(coalesce(p_pdf_url, '')), '');

  if p_kind = 'group' then
    if p_image_url is not null or p_pdf_name is not null or p_pdf_url is not null then
      raise exception 'Attachments are not supported for group messages'
        using errcode = '22023';
    end if;
    if char_length(v_text) = 0 or char_length(v_text) > 2000 then
      raise exception 'Group message content must be between 1 and 2000 characters'
        using errcode = '22023';
    end if;
  else
    if char_length(v_text) > 4000 then
      raise exception 'Message exceeds maximum length (4000)'
        using errcode = '22023';
    end if;
    if (v_pdf_url is null) <> (v_pdf_name is null) then
      raise exception 'pdf_url and pdf_name must be provided together'
        using errcode = '22023';
    end if;
    if v_pdf_name is not null and char_length(v_pdf_name) > 255 then
      raise exception 'Attachment filename exceeds maximum length (255)'
        using errcode = '22023';
    end if;
    if char_length(v_text) = 0 and v_image_url is null and v_pdf_url is null then
      raise exception 'Message text or attachment is required'
        using errcode = '22023';
    end if;
  end if;

  -- Authorization re-checks (before acquiring advisory lock to prevent rate-limit oracles).
  if not public.is_approved(p_sender_id) then
    raise exception 'Sender is not approved'
      using errcode = '42501';
  end if;

  if p_kind = 'dm' then
    select t.student_id, t.mentor_id
      into v_student_id, v_mentor_id
    from public.chat_threads t
    where t.id = p_target_id;

    if not found
       or (v_student_id is distinct from p_sender_id and v_mentor_id is distinct from p_sender_id) then
      raise exception 'Sender is not a participant in this chat thread'
        using errcode = '42501';
    end if;

    v_other_id := case when v_student_id = p_sender_id then v_mentor_id else v_student_id end;
    if not public.is_approved(v_other_id) then
      raise exception 'Recipient is not approved'
        using errcode = '42501';
    end if;
  else
    if not exists (
      select 1
      from public.group_memberships gm
      where gm.group_id = p_target_id
        and gm.user_id = p_sender_id
        and gm.status = 'approved'
    ) then
      raise exception 'Sender is not an approved member of this peer group'
        using errcode = '42501';
    end if;
  end if;

  -- Atomic per-sender, per-kind stored-message rate limit (20 messages / 60s).
  perform pg_advisory_xact_lock(
    hashtextextended('mod_insert_chat_message:' || p_kind || ':' || p_sender_id::text, 0)
  );

  if p_kind = 'dm' then
    select count(*)
      into v_recent_count
    from (
      select 1
      from public.chat_messages m
      where m.sender_id = p_sender_id
        and m.created_at >= now() - interval '1 minute'
      limit v_max_per_minute
    ) recent;

    if v_recent_count >= v_max_per_minute then
      raise exception 'Rate limit exceeded: max % messages per minute', v_max_per_minute
        using errcode = 'P0429';
    end if;

    insert into public.chat_messages (
      thread_id,
      sender_id,
      text,
      image_url,
      pdf_name,
      pdf_url
    )
    values (
      p_target_id,
      p_sender_id,
      v_text,
      v_image_url,
      v_pdf_name,
      v_pdf_url
    )
    returning * into v_dm_row;

    return to_jsonb(v_dm_row);
  else
    select count(*)
      into v_recent_count
    from (
      select 1
      from public.peer_group_messages m
      where m.sender_id = p_sender_id
        and m.created_at >= now() - interval '1 minute'
      limit v_max_per_minute
    ) recent;

    if v_recent_count >= v_max_per_minute then
      raise exception 'Rate limit exceeded: max % messages per minute', v_max_per_minute
        using errcode = 'P0429';
    end if;

    insert into public.peer_group_messages (
      group_id,
      sender_id,
      content
    )
    values (
      p_target_id,
      p_sender_id,
      v_text
    )
    returning * into v_group_row;

    return to_jsonb(v_group_row);
  end if;
end;
$$;

revoke all on function public.mod_insert_chat_message(text, uuid, uuid, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.mod_insert_chat_message(text, uuid, uuid, text, text, text, text)
  to service_role;
