# BTDT — Requirements & Roadmap

This document tracks what is implemented in **BTDT iOS** (`btdt-ios`) and **BTDT Web** (`btdt-web`) post-Phase-1 hardening (`001`–`038`), and links to the launch and post-beta roadmap decisions in [`docs/PRODUCT_TRUTH.md`](./PRODUCT_TRUTH.md).

---

## 1. Completed & Wired
- **Database Schema, RLS & Triggers ([`docs/supabase_schema.sql`](./supabase_schema.sql), Migrations `001`–`038`, `014` retired)**
  - **16 public tables** (all with RLS enabled):
    - Core & onboarding: `profiles`, `kit_tasks`
    - Bookings & availability: `bookings` (Free Beta `price_eur = 0` enforced server-side), `mentor_busy_slots` (14-day Apple Calendar sync), `mentor_reviews` (Bayesian Aura trigger)
    - Messaging & safety: `chat_threads`, `chat_messages`, `chat_reports`, `peer_groups`, `group_memberships`, `peer_group_messages`, `peer_group_message_reports`
    - Verification & recovery: `edu_otp_codes`, `recovery_otp_codes` (both `service_role`-only)
    - Privacy & deletion: `account_deletion_jobs`, `account_deletion_storage_queue` (both `service_role`-only)
  - **2 `service_role`-only monitoring views:** `storage_usage_by_user`, `mentor_id_retention_due`.
  - **Server-enforced security helpers & triggers:** `is_approved()`, `is_admin()`, `is_not_rejected()`, `is_approved_group_member()`, `prevent_role_status_escalation()`, `enforce_booking_integrity()`, `trg_lock_verified_mentor_id_object`, `trg_prevent_last_admin_demotion` / `trg_prevent_last_admin_delete`, `trg_cleanup_busy_slots_on_calendar_disconnect`, and private profile RPCs (`get_my_private_profile()`, `admin_list_profiles()`). See [`docs/SECURITY.md`](./SECURITY.md).
- **Authentication & Recovery (`BTDT/AuthView.swift`, `BTDT/SupabaseService.swift`)**
  - Email/password sign-up and sign-in via Supabase Auth (`/auth/v1/signup`, `/auth/v1/token`) with Keychain token persistence, global logout (`POST /auth/v1/logout?scope=global`), and `UIWindow`-level privacy curtain (`F-22`).
  - Password recovery via dedicated **Edge Functions** (`send-recovery-otp` / `verify-recovery-otp`) backed by Resend, `recovery_otp_codes`, HMAC-SHA256 `RECOVERY_OTP_PEPPER`, atomic 5-attempt cap, per-email/per-IP rate limits, and non-token Supabase Reset Password template.
  - Google OAuth via PKCE `ASWebAuthenticationSession` (`btdt://auth-callback`). *(Apple Sign-In entitlement is currently removed for beta.)*
  - Self-service account deletion via `delete-account` Edge Function + Migration `038` RPCs (`delete_user_account` / `finalize_user_account_deletion`) enforcing 10-minute recent re-authentication (`amr`) and queued storage cleanup.
- **Mentor Verification (`BTDT/MentorView.swift`, `BTDT/AuthView.swift`)**
  - **`.edu` Email OTP:** Custom Edge Functions (`send-edu-otp` / `verify-edu-otp`) via Resend + `edu_otp_codes` (HMAC-SHA256 `EDU_OTP_PEPPER`, 60s cooldown, 5/hr per user, 3/hr per email, atomic 5-attempt cap, rejected-user block).
  - **Student ID Upload & Admin Verification:** Compressed JPEG upload to private `mentor-ids` bucket (`submit_student_id`), admin signed-URL review bound to object version (`034`), post-verification object write lock, and >30-day retention view (`mentor_id_retention_due`).
- **Relocation Kit & Moderated Safe-Chat (`BTDT/KitView.swift`, `BTDT/ChatView.swift`)**
  - `KitView` syncs 4-phase task completion (`is_done`) and custom/mentor-assigned tasks to `kit_tasks`.
  - `ChatView` uses adaptive REST polling (2s/3s for 1:1 chats; adaptive polling for peer group chats — **no Supabase Realtime WebSockets in Beta**), private `chat-attachments` photo/PDF signed URLs, and routes all DM/group sends through `send-chat-message` (Layer 1 OpenRedaction + Obscenity + deny-lists, fail-closed Layer 2 OpenAI `omni-moderation-latest`, atomic `mod_insert_chat_message` RPC; direct PostgREST `INSERT` revoked in `026`).
