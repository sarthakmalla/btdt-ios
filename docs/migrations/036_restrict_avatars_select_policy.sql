-- Migration 036: Restrict avatars SELECT policy on storage.objects to owner and approved admins
-- Run in Supabase Dashboard -> SQL Editor AFTER Migration 035.
--
-- Why:
--   Migration 029 left "Anyone reads avatars" on storage.objects with no TO clause (PUBLIC/anon)
--   and USING (bucket_id = 'avatars'). Because Storage's POST /storage/v1/object/list/avatars
--   evaluates storage.objects SELECT RLS policies, any anon or authenticated caller could list
--   every object in the bucket and enumerate all user UUIDs (<uid>.jpg).
--
-- Public URL delivery is unaffected:
--   `avatars` remains a public bucket (`storage.buckets.public = true`). Supabase Storage serves
--   direct GET /storage/v1/object/public/avatars/<uid>.jpg requests from public buckets without
--   requiring a broad storage.objects SELECT policy.
--
-- Owner upsert & admin moderation are preserved:
--   - Non-rejected owners (approved or pending) can still SELECT their exact `<lower(uid)>.jpg`
--     object, which Postgres/Storage requires for `x-upsert: true` (INSERT + SELECT + UPDATE)
--     and owner DELETE.
--   - Approved admins (`public.is_admin()`) can still SELECT all `avatars` objects for moderation
--     and admin DELETE.
--   - `anon`, `rejected` users, and non-owner `authenticated` users receive 0 other-user rows.

begin;

drop policy if exists "Anyone reads avatars" on storage.objects;
drop policy if exists "Users read own avatar, admins read all" on storage.objects;
create policy "Users read own avatar, admins read all"
  on storage.objects for select
  to authenticated
  using (
    bucket_id = 'avatars'
    and (
      public.is_admin()
      or (
        public.is_not_rejected()
        and name = lower((select auth.uid())::text) || '.jpg'
      )
    )
  );

commit;

-- =====================================================================
-- Break-glass rollback (DO NOT RUN unless intentionally reverting 036;
-- re-opens public/authenticated UUID enumeration on avatars bucket):
--
-- begin;
-- drop policy if exists "Users read own avatar, admins read all" on storage.objects;
-- drop policy if exists "Anyone reads avatars" on storage.objects;
-- create policy "Anyone reads avatars"
--   on storage.objects for select
--   using (bucket_id = 'avatars');
-- commit;
-- =====================================================================
