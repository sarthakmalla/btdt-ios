-- Migration 039: Security Audit Hardening (Post-Phase-7 Comprehensive Audit)
-- Idempotent migration closing DB/RLS/RPC security findings from the full-stack audit:
--   1. Lock bookings.id & bookings.created_at in enforce_booking_integrity() (blocks hourly rate-limit reset).
--   2. Require approved student target on chat_threads INSERT (blocks mentor UUID oracle, pending/rejected profile leak & kit_tasks spam).
--   3. Gate rejected users out of directory reads (profiles, mentor_reviews, peer_groups, kit_tasks, mentor-ids SELECT)
--      and own-profile UPDATE; add explicit TO authenticated on peer_groups/kit_tasks; grant DELETE on peer_groups for admins.
--   4. Enforce id/created_at immutability and student-vs-mentor field separation in enforce_kit_task_immutability().
--   5. Tighten chat-attachments INSERT RLS & enforce_chat_message_attachment_integrity() to lowercase UUID folders (CRITICAL-1 defense-in-depth).
--   6. Remove pre-match email uniqueness oracle from consume_otp_attempt() (HIGH-1; unique_violation post-match still protects uniqueness).
--   7. Block recovery OTP issuance mid-deletion (issue_recovery_otp_code) and erase email-keyed dummy rows in delete_user_account() (MEDIUM-6).
--
-- Note: Update the project host (pfyswwiwbzbzkiuignxw.supabase.co) in Section 5 if applying to a different project.

-- =====================================================================
-- 1. Lock bookings.id & bookings.created_at on non-admin UPDATE
-- =====================================================================
create or replace function public.enforce_booking_integrity()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
  v_slot_duration interval := case
    when new.tier = 'Airport Concierge' then interval '60 minutes'
    else interval '30 minutes'
  end;
  v_new_range tstzrange;
begin
  if tg_op = 'INSERT' then
    if new.tier not in ('Async Q&A', '1-on-1 Video Call', 'Airport Concierge') then
      raise exception 'Unsupported booking tier';
    end if;

    if restricted then
      if coalesce(new.price_eur, 0) <> 0 then
        raise exception 'Free Beta: bookings must be created with price_eur = 0';
      end if;
      new.price_eur := 0;
      new.status := 'pending';
      new.completed_at := null;

      if new.tier in ('1-on-1 Video Call', 'Airport Concierge') then
        if new.scheduled_at is null then
          raise exception 'Timed bookings require a scheduled_at timestamp';
        end if;
        if new.scheduled_at <= now() then
          raise exception 'Booking scheduled_at must be in the future';
        end if;
      elsif new.scheduled_at is not null and new.scheduled_at <= now() then
        raise exception 'Booking scheduled_at must be in the future';
      end if;
    else
      new.price_eur := greatest(coalesce(new.price_eur, 0), 0);
      if new.status = 'completed' and new.completed_at is null then
        new.completed_at := now();
      end if;
    end if;

    if new.status in ('pending', 'confirmed') then
      if not exists (
        select 1
        from public.profiles mp
        where mp.id = new.mentor_id
          and (
            (new.tier = 'Async Q&A' and mp.accept_async)
            or (new.tier = '1-on-1 Video Call' and mp.accept_calls)
            or (new.tier = 'Airport Concierge' and mp.accept_pickup)
          )
      ) then
        raise exception 'Mentor is not accepting bookings for tier %', new.tier
          using errcode = '22023';
      end if;
    end if;

    if new.scheduled_at is not null and new.status in ('pending', 'confirmed') then
      perform pg_advisory_xact_lock(hashtextextended(new.mentor_id::text, 0));

      v_new_range := tstzrange(new.scheduled_at, new.scheduled_at + v_slot_duration, '[)');

      if exists (
        select 1
        from public.bookings b
        where b.mentor_id = new.mentor_id
          and b.status in ('pending', 'confirmed')
          and b.scheduled_at is not null
          and tstzrange(
                b.scheduled_at,
                b.scheduled_at + (case when b.tier = 'Airport Concierge' then interval '60 minutes' else interval '30 minutes' end),
                '[)'
              ) && v_new_range
      ) then
        raise exception 'Requested time overlaps an existing booking for this mentor'
          using errcode = '23P01';
      end if;

      if exists (
        select 1
        from public.mentor_busy_slots s
        where s.mentor_id = new.mentor_id
          and tstzrange(s.start_at, s.end_at, '[)') && v_new_range
      ) then
        raise exception 'Requested time overlaps a mentor busy slot'
          using errcode = '23P01';
      end if;
    end if;

  elsif tg_op = 'UPDATE' then
    if restricted then
      if new.id is distinct from old.id
         or new.created_at is distinct from old.created_at
         or new.student_id is distinct from old.student_id
         or new.mentor_id is distinct from old.mentor_id
         or new.tier is distinct from old.tier
         or new.price_eur is distinct from old.price_eur
         or new.scheduled_at is distinct from old.scheduled_at
         or new.slot_label is distinct from old.slot_label
         or new.notes is distinct from old.notes
         or new.completed_at is distinct from old.completed_at then
        raise exception 'Booking parties, schedule, topic, tier, price, and completion time cannot be modified';
      end if;
      if new.status is distinct from old.status then
        if auth.uid() = old.student_id then
          if old.status not in ('pending', 'confirmed') or new.status <> 'cancelled' then
            raise exception 'Students may only cancel pending or confirmed bookings';
          end if;
        elsif auth.uid() = old.mentor_id then
          if old.status = 'pending' and new.status not in ('confirmed', 'cancelled') then
            raise exception 'Pending bookings may only be confirmed or cancelled';
          elsif old.status = 'confirmed' and new.status not in ('completed', 'cancelled') then
            raise exception 'Confirmed bookings may only be completed or cancelled';
          elsif old.status in ('completed', 'cancelled') then
            raise exception 'Finalized bookings cannot transition to %', new.status;
          end if;

          if new.status = 'completed' then
            if old.tier in ('1-on-1 Video Call', 'Airport Concierge')
               and (old.scheduled_at is null or now() < old.scheduled_at) then
              raise exception 'Cannot complete a timed booking before its scheduled time';
            elsif old.scheduled_at is not null and now() < old.scheduled_at then
              raise exception 'Cannot complete a booking before its scheduled time';
            end if;
            new.completed_at := now();
          end if;
        else
          raise exception 'Only booking participants may change booking status';
        end if;
      end if;
    else
      if new.status = 'completed' and old.status is distinct from 'completed' and new.completed_at is null then
        new.completed_at := now();
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