- **Bookings, Reviews & Peer Groups (`BTDT/PeersView.swift`, `BTDT/MentorView.swift`, `BTDT/SessionsView.swift`)**
  - Free Beta bookings (`price_eur = 0` hard-locked server-side) route through `create-booking` + `mod_create_booking` (10 bookings/hr cap, overlap guard, Layer 1 + Layer 2 moderation; direct `INSERT` revoked in `028`).
  - Post-completion reviews route through `create-review` + `mod_create_review` (Layer 1 + Layer 2 moderation, advisory-locked Bayesian Aura update; direct `INSERT` revoked in `037`).
  - Peer groups (`peer_groups`, `group_memberships`, `peer_group_messages`) with admin membership approval and reporting.
- **Admin Console (`BTDT/AdminView.swift`, `btdt-web/src/AdminDashboard.tsx`)**
  - Dedicated in-app Admin tab (derived from server-verified `role == "admin"` and `status == "approved"`) with `LocalAuthentication` biometric/passcode step-up (`F-22`), audit-tracked ID verification, user approve/reject/promote/demote, and group management.

---

## 2. Backend & Dashboard Setup
All manual Supabase Dashboard steps, canonical schema install, incremental migration order (`001`–`038`), Storage bucket rules, unused-Realtime verification, Edge Function deploy order/secrets, verification tests, and Backup/PITR runbooks are consolidated in **[`docs/SERVER_SETUP.md`](./SERVER_SETUP.md)**.

Do not enable Supabase Realtime on `chat_messages`, `peer_group_messages`, or `bookings` for Beta; confirm they are excluded from `supabase_realtime` per [`docs/SERVER_SETUP.md`](./SERVER_SETUP.md#4-verify-storage-buckets--disable-unused-realtime).

---

## 3. Future Roadmap & Post-Beta Decisions (See [`docs/PRODUCT_TRUTH.md`](./PRODUCT_TRUTH.md))
All product-truth decisions, pre-submission gates, and staged post-launch expansions are governed by **[`docs/PRODUCT_TRUTH.md`](./PRODUCT_TRUTH.md)** (recommended **Bundle 1** for v1.0: Honest Free Beta `1A` + Async Q&A only `2C` + In-App Booking Alerts + Adaptive Polling `4A`):

- **Bundle 1 Pre-Launch Engineering & Ops Gates (`v1.0`):**
  - Migration `039` (`2C`): disable non-Async booking tiers server-side and hide unimplemented service labels in iOS UI + 7-locale claims-sweep (`BTDT/*.swift`, `BTDT/Localizable.xcstrings`) and refreshed screenshots.
  - Final legal docs (Terms/Privacy), DPAs/SCCs, scheduled >30d `mentor-ids` purge job, and live dashboard/secret verification (`docs/DATA_INVENTORY.md` §6, `docs/PRODUCT_TRUTH.md` §5.3).
  - Supply-chain & CI pinning (`F-26`): `supabase/config.toml` (`verify_jwt` pins), `deno.lock`, and GitHub Actions running `gitleaks`, ephemeral DB reset, B-matrix tests, and `xcodebuild`.
- **Post-Beta Expansion Options (`v1.0.x` / `v1.1` / Post-PMF — Deferred per `PRODUCT_TRUTH.md`):**
  - **Live Calls (`2A`, v1.0.x):** Private Daily rooms with short-lived per-user tokens after WebRTC spike and Daily DPA (Airport Concierge remains hidden until a dedicated fulfilment workflow exists).
  - **Transactional Alerts (`3A` / `3B`, v1.0.x–v1.1):** Hardened Resend outbox email alerts (`3A`) followed by APNs notifications (`3B`) with `device_tokens` cleanup on sign-out/deletion.
  - **Monetization (`1C`, Post-PMF):** Stripe Checkout + Connect after legal/PSD2/DAC7/App Review 3.1.x sign-off.
  - **Realtime at Scale (`4B` / `4C`, Scale):** Evaluate Supabase Realtime only if adaptive polling hits scale or plan limits.
  - **Automated Student ID Checks & Web Admin Port (Optional):** Optional Edge Function EXIF/OCR pre-check for Student IDs and optional port of `AdminDashboard` into the main website.
