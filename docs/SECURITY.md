# BTDT Security Architecture & Key-Rotation Runbook

Server-side security model, trust boundaries, and operational key-rotation procedures for **BTDT** (post-Phase-1 hardening, Migrations `001`–`038`). For step-by-step setup and backup/restore, see [`docs/SERVER_SETUP.md`](./SERVER_SETUP.md); for data retention and deletion, see [`docs/DATA_INVENTORY.md`](./DATA_INVENTORY.md).

---

## 1. Role Threat Model & Access Matrix

**Core Invariant:** The database (Postgres RLS, triggers, column-level grants, `SECURITY DEFINER` RPCs) and Supabase Edge Functions are the sole security boundary. iOS and Web UI gates (including biometric step-up) are defense-in-depth only and are never trusted for authorization.

| Role / Actor | Capabilities Allowed | Explicitly Blocked / Enforced At |
| :--- | :--- | :--- |
| **`anon`** (unauthenticated) | Call `send-recovery-otp` and `verify-recovery-otp` (`--no-verify-jwt`, rate-limited & non-enumerating); fetch direct public avatar URLs (`GET /storage/v1/object/public/avatars/<uid>.jpg`) if UUID is already known. | Zero table/sequence grants in `public` (`009`); cannot list `avatars` bucket (`036`); cannot access private buckets (`mentor-ids`, `chat-attachments`) or any `authenticated` RPC/Edge Function. |
| **`authenticated` — `pending`** (e.g., mentor awaiting approval) | Read own private profile (`get_my_private_profile()`); update allowed own profile columns; upload/update own `avatars` & unverified `mentor-ids` (`submit_student_id`, `set_my_avatar_url`); complete `.edu` OTP (`send-edu-otp` / `verify-edu-otp`); request own account deletion (`delete-account`). | `public.is_approved() = false` blocks creating/updating bookings, chat threads, chat messages, chat attachments, kit tasks, mentor reviews, mentor busy slots, peer group memberships, and peer group messages (`019`, `035`). Cannot self-approve, set `role = 'admin'`, spoof `edu_verified`/`aura`, or bypass pending state by switching back to `student` (`013`, `030`). |
| **`authenticated` — `approved` student** (auto-approved on signup via `030`) | Full student workflows: view approved mentors (public columns only), request bookings via `create-booking`, chat via `send-chat-message`, review completed bookings via `create-review`, manage own `kit_tasks`, join approved `peer_groups`, report messages, delete own account (`delete-account`). | Cannot read other users' private profile columns (`email`, `edu_email`, `student_id_url`, `reviewed_by` — `018`, `023`, `034`); cannot query `is_approved(other_uid)` (`035`); cannot insert directly into `chat_messages`, `peer_group_messages`, `bookings`, or `mentor_reviews` (`026`, `028`, `037`); cannot set non-zero `price_eur` (`007`, `015`, `027`); cannot list other users' `avatars` (`036`); cannot delete `chat-attachments` referenced by sent messages (`029`). |
| **`authenticated` — `approved` mentor** | All approved-member capabilities plus accept/decline/complete own bookings, assign `kit_tasks` to mentees with active bookings, sync 14-day `mentor_busy_slots` (when `calendar_connected = true`, `038`). | Switching to `mentor` resets `status = 'pending'` until admin-approved (`030`). Once `id_verified_by_admin = true`, `mentor-ids` object is write/delete-locked (`trg_lock_verified_mentor_id_object`, `034`). Disconnecting calendar purges all busy slots (`038`). Cannot spoof `aura`, `edu_verified`, or `id_verified_by_admin`. |
| **`authenticated` — `rejected`** (F-05 lockout) | Read own private profile (`get_my_private_profile()`) and request account deletion (`delete-account` with recent re-auth). | Blocked from **all** post-approval reads/writes including prior peer groups (`is_approved_group_member` hardened in `035`), bookings/kit updates (`035`), role switching (`013`, `030`), `.edu` OTP (`032`), recovery OTP (`033`), `avatars` read/write/list (`036`), and `mentor-ids` upload/delete (`029`, `034` — admin erasure required). |
| **`authenticated` — `approved` admin** | `public.is_admin()` (`role = 'admin' AND status = 'approved'`). Can call `admin_list_profiles()` and `admin_get_mentor_id_version()`, approve/reject/promote/demote users, verify Student IDs (`reviewed_by`/`reviewed_at` stamped server-side), approve group memberships, moderate/delete reported messages & reviews, and delete user storage PII. | Cannot demote, reject, or delete the **last** approved admin (`trg_prevent_last_admin_demotion` / `trg_prevent_last_admin_delete`, `038`). Setting an admin's `status` to `'rejected'` or `'pending'` immediately revokes all admin RLS & RPC access (`019`). |
| **`service_role`** (Edge Functions & ops only) | Execute service-only atomic RPCs (`mod_insert_chat_message`, `mod_create_booking`, `mod_create_review`, `issue_edu_otp_code`, `consume_otp_attempt`, `issue_recovery_otp_code`, `consume_recovery_otp_attempt`, `delete_user_account`, `finalize_user_account_deletion`), query `storage_usage_by_user` and `mentor_id_retention_due`, and call `auth.admin.*`. | **Never** embedded in iOS/Web clients or committed to git. Every Edge Function validates caller JWT (`auth.getUser`) or rate-limited unauthenticated input before performing scoped `service_role` operations. |