-- =====================================================================
-- 2. Require approved student target on chat_threads INSERT
-- =====================================================================
drop policy if exists "Thread participants can create threads" on public.chat_threads;
create policy "Thread participants can create threads"
  on public.chat_threads for insert
  to authenticated
  with check (
    public.is_approved()
    and student_id <> mentor_id
    and exists (
      select 1
      from public.profiles mp
      where mp.id = mentor_id
        and mp.role = 'mentor'
        and mp.status = 'approved'
    )
    and exists (
      select 1
      from public.profiles sp
      where sp.id = student_id
        and sp.role = 'student'
        and sp.status = 'approved'
    )
    and (
      student_id = (select auth.uid())
      or (
        mentor_id = (select auth.uid())
        and exists (
          select 1 from public.profiles p where p.id = (select auth.uid()) and p.role in ('mentor', 'admin')
        )
      )
      or public.is_admin()
    )
  );

-- =====================================================================
-- 3. Lock rejected users out of directory reads / self-UPDATE + peer_groups DELETE grant
-- =====================================================================
drop policy if exists "Public can view approved profiles" on public.profiles;
create policy "Public can view approved profiles"
  on public.profiles for select
  to authenticated
  using (
    (status = 'approved' and public.is_not_rejected())
    or id = (select auth.uid())
    or public.is_admin()
    or (
      public.is_not_rejected()
      and exists (
        select 1 from public.bookings b
        where (b.student_id = profiles.id and b.mentor_id = (select auth.uid()))
           or (b.mentor_id = profiles.id and b.student_id = (select auth.uid()))
      )
    )
    or (
      public.is_not_rejected()
      and exists (
        select 1 from public.chat_threads t
        where (t.student_id = profiles.id and t.mentor_id = (select auth.uid()))
           or (t.mentor_id = profiles.id and t.student_id = (select auth.uid()))
      )
    )
  );

drop policy if exists "Users can update own profile, admins can update any" on public.profiles;
create policy "Users can update own profile, admins can update any"
  on public.profiles for update
  to authenticated
  using ((id = (select auth.uid()) and public.is_not_rejected()) or public.is_admin())
  with check ((id = (select auth.uid()) and public.is_not_rejected()) or public.is_admin());

drop policy if exists "Authenticated users can read mentor reviews" on public.mentor_reviews;
create policy "Authenticated users can read mentor reviews"
  on public.mentor_reviews for select
  to authenticated
  using (
    student_id = (select auth.uid())
    or mentor_id = (select auth.uid())
    or public.is_admin()
    or (
      public.is_not_rejected()
      and exists (
        select 1
        from public.profiles p
        where p.id = mentor_reviews.mentor_id
          and p.status = 'approved'
      )
    )
  );

