-- Migration 033: Server-enforced 6-digit password recovery OTP table & atomic RPCs (R-1 F2)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
-- Requires Migration 031 (public.timing_safe_equal_hex).
--
-- What this migration enforces:
--   1. Adds locked-down public.recovery_otp_codes (RLS enabled, service_role only; zero
--      anon/authenticated privileges) with partial unique index uq_recovery_otp_codes_active_email
--      enforcing at most 1 active unconsumed recovery code per normalized email.
--   2. Adds public.issue_recovery_otp_code(text, text, timestamptz, text) SECURITY DEFINER RPC
--      (service_role only) serialized with deterministic sorted pg_advisory_xact_lock keys
--      enforcing 60s email cooldown, 3/hr per email, and 20/hr per hashed IP.
--      For unknown, deleted, banned, or profiles.status = 'rejected' accounts, records a
--      pre-consumed dummy row so rate-limit/cooldown behavior is indistinguishable from
--      registered emails (anti-enumeration) and returns should_send = false.
--   3. Adds public.consume_recovery_otp_attempt(text, text) SECURITY DEFINER RPC
--      (service_role only) executing a single atomic UPDATE ... WHERE attempts < 5 AND
--      consumed_at IS NULL AND expires_at > now() RETURNING with constant-time digest check,
--      locking out the 6th attempt (even with the correct code) and re-checking active/non-rejected
--      account status on match.

-- ==========================================
-- 1. TABLE, INDEXES & LOCKED-DOWN ACLs
-- ==========================================
create table if not exists public.recovery_otp_codes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users (id) on delete cascade,
  email text not null,
  code_hash text not null,
  request_ip_hash text,
  expires_at timestamptz not null,
  attempts smallint not null default 0 check (attempts >= 0 and attempts <= 5),
  consumed_at timestamptz,
  created_at timestamptz not null default now(),
  constraint chk_recovery_otp_email_normalized check (email = lower(btrim(email)) and email <> ''),
  constraint chk_recovery_otp_code_hash_hex check (code_hash ~ '^[0-9a-f]{64}$'),
  constraint chk_recovery_otp_ip_hash_hex check (request_ip_hash is null or request_ip_hash ~ '^[0-9a-f]{64}$'),
  constraint chk_recovery_otp_dummy_consumed check (user_id is not null or consumed_at is not null)
);

create index if not exists idx_recovery_otp_codes_email_created
  on public.recovery_otp_codes (email, created_at desc);

create index if not exists idx_recovery_otp_codes_ip_created
  on public.recovery_otp_codes (request_ip_hash, created_at desc)
  where request_ip_hash is not null;

create index if not exists idx_recovery_otp_codes_expires_at
  on public.recovery_otp_codes (expires_at);

create unique index if not exists uq_recovery_otp_codes_active_email
  on public.recovery_otp_codes (email)
  where consumed_at is null;

alter table public.recovery_otp_codes enable row level security;

revoke all on table public.recovery_otp_codes from public, anon, authenticated;
grant select, insert, update, delete on table public.recovery_otp_codes to service_role;

-- ==========================================
-- 2. ATOMIC SEND-LIMIT & ISSUE RPC
-- ==========================================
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
  -- Defense-in-depth alongside REVOKE/GRANT ACLs: strictly service_role JWT claim only.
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

  -- Acquire per-email and optional per-IP-hash advisory locks in deterministic sorted order.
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

  -- 1. Enforce 60s cooldown per email (applies identically to unknown & registered emails).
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

  -- 2. Enforce 3 codes / hour per email (applies identically to unknown & registered emails).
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

  -- 3. Enforce 20 codes / hour per hashed caller IP (when provided).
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

  -- 4. Resolve eligible account (non-deleted, non-SSO, non-banned, non-rejected).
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

  -- Invalidate any prior active code for this email (covers resend AND newly-rejected accounts).
  update public.recovery_otp_codes
  set consumed_at = now()
  where email = v_email
    and consumed_at is null;

  if v_user_id is null or coalesce(v_profile_status, 'pending') = 'rejected' then
    -- Record a pre-consumed dummy row so cooldown & hourly limits match registered emails exactly.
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

-- ==========================================
-- 3. ATOMIC ATTEMPT & CONSUME RPC
-- ==========================================
create or replace function public.consume_recovery_otp_attempt(
  p_email     text,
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
  v_user_id      uuid;
  v_attempts     smallint;
  v_consumed_at  timestamptz;
  v_matched      boolean;
  v_diag_att     smallint;
  v_diag_exp     timestamptz;
  v_diag_cons    timestamptz;
begin
  -- Defense-in-depth alongside REVOKE/GRANT ACLs: strictly service_role JWT claim only.
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: consume_recovery_otp_attempt is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_email, '')));

  if v_email = '' or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid consume_recovery_otp_attempt arguments'
      using errcode = '22023';
  end if;

  -- Single atomic UPDATE guarded by attempts < 5 AND consumed_at IS NULL AND expires_at > now().
  -- uq_recovery_otp_codes_active_email guarantees at most 1 matching row.
  update public.recovery_otp_codes
  set
    attempts = attempts + 1,
    consumed_at = case
      when public.timing_safe_equal_hex(code_hash, p_code_hash) or attempts + 1 >= v_max_attempts
        then now()
      else null
    end
  where email = v_email
    and user_id is not null
    and attempts < v_max_attempts
    and consumed_at is null
    and expires_at > now()
  returning
    id,
    user_id,
    attempts,
    consumed_at,
    public.timing_safe_equal_hex(code_hash, p_code_hash)
  into v_id, v_user_id, v_attempts, v_consumed_at, v_matched;

  if not found then
    -- Read-only status classification (never modifies rows; Edge Function maps all to generic 400).
    select attempts, expires_at, consumed_at
      into v_diag_att, v_diag_exp, v_diag_cons
    from public.recovery_otp_codes
    where email = v_email
      and user_id is not null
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
    -- Re-verify account is still active and not rejected (row stays consumed if rejected mid-flight).
    if exists (
      select 1
      from public.profiles p
      where p.id = v_user_id
        and p.status = 'rejected'
    ) or not exists (
      select 1
      from auth.users u
      where u.id = v_user_id
        and lower(u.email) = v_email
        and u.deleted_at is null
        and coalesce(u.is_sso_user, false) = false
        and (u.banned_until is null or u.banned_until <= now())
    ) then
      return jsonb_build_object(
        'ok', false,
        'status', 'account_rejected'
      );
    end if;

    return jsonb_build_object(
      'ok', true,
      'status', 'verified',
      'id', v_id,
      'user_id', v_user_id
    );
  end if;

  return jsonb_build_object(
    'ok', false,
    'status', case when v_attempts >= v_max_attempts then 'too_many_attempts' else 'invalid_code' end,
    'attempts_remaining', greatest(0, v_max_attempts - v_attempts)
  );
end;
$$;

-- ==========================================
-- 4. STRICT ACLs (SERVICE_ROLE ONLY)
-- ==========================================
revoke all on function public.issue_recovery_otp_code(text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.issue_recovery_otp_code(text, text, timestamptz, text) to service_role;

revoke all on function public.consume_recovery_otp_attempt(text, text) from public, anon, authenticated;
grant execute on function public.consume_recovery_otp_attempt(text, text) to service_role;