---

## 2. Server-Side RLS, Trigger & Edge-Proxy Boundaries

### Database & RLS Hardening
- **Private Column Isolation (`018`, `023`, `034`):** `public.profiles` column-level `SELECT`/`UPDATE` grants hide `email`, `edu_email`, `student_id_url`, `student_id_verified_version`, `reviewed_by`, and `reviewed_at` from peer queries. Self-reads use `get_my_private_profile()` (which redacts `reviewed_by` for non-admins); admin views use `admin_list_profiles()`.
- **No Status Oracle (`035`):** `public.is_approved()` takes zero arguments and inspects `auth.uid()` only; `EXECUTE` on `public.is_approved(uuid)` is revoked from `public, anon, authenticated`.
- **Trigger Guardrails (Never Bypassed via `current_user`):** All `SECURITY DEFINER` triggers inspect `auth.role()` / `pg_trigger_depth()` (`013`, `015`) and are regression-checked by [`docs/ci/assert_trigger_guards.sql`](./ci/assert_trigger_guards.sql):
  - `trg_prevent_role_status_escalation` & `enforce_profile_insert_integrity` (`profiles`)
  - `trg_enforce_booking_integrity` (`bookings` — locks `price_eur = 0`, valid tiers, mentor service toggles, overlap guard, valid state transitions)
  - `trg_enforce_chat_message_attachment_integrity` (`chat_messages` — host/bucket/thread-scoped URL checks)
  - `trg_enforce_group_membership_update_integrity` & `trg_enforce_kit_task_immutability`
  - `trg_lock_verified_mentor_id_object` (`storage.objects` — `FOR SHARE` lock against TOCTOU photo swaps during verification)
  - `trg_prevent_last_admin_demotion` & `trg_prevent_last_admin_delete` (advisory-locked via `btdt_last_admin_delete_guard`)
  - Mid-deletion lockdown triggers (`block_profile_insert_during_deletion`, `block_storage_write_during_deletion`, `block_queued_attachment_reuse`) preventing write-skew resurrection during `delete-account` (`038`).

