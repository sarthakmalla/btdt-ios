-- Migration 031: Atomic EDU OTP issue & consume RPCs, rate-limit indexes, and active-code uniqueness (F-09)
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- What this migration enforces:
--   1. Adds rate-limit indexes (user_id, created_at desc) and (edu_email, created_at desc).
--   2. Deduplicates any legacy unconsumed rows and adds partial unique index
--      uq_edu_otp_codes_active_user_email (at most 1 active code per (user_id, edu_email)).
--   3. Adds public.timing_safe_equal_hex(text, text) helper (service_role only).
--   4. Adds public.issue_edu_otp_code(uuid, text, text, timestamptz) SECURITY DEFINER RPC
--      (service_role only) serialized with deterministic sorted pg_advisory_xact_lock keys
--      enforcing 60s cooldown, 5/hr per user, 3/hr per recipient edu_email, and 1 active code.
--   5. Adds public.consume_otp_attempt(uuid, text, text) SECURITY DEFINER RPC
--      (service_role only) checking profiles verified-email uniqueness before consuming and
--      executing a single atomic UPDATE ... WHERE attempts < 5 AND consumed_at IS NULL
--      AND expires_at > now() RETURNING.

-- ==========================================
-- 1. INDEXES & SINGLE-ACTIVE-CODE INVARIANT
-- ==========================================
create index if not exists idx_edu_otp_codes_user_created
  on public.edu_otp_codes (user_id, created_at desc);

create index if not exists idx_edu_otp_codes_email_created
  on public.edu_otp_codes (edu_email, created_at desc);

-- Normalize legacy unconsumed rows' edu_email and close duplicate unconsumed rows
-- (keeping only the newest row per (user_id, lower(btrim(edu_email)))) before creating unique index.
update public.edu_otp_codes
set edu_email = lower(btrim(edu_email))
where consumed_at is null
  and edu_email <> lower(btrim(edu_email));

with ranked as (
  select
    id,
    row_number() over (
      partition by user_id, edu_email
      order by created_at desc, id desc
    ) as rn
  from public.edu_otp_codes
  where consumed_at is null
)
update public.edu_otp_codes c
set consumed_at = now()
from ranked r
where c.id = r.id
  and r.rn > 1;

create unique index if not exists uq_edu_otp_codes_active_user_email
  on public.edu_otp_codes (user_id, edu_email)
  where consumed_at is null;

-- ==========================================
-- 2. CONSTANT-TIME HEX DIGEST COMPARE HELPER
-- ==========================================
create or replace function public.timing_safe_equal_hex(
  p_a text,
  p_b text
)
returns boolean
language plpgsql
immutable
strict
set search_path = public
as $$
declare
  v_a    bytea;
  v_b    bytea;
  v_diff integer := 0;
  v_i    integer;
