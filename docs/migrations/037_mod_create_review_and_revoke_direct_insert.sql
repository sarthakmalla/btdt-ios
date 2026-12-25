-- Migration 037: Service-role-only moderated review RPC + revoke direct INSERT on mentor_reviews
-- Run in Supabase Dashboard -> SQL Editor -> New Query
--
-- PRE-REQUISITES (DEPLOY ORDER):
--   1. Deploy Edge Function supabase/functions/create-review (with OPENAI_API_KEY,
--      MODERATION_BLOCKED_DOMAINS, and MODERATION_BLOCKED_TERMS configured) alongside
--      the iOS build routing submitMentorReview through /functions/v1/create-review.
--   2. Once applied, direct PostgREST INSERTs to /rest/v1/mentor_reviews by anon or
--      authenticated fail closed with SQLSTATE 42501 (permission denied for table mentor_reviews).
--
-- What this migration enforces:
--   1. Adds public.mod_create_review(uuid, uuid, uuid, smallint, text) SECURITY DEFINER RPC
--      callable strictly by service_role (REVOKE ALL FROM PUBLIC, anon, authenticated;
--      GRANT EXECUTE TO service_role).
--   2. Re-enforces all caller & review-eligibility invariants previously in the RLS INSERT policy
--      (bypassed under service_role):
--      - Strict defense-in-depth auth.role() = 'service_role' guard.
--      - Non-null booking_id, student_id, mentor_id, and student_id <> mentor_id.
--      - Rating in 1..10 and trimmed comment length <= 600 chars.
--      - Approved student caller (role = 'student' and status = 'approved' in public.profiles).
--      - Approved mentor target (role = 'mentor' and status = 'approved' in public.profiles).
--      - Completed booking owned by (student_id, mentor_id) with completed_at IS NOT NULL
--        and completed_at < now().
--      - Per-mentor transaction advisory lock so trg_sync_mentor_aura_from_reviews recomputes
--        Bayesian Aura without concurrent lost-update races.
--      - Existing UNIQUE(booking_id) constraint prevents duplicate reviews (SQLSTATE 23505).
--      - Returns jsonb matching RemoteMentorReview (including student: { id, full_name }).
--   3. Drops the direct INSERT RLS policy "Students can review completed bookings once" on
--      public.mentor_reviews and revokes INSERT privilege from public, anon, and authenticated.
--   4. Preserves SELECT policy ("Authenticated users can read mentor reviews"), admin DELETE
--      policy ("Admins can delete mentor reviews"), trg_sync_mentor_aura_from_reviews, and
--      service_role privileges untouched.

-- ==========================================
-- 1. SERVICE-ROLE-ONLY MODERATED REVIEW RPC
-- ==========================================
create or replace function public.mod_create_review(
  p_booking_id uuid,
  p_student_id uuid,
  p_mentor_id uuid,
  p_rating smallint,
  p_comment text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_comment      text;
  v_student_name text;
  v_review       public.mentor_reviews;
begin
  -- Strict defense-in-depth JWT role guard (fail-closed even for direct SQL/owner calls without service_role JWT)
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Permission denied: mod_create_review is restricted to service_role'
      using errcode = '42501';
  end if;

  if p_booking_id is null or p_student_id is null or p_mentor_id is null then
    raise exception 'booking_id, student_id, and mentor_id are required'
      using errcode = '22023';
  end if;

  if p_student_id = p_mentor_id then
    raise exception 'Cannot review yourself'
      using errcode = '22023';
  end if;

  if p_rating is null or p_rating < 1 or p_rating > 10 then
    raise exception 'Rating must be between 1 and 10'
      using errcode = '22023';
  end if;

  v_comment := btrim(coalesce(p_comment, ''));
  if char_length(v_comment) > 600 then
    raise exception 'comment exceeds maximum length (600)'
      using errcode = '22023';
  end if;

  -- Mirror "Students can review completed bookings once" RLS checks (bypassed under service_role)
  select p.full_name
    into v_student_name
  from public.profiles p
  where p.id = p_student_id
    and p.role = 'student'
    and p.status = 'approved';

  if not found then
    raise exception 'Caller is not an approved student'
      using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.profiles mp
    where mp.id = p_mentor_id
      and mp.role = 'mentor'
      and mp.status = 'approved'
  ) then
    raise exception 'Target is not an approved mentor'
      using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.bookings b
    where b.id = p_booking_id
      and b.student_id = p_student_id
      and b.mentor_id = p_mentor_id
      and b.status = 'completed'
      and b.completed_at is not null
      and b.completed_at < now()
  ) then
    raise exception 'Booking is not eligible for review'
      using errcode = '42501';
  end if;

  -- Serialize concurrent reviews per mentor so trg_sync_mentor_aura_from_reviews avoids lost updates.
  perform pg_advisory_xact_lock(
    hashtextextended('mod_create_review:mentor:' || p_mentor_id::text, 0)
  );

  insert into public.mentor_reviews (
    booking_id,
    student_id,
    mentor_id,
    rating,
    comment
  )
  values (
    p_booking_id,
    p_student_id,
    p_mentor_id,
    p_rating,
    v_comment
  )
  returning * into v_review;

  return jsonb_build_object(
    'id', v_review.id,
    'booking_id', v_review.booking_id,
    'student_id', v_review.student_id,
    'mentor_id', v_review.mentor_id,
    'rating', v_review.rating,
    'comment', v_review.comment,
    'created_at', v_review.created_at,
    'student', jsonb_build_object(
      'id', p_student_id,
      'full_name', coalesce(v_student_name, '')
    )
  );
end;
$$;

revoke all on function public.mod_create_review(uuid, uuid, uuid, smallint, text)
  from public, anon, authenticated;
grant execute on function public.mod_create_review(uuid, uuid, uuid, smallint, text)
  to service_role;

-- ==========================================
-- 2. DROP DIRECT INSERT RLS POLICY
-- ==========================================
drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;

-- ==========================================
-- 3. REVOKE DIRECT INSERT PRIVILEGES
-- ==========================================
revoke insert on public.mentor_reviews
  from public, anon, authenticated;

-- ==========================================
-- 4. EMERGENCY ROLLBACK RUNBOOK (COMMENTED OUT — MANUAL BREAK-GLASS ONLY)
-- ==========================================
-- WARNING: Restoring direct INSERT reopens the unmoderated /rest/v1/mentor_reviews write path
-- (bypassing create-review Layer 1 + Layer 2 moderation). Only run manually during a prod
-- outage of create-review / mod_create_review, and re-apply Migration 037 immediately after.
--
--   grant insert on public.mentor_reviews to authenticated;
--
--   drop policy if exists "Students can review completed bookings once" on public.mentor_reviews;
--   create policy "Students can review completed bookings once"
--     on public.mentor_reviews for insert
--     to authenticated
--     with check (
--       public.is_approved()
--       and student_id = (select auth.uid())
--       and student_id <> mentor_id
--       and exists (
--         select 1
--         from public.profiles p
--         where p.id = (select auth.uid())
--           and p.role = 'student'
--       )
--       and exists (
--         select 1
--         from public.profiles mp
--         where mp.id = mentor_reviews.mentor_id
--           and mp.role = 'mentor'
--           and mp.status = 'approved'
--       )
--       and exists (
--         select 1
--         from public.bookings b
--         where b.id = booking_id
--           and b.student_id = (select auth.uid())
--           and b.mentor_id = mentor_reviews.mentor_id
--           and b.status = 'completed'
--           and b.completed_at is not null
--           and b.completed_at < now()
--       )
--     );