### Moderated Edge-Proxy Write Boundary
Direct `INSERT` from `authenticated` is revoked on all moderated user-content tables:
- **`chat_messages` & `peer_group_messages` (`025`, `026`)** → `send-chat-message` → `mod_insert_chat_message` (20 DM/min + 20 group/min per user).
- **`bookings` (`027`, `028`)** → `create-booking` → `mod_create_booking` (10 bookings/hr per student).
- **`mentor_reviews` (`037`)** → `create-review` → `mod_create_review` (advisory-locked Aura recalculation).
- **Moderation Pipeline:** Layer 1 (OpenRedaction + Obscenity + `MODERATION_BLOCKED_DOMAINS` + `MODERATION_BLOCKED_TERMS`) → Layer 2 (OpenAI `omni-moderation-latest` on clean text + 60s signed URLs for chat images). Layer 2 **fails closed** (`503 moderation_unavailable`) on missing key, timeout (>3s), 429, or 5xx. **Accepted residual risk:** no OCR on image screenshots; PDF body contents are unscanned (filenames/text only).

### OTP & Account Deletion Boundaries
- **`.edu` OTP (`031`, `032`):** `send-edu-otp` / `verify-edu-otp` with `EDU_OTP_PEPPER` (≥16 chars, fail-closed `500`), 1 active code per `(user_id, edu_email)`, 10-min TTL, 60s cooldown, 5/hr per user, 3/hr per email, atomic 5-attempt cap (`consume_otp_attempt`).
- **Recovery OTP (`033`):** `send-recovery-otp` / `verify-recovery-otp` with domain-separated `RECOVERY_OTP_PEPPER` (≥16 chars, fail-closed `500`), 60s cooldown, 3/hr per email, 20/hr per hashed IP, pre-consumed dummy rows for unknown/rejected/banned accounts, atomic 5-attempt cap, server-side 256-bit `token_hash` exchange, and non-token Supabase Reset Password email template.
- **Account Deletion (`038`):** `delete-account` validates caller JWT and requires recent authentication (`amr` timestamp within `10` minutes; stale/refresh-only/missing `amr` fails closed with `403 REAUTH_REQUIRED`), queues storage cleanup via `delete_user_account`, deletes storage objects + `auth.users`, and clears the job via `finalize_user_account_deletion`.

### Storage Bucket Boundaries (`010`, `012`, `016`, `022`, `029`, `034`, `036`)
- `avatars`: Public direct GET only (`/object/public/avatars/<uid>.jpg`), 5 MB max, `SELECT`/listing restricted to non-rejected owner or approved admin.
- `mentor-ids`: Private, 10 MB max, owner/admin signed URLs only; owner writes/deletes blocked once `id_verified_by_admin = true` or `status = 'rejected'`.
- `chat-attachments`: Private, 15 MB max, thread-participant/admin signed URLs only; owners cannot delete attachments referenced by sent `chat_messages`.
- *Note:* Storage API MIME allow-lists validate header-declared `Content-Type`, not magic bytes.

### Client-Only Defense-in-Depth (`F-22`)
Implemented in iOS (not a substitute for server controls): `LocalAuthentication` step-up (5-min monotonic TTL, cleared on background/sign-out) gating Admin Console actions/emails/ID previews, strict Keychain status checks with fail-closed stale-token wipe, and synchronous `UIWindow`-level privacy curtain on app switcher/background. TLS certificate pinning and jailbreak detection are explicitly deferred during beta.

---

## 3. Key-Rotation & Incident Runbook

### Secret & Credential Rotation Matrix

