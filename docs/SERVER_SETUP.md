# BTDT Server Setup Guide (Supabase Free Tier)

This guide walks you through setting up the free Supabase backend for **BTDT iOS** and **BTDT Web**.

## 1. Create a Free Supabase Project
1. Go to [supabase.com](https://supabase.com) and sign in with GitHub.
2. Click **New Project** (Free Tier: $0/month, no credit card required).
3. Choose a project name (e.g., `btdt-prod`), set a strong database password, and pick the region closest to your users.
4. Wait ~1–2 minutes for the database to provision.

## 2. Run the Database Schema & Forward Migrations
1. In your Supabase Dashboard, open **SQL Editor** in the left sidebar.
2. Click **New Query**.
3. Copy and paste the entire contents of [`docs/supabase_schema.sql`](./supabase_schema.sql) and click **Run** (or `Cmd + Enter`). You should see `Success. No rows returned`.
4. For incremental upgrades (or full ordered replay), apply **only** the forward migrations in [`docs/migrations/`](./migrations/) in strictly ascending numeric order:
   1. `001_signup_home_country.sql`
   2. `002_profile_last_online_at.sql`
   3. `003_profile_available_tz.sql`
   4. `004_peer_group_messages.sql`
   5. `005_mentor_reviews.sql`
   6. `006_mentor_busy_slots.sql`
   7. `007_booking_slot_and_beta_pricing.sql`
   8. `008_chat_messages_attachment_url_check.sql`
   9. `009_harden_anon_and_profile_insert.sql`
   10. `010_storage_buckets_mime_and_avatar_rls.sql`
   11. `011_grant_reviews_and_group_messages.sql`
   12. `012_edu_otp_codes_and_verification.sql`
   13. `013_fix_role_status_escalation_trigger.sql`
   14. `015_harden_booking_trigger_profile_insert_and_grants.sql` *(number `014` is permanently retired)*
   15. `016_drop_rogue_generic_storage_policies.sql`
5. Verification scripts live outside `docs/migrations/` — run [`supabase/tests/014_checks_and_tests.sql`](../supabase/tests/014_checks_and_tests.sql) and [`docs/ci/assert_trigger_guards.sql`](./ci/assert_trigger_guards.sql) on **local/staging only** (never production).
6. **NEVER run anything under [`archive/`](../archive/).** Files in `archive/` (such as `archive/014_rollback.sql`) are retained only for historical reference and reintroduce patched security vulnerabilities if applied.

## 3. Enable Storage Buckets (Avatars, Mentor IDs & Chat Attachments)
1. Go to **Storage** in the left sidebar (also created automatically by `docs/supabase_schema.sql` along with RLS policies).
2. Confirm three buckets exist:
   - `avatars` (**Public** so profile photos load in-app)
   - `mentor-ids` (**Private**, admin & owner read only via signed URLs)
   - `chat-attachments` (**Private**, accessed via signed URLs)

## 4. Enable Realtime for Safe-Chat
1. Go to **Database → Replication** (or **Table Editor → chat_messages**).
2. Enable **Realtime** for `chat_messages` and `bookings` so messages and booking updates appear live.

## 5. Get Your API Keys
1. Go to **Project Settings → API**.
2. Copy:
   - **Project URL** (`SUPABASE_URL`, e.g., `https://xxxx.supabase.co`)
   - **anon / public key** (`SUPABASE_ANON_KEY`)
3. Configure keys in:
   - **iOS (`btdt-ios`):** `BTDT/SupabaseService.swift` (`SupabaseConfig`, reading optional `SUPABASE_URL` / `SUPABASE_ANON_KEY` env vars or built-in defaults; never commit private service-role keys).
   - **Web (`btdt-web`):** `.env` as `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY`.

## 6. Authentication Providers
- Enable **Email** and **Google** (add redirect URL `btdt://auth-callback`) in **Authentication → Providers / URL Configuration**.
- Enable **Apple** under **Authentication → Providers → Apple** if using Sign In with Apple on physical devices.