drop policy if exists "Anyone can view peer groups" on public.peer_groups;
create policy "Anyone can view peer groups"
  on public.peer_groups for select
  to authenticated
  using (public.is_not_rejected() or public.is_admin());

drop policy if exists "Admins can manage peer groups" on public.peer_groups;
create policy "Admins can manage peer groups"
  on public.peer_groups for all
  to authenticated
  using (public.is_admin())
  with check (public.is_admin());

grant delete on public.peer_groups to authenticated;

drop policy if exists "Users see own kit tasks" on public.kit_tasks;
create policy "Users see own kit tasks"
  on public.kit_tasks for select
  to authenticated
  using (
    (public.is_not_rejected() and (user_id = (select auth.uid()) or mentor_id = (select auth.uid())))
    or public.is_admin()
  );

drop policy if exists "Users upload own mentor ID, admins read all" on storage.objects;
create policy "Users upload own mentor ID, admins read all"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'mentor-ids'
    and (
      (name = lower((select auth.uid())::text) || '.jpg' and public.is_not_rejected())
      or public.is_admin()
    )
  );

-- =====================================================================
-- 4. Enforce kit_tasks id/created_at immutability & role field separation
-- =====================================================================
create or replace function public.enforce_kit_task_immutability()
returns trigger as $$
declare
  restricted boolean := pg_trigger_depth() <= 1
    and coalesce(auth.role(), '') not in ('', 'service_role')
    and not public.is_admin();
begin
  if restricted then
    if new.id is distinct from old.id
       or new.created_at is distinct from old.created_at
       or new.user_id is distinct from old.user_id
       or new.mentor_id is distinct from old.mentor_id then
      raise exception 'Kit task identity, owner, and mentor cannot be modified';
    end if;

    if old.mentor_id is not null and old.user_id <> old.mentor_id then
      if (select auth.uid()) = old.user_id then
        if new.title is distinct from old.title
           or new.subtitle is distinct from old.subtitle
           or new.mentor_note is distinct from old.mentor_note
           or new.phase is distinct from old.phase then
          raise exception 'Students cannot alter mentor-authored kit task fields';
        end if;
      elsif (select auth.uid()) = old.mentor_id then
        if new.is_done is distinct from old.is_done
           or new.decision is distinct from old.decision then
          raise exception 'Mentors cannot alter student completion or decision fields';
        end if;
      end if;
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer set search_path = public;

-- =====================================================================
-- 5. Tighten chat-attachments INSERT RLS & trigger to lowercase UUID folders
-- =====================================================================
drop policy if exists "Authenticated users upload chat attachments" on storage.objects;
create policy "Authenticated users upload chat attachments"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'chat-attachments'
    and public.is_approved()
    and array_length(storage.foldername(name), 1) = 1
    and (storage.foldername(name))[1] = lower((select auth.uid())::text)
    and split_part(name, '/', 2) ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*$'
    and position('..' in name) = 0
  );

create or replace function public.enforce_chat_message_attachment_integrity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prefix  constant text := 'https://pfyswwiwbzbzkiuignxw.supabase.co/storage/v1/object/authenticated/chat-attachments/';
  v_pattern constant text := '^https://pfyswwiwbzbzkiuignxw\.supabase\.co/storage/v1/object/authenticated/chat-attachments/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[A-Za-z0-9_-][A-Za-z0-9._-]*$';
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
       or v_folder is distinct from lower(new.sender_id::text)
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
       or v_folder is distinct from lower(new.sender_id::text)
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