begin
  if length(p_a) <> 64 or length(p_b) <> 64
     or p_a !~ '^[0-9a-f]{64}$'
     or p_b !~ '^[0-9a-f]{64}$' then
    return false;
  end if;

  v_a := decode(p_a, 'hex');
  v_b := decode(p_b, 'hex');

  for v_i in 0..31 loop
    v_diff := v_diff | (get_byte(v_a, v_i) # get_byte(v_b, v_i));
  end loop;

  return v_diff = 0;
end;
$$;

-- ==========================================
-- 3. ATOMIC SEND-LIMIT & ISSUE RPC
-- ==========================================
create or replace function public.issue_edu_otp_code(
  p_user_id    uuid,
  p_edu_email  text,
  p_code_hash  text,
  p_expires_at timestamptz
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_cooldown_sec  constant integer := 60;
  v_max_user_hour constant integer := 5;
  v_max_mail_hour constant integer := 3;
  v_email         text;
  v_lock_a        bigint;
  v_lock_b        bigint;
  v_last_created  timestamptz;
  v_user_count    integer;
  v_email_count   integer;
  v_wait_sec      integer;
  v_id            uuid;
begin
  -- Defense-in-depth alongside REVOKE/GRANT ACLs: strictly service_role JWT claim only.
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: issue_edu_otp_code is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_edu_email, '')));

  if p_user_id is null then
    raise exception 'user_id is required'
      using errcode = '22023';
  end if;

  if v_email = '' or position('@' in v_email) = 0 then
    raise exception 'Valid edu_email is required'
      using errcode = '22023';
  end if;

  if p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid code_hash format'
      using errcode = '22023';
  end if;

  if p_expires_at is null or p_expires_at <= now() or p_expires_at > now() + interval '30 minutes' then
    raise exception 'Invalid expires_at window'
      using errcode = '22023';
  end if;

  -- Acquire per-user and per-email advisory locks in deterministic sorted order to prevent deadlocks.
  v_lock_a := hashtextextended('edu_otp_user:' || p_user_id::text, 0);
  v_lock_b := hashtextextended('edu_otp_email:' || v_email, 0);

  if v_lock_a <= v_lock_b then
    perform pg_advisory_xact_lock(v_lock_a);
    if v_lock_b <> v_lock_a then
      perform pg_advisory_xact_lock(v_lock_b);
    end if;
  else
    perform pg_advisory_xact_lock(v_lock_b);
    perform pg_advisory_xact_lock(v_lock_a);
  end if;

  -- 1. Enforce 60s cooldown per user.
  select max(created_at)
    into v_last_created
  from public.edu_otp_codes
  where user_id = p_user_id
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

  -- 2. Enforce 5 codes / hour per user (across all emails).
  select count(*)::integer
    into v_user_count
  from public.edu_otp_codes
  where user_id = p_user_id
    and created_at > now() - interval '1 hour';

  if v_user_count >= v_max_user_hour then
    return jsonb_build_object(
      'ok', false,
      'status', 'user_rate_limit'
    );
  end if;

  -- 3. Enforce 3 codes / hour per recipient edu_email (across all users / sybil protection).
  select count(*)::integer
    into v_email_count
  from public.edu_otp_codes
  where edu_email = v_email
    and created_at > now() - interval '1 hour';

  if v_email_count >= v_max_mail_hour then
    return jsonb_build_object(
      'ok', false,
      'status', 'email_rate_limit'
    );
  end if;

  -- 4. Invalidate any prior unconsumed code for (user_id, edu_email) and insert exactly 1 active code.
  update public.edu_otp_codes
  set consumed_at = now()
  where user_id = p_user_id
    and edu_email = v_email
    and consumed_at is null;

  insert into public.edu_otp_codes (user_id, edu_email, code_hash, expires_at)
  values (p_user_id, v_email, p_code_hash, p_expires_at)
  returning id into v_id;

  return jsonb_build_object(
    'ok', true,
    'id', v_id,
    'expires_at', p_expires_at
  );
end;
$$;

-- ==========================================
-- 4. ATOMIC ATTEMPT & CONSUME RPC
-- ==========================================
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
  -- Defense-in-depth alongside REVOKE/GRANT ACLs: strictly service_role JWT claim only.
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: consume_otp_attempt is restricted to service_role'
      using errcode = '42501';
  end if;

  v_email := lower(btrim(coalesce(p_edu_email, '')));

  if p_user_id is null or v_email = '' or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid consume_otp_attempt arguments'
      using errcode = '22023';
  end if;

  -- Check verified-email uniqueness BEFORE consuming any OTP row.
  if exists (
    select 1
    from public.profiles
    where edu_verified = true
      and lower(trim(edu_email)) = v_email
      and id <> p_user_id
  ) then
    return jsonb_build_object(
      'ok', false,
      'status', 'email_already_verified'
    );
  end if;

  -- Single atomic UPDATE guarded by attempts < 5 AND consumed_at IS NULL AND expires_at > now().
  -- uq_edu_otp_codes_active_user_email guarantees at most 1 matching row.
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
    -- Read-only status classification (never modifies rows).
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

-- ==========================================
-- 5. STRICT ACLs (SERVICE_ROLE ONLY)
-- ==========================================
revoke all on function public.timing_safe_equal_hex(text, text) from public, anon, authenticated;
grant execute on function public.timing_safe_equal_hex(text, text) to service_role;

revoke all on function public.issue_edu_otp_code(uuid, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.issue_edu_otp_code(uuid, text, text, timestamptz) to service_role;

revoke all on function public.consume_otp_attempt(uuid, text, text) from public, anon, authenticated;
grant execute on function public.consume_otp_attempt(uuid, text, text) to service_role;