| Secret / Credential | Where Stored | Blast Radius of Compromise | Rotation Procedure & Impact |
| :--- | :--- | :--- | :--- |
| **`SUPABASE_SERVICE_ROLE_KEY`** | Supabase auto-injected Edge secret (never in git/client) | **CRITICAL:** Full DB (bypasses RLS), Auth Admin, and Storage access. | Rotate **JWT Secret** in **Supabase Dashboard → Project Settings → API** (regenerates `anon` and `service_role` keys). Immediately update `SUPABASE_ANON_KEY` in iOS/Web builds (force-upgrade required), redeploy Edge Functions, and audit `profiles`/`auth.users` for unauthorized admin promotions or data access. |
| **`SUPABASE_ANON_KEY`** (publishable) | `BTDT/SupabaseService.swift`, Web `.env` | **LOW** (public by design; bounded by RLS and `anon` zero-grant policy). | Only rotate alongside a JWT Secret rotation above; ship updated client build. |
| **Database Password** | Supabase Dashboard & password manager | **CRITICAL:** Direct Postgres superuser access if network-reachable. | Rotate in **Supabase Dashboard → Project Settings → Database**, update any external CI/migration scripts, and check `pg_stat_activity` for unexpected sessions. |
| **`EDU_OTP_PEPPER`** (≥16 chars) | `supabase secrets` | **MEDIUM:** Offline brute-force of leaked `edu_otp_codes` hashes (10-min TTL). | Generate new ≥32-byte random hex (`openssl rand -hex 32`), run `supabase secrets set EDU_OTP_PEPPER=...`. **Impact:** invalidates in-flight 10-min `.edu` OTP codes only (users tap Resend). |
| **`RECOVERY_OTP_PEPPER`** (≥16 chars) | `supabase secrets` | **MEDIUM:** Offline brute-force of leaked `recovery_otp_codes` OTP/IP hashes. | Generate new ≥32-byte random hex (distinct from `EDU_OTP_PEPPER`), run `supabase secrets set RECOVERY_OTP_PEPPER=...`. **Impact:** invalidates in-flight 10-min recovery codes only. |
| **`RESEND_API_KEY`** | `supabase secrets` (+ Dashboard SMTP if shared) | **MEDIUM:** Unauthorized email sending from verified domain. | Create a new API key in Resend Dashboard, run `supabase secrets set RESEND_API_KEY=...` (and update Supabase Auth SMTP password if shared), test `send-edu-otp` / `send-recovery-otp`, then revoke the old key in Resend. |
| **`OPENAI_API_KEY`** | `supabase secrets` | **MEDIUM:** Unauthorized OpenAI API spend; **missing/revoked key fails closed (`503`)** on all chat/booking/review writes. | **Zero-downtime order:** create new key in OpenAI Dashboard → `supabase secrets set OPENAI_API_KEY=...` → verify chat/booking/review send succeeds → revoke old key. |
| **Google OAuth Client Secret** | Supabase Dashboard → Auth → Providers → Google | **MEDIUM:** OAuth token exchange abuse. | Create new secret in Google Cloud Console, update Supabase Auth provider config, verify iOS Google sign-in, then delete old secret. |

### Emergency Incident Procedures
1. **Compromised Admin Account:**
   - Immediately set `status = 'rejected'` (or `role = 'student'`) on the compromised admin row in **Supabase Dashboard → Table Editor → `profiles`** (ensure at least one other approved admin exists first; `038` blocks demoting the last admin).
   - Revoke the user's sessions via `auth.admin.signOut(uid, 'global')` or Dashboard **Authentication → Users**.
   - Audit `profiles` rows where `reviewed_by = <compromised_admin_uid>` and `group_memberships` approved by that admin.
2. **Suspected Key Leak in Git:**
   - Rotate the leaked credential immediately (do not wait for history scrub), verify via `gitleaks`, and confirm `.gitignore` blocks local secret files (`supabase/seed.local.sql`, `.env`).
3. **Break-Glass Rollback Rules:**
   - **Never** run any file in `archive/` (reintroduces patched vulnerabilities).
   - **Never** restore `{{ .Token }}` into the Dashboard Reset Password email template during a recovery rollback.
   - If rolling back `038`, undeploy `delete-account` and confirm `account_deletion_jobs` is empty first.
   - Follow [`docs/SERVER_SETUP.md`](./SERVER_SETUP.md#7-backup-pitr--restore-runbook) if a PITR restore is required.