-- =====================================================================
-- 6. Remove pre-match email enumeration oracle from consume_otp_attempt()
-- =====================================================================
create or replace function public.consume_otp_attempt(
  p_user_id   uuid,
  p_edu_email text,
  p_code_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_max_attempts constant integer := 5;
  v_email        text;
  v_id           uuid;
  v_attempts     smallint;
  v_consumed_at  timestamptz;
  v_matched      boolean;
  v_diag_att     smallint;
  v_diag_exp     timestamptz;
  v_diag_cons    timestamptz;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: consume_otp_attempt is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_edu_email, '')));

  if p_user_id is null or v_email = '' or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid consume_otp_attempt arguments'
      using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.profiles
    where id = p_user_id
      and status = 'rejected'
  ) then
    return jsonb_build_object(
      'ok', false,
      'status', 'account_rejected'
    );
  end if;

  update public.edu_otp_codes
  set
    attempts = attempts + 1,
    consumed_at = case
      when public.timing_safe_equal_hex(code_hash, p_code_hash) or attempts + 1 >= v_max_attempts
        then now()
      else null
    end
  where user_id = p_user_id
    and edu_email = v_email
    and attempts < v_max_attempts
    and consumed_at is null
    and expires_at > now()
  returning
    id,
    attempts,
    consumed_at,
    public.timing_safe_equal_hex(code_hash, p_code_hash)
  into v_id, v_attempts, v_consumed_at, v_matched;

  if not found then
    select attempts, expires_at, consumed_at
      into v_diag_att, v_diag_exp, v_diag_cons
    from public.edu_otp_codes
    where user_id = p_user_id
      and edu_email = v_email
    order by created_at desc, id desc
    limit 1;

    if not found then
      return jsonb_build_object('ok', false, 'status', 'no_active_code');
    end if;

    if v_diag_att >= v_max_attempts then
      return jsonb_build_object('ok', false, 'status', 'too_many_attempts', 'attempts_remaining', 0);
    end if;

    if v_diag_cons is null and v_diag_exp <= now() then
      return jsonb_build_object('ok', false, 'status', 'expired');
    end if;

    return jsonb_build_object('ok', false, 'status', 'no_active_code');
  end if;

  if v_matched then
    begin
      update public.profiles
      set
        edu_verified = true,
        edu_email = v_email
      where id = p_user_id
        and status <> 'rejected';

      if not found then
        update public.edu_otp_codes
        set consumed_at = null, attempts = greatest(0, attempts - 1)
        where id = v_id;

        return jsonb_build_object(
          'ok', false,
          'status', 'account_rejected'
        );
      end if;
    exception
      when unique_violation then
        update public.edu_otp_codes
        set consumed_at = null, attempts = greatest(0, attempts - 1)
        where id = v_id;

        return jsonb_build_object(
          'ok', false,
          'status', 'email_already_verified'
        );
    end;

    return jsonb_build_object(
      'ok', true,
      'status', 'verified',
      'id', v_id
    );
  end if;

  return jsonb_build_object(
    'ok', false,
    'status', case when v_attempts >= v_max_attempts then 'too_many_attempts' else 'invalid_code' end,
    'attempts_remaining', greatest(0, v_max_attempts - v_attempts)
  );
end;
$$;

revoke all on function public.consume_otp_attempt(uuid, text, text) from public, anon, authenticated;
grant execute on function public.consume_otp_attempt(uuid, text, text) to service_role;

-- =====================================================================
-- 7. Block mid-deletion recovery OTP & erase email-keyed dummy rows on delete
-- =====================================================================
create or replace function public.issue_recovery_otp_code(
  p_email      text,
  p_code_hash  text,
  p_expires_at timestamptz,
  p_ip_hash    text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cooldown_sec   constant integer := 60;
  v_max_email_hour constant integer := 3;
  v_max_ip_hour    constant integer := 20;
  v_email          text;
  v_ip_hash        text;
  v_lock_a         bigint;
  v_lock_b         bigint;
  v_last_created   timestamptz;
  v_email_count    integer;
  v_ip_count       integer;
  v_wait_sec       integer;
  v_user_id        uuid;
  v_profile_status text;
  v_id             uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: issue_recovery_otp_code is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));
  v_ip_hash := nullif(lower(btrim(coalesce(p_ip_hash, ''))), '');

  if v_email = '' or position('@' in v_email) <= 1 or length(v_email) > 320 then
    raise exception 'Valid email is required'
      using errcode = '22023';
  end if;

  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid code_hash format'
      using errcode = '22023';
  end if;

  if v_ip_hash is not null and v_ip_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid ip_hash format'
      using errcode = '22023';
  end if;

  if p_expires_at is null or p_expires_at <= now() or p_expires_at > now() + interval '15 minutes' then
    raise exception 'Invalid expires_at window'
      using errcode = '22023';
  end if;

  v_lock_a := hashtextextended('recovery_otp_email:' || v_email, 0);
  if v_ip_hash is not null then
    v_lock_b := hashtextextended('recovery_otp_ip:' || v_ip_hash, 0);
    if v_lock_a <= v_lock_b then
      perform pg_advisory_xact_lock(v_lock_a);
      if v_lock_b <> v_lock_a then
        perform pg_advisory_xact_lock(v_lock_b);
      end if;
    else
      perform pg_advisory_xact_lock(v_lock_b);
      perform pg_advisory_xact_lock(v_lock_a);
    end if;
  else
    perform pg_advisory_xact_lock(v_lock_a);
  end if;

  select max(created_at)
    into v_last_created
  from public.recovery_otp_codes
  where email = v_email
    and created_at > now() - make_interval(secs => v_cooldown_sec);

  if v_last_created is not null then
    v_wait_sec := greatest(
      1,
      ceil(extract(epoch from (v_last_created + make_interval(secs => v_cooldown_sec) - now())))::integer
    );
    return jsonb_build_object(
      'ok', false,
      'status', 'cooldown',
      'retry_after_seconds', v_wait_sec
    );
  end if;

  select count(*)::integer
    into v_email_count
  from public.recovery_otp_codes
  where email = v_email
    and created_at > now() - interval '1 hour';

  if v_email_count >= v_max_email_hour then
    return jsonb_build_object(
      'ok', false,
      'status', 'email_rate_limit'
    );
  end if;

  if v_ip_hash is not null then
    select count(*)::integer
      into v_ip_count
    from public.recovery_otp_codes
    where request_ip_hash = v_ip_hash
      and created_at > now() - interval '1 hour';

    if v_ip_count >= v_max_ip_hour then
      return jsonb_build_object(
        'ok', false,
        'status', 'ip_rate_limit'
      );
    end if;
  end if;

  select u.id
    into v_user_id
  from auth.users u
  where lower(u.email) = v_email
    and u.deleted_at is null
    and coalesce(u.is_sso_user, false) = false
    and (u.banned_until is null or u.banned_until <= now())
  order by u.created_at asc
  limit 1;

  if v_user_id is not null then
    select p.status
      into v_profile_status
    from public.profiles p
    where p.id = v_user_id;
  end if;

  update public.recovery_otp_codes
  set consumed_at = now()
  where email = v_email
    and consumed_at is null;

  if v_user_id is null
     or v_profile_status is null
     or v_profile_status = 'rejected'
     or exists (select 1 from public.account_deletion_jobs j where j.user_id = v_user_id) then
    insert into public.recovery_otp_codes (
      user_id, email, code_hash, request_ip_hash, expires_at, consumed_at
    )
    values (
      null, v_email, repeat('0', 64), v_ip_hash, p_expires_at, now()
    );

    return jsonb_build_object(
      'ok', true,
      'should_send', false
    );
  end if;

  insert into public.recovery_otp_codes (
    user_id, email, code_hash, request_ip_hash, expires_at
  )
  values (
    v_user_id, v_email, p_code_hash, v_ip_hash, p_expires_at
  )
  returning id into v_id;

  return jsonb_build_object(
    'ok', true,
    'should_send', true,
    'id', v_id,
    'expires_at', p_expires_at
  );
end;
$$;

revoke all on function public.issue_recovery_otp_code(text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.issue_recovery_otp_code(text, text, timestamptz, text) to service_role;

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
  v_auth_email      text;
  v_uid_lower       text;
  v_deleted_profile boolean := false;
  v_other_admins    bigint;
  v_candidate_urls  text[] := '{}'::text[];
  v_lock_path       text;
  v_mentor_ids      text[] := '{}'::text[];
  v_avatars         text[] := '{}'::text[];
  v_chat_files      text[] := '{}'::text[];
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: delete_user_account is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  v_uid_lower := lower(p_user_id::text);
  perform pg_advisory_xact_lock(hashtext('btdt_delete_account:' || v_uid_lower));

  select lower(btrim(u.email))
    into v_auth_email
  from auth.users u
  where u.id = p_user_id;

  if not found then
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

  select p.role, p.status
    into v_role, v_status
  from public.profiles p
  where p.id = p_user_id;

  if found and v_role = 'admin' and v_status = 'approved' then
    perform pg_advisory_xact_lock(hashtext('btdt_last_admin_delete_guard'));
  end if;

  select p.role, p.status
    into v_role, v_status
  from public.profiles p
  where p.id = p_user_id
  for update;

  if found then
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

    perform 1
    from public.chat_threads t
    where t.student_id = p_user_id
       or t.mentor_id = p_user_id
    order by t.id asc
    for update;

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

    insert into public.account_deletion_jobs (user_id)
    values (p_user_id)
    on conflict (user_id) do nothing;

    delete from public.profiles
    where id = p_user_id;

    v_deleted_profile := true;
  else
    insert into public.account_deletion_jobs (user_id)
    values (p_user_id)
    on conflict (user_id) do nothing;
  end if;

  delete from public.edu_otp_codes where user_id = p_user_id;
  delete from public.recovery_otp_codes
  where user_id = p_user_id
     or (v_auth_email is not null and v_auth_email <> '' and email = v_auth_email);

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
