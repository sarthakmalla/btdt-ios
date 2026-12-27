# BTDT Data Inventory, Retention & Account Deletion Map (DRAFT)

> **Status: DRAFT — Engineering Data Inventory for Legal & Privacy Review.**
> This document describes what the BTDT iOS app and Supabase backend currently store, transmit, retain, and delete. It is **not** final legal advice; have qualified legal counsel finalize the public Privacy Policy (`https://btdt.study/privacy`), Terms of Service (`https://btdt.study/terms`), GDPR Article 13/14 notices, and App Store Privacy Nutrition Labels prior to public launch.

---

## 1. Account Deletion Policy (Approved: Cascade Delete)

In-app account deletion is initiated via **Profile / Settings → Delete Account** (available to approved students, approved mentors, pending mentors, and restricted/rejected accounts for App Store Guideline 5.1.1(v) and GDPR Art. 17 compliance).

### Server-Side Enforcement (`supabase/functions/delete-account` + Migration `038`)
1. **Session-Scoped Authentication & Recent Re-Auth:** Caller presents a valid Supabase JWT (`auth.getUser`) whose **own session `amr` claim** contains a non-refresh interactive authentication timestamp **≤ 10 minutes** old (never falling back to account-wide `last_sign_in_at`). Missing-`amr`, refresh-only, or stale sessions fail closed with HTTP `403 REAUTH_REQUIRED`.
2. **Confirmation & Step-Up:** Client requires typing exact `DELETE`, invokes Face ID / Touch ID / device passcode (`LAContext .deviceOwnerAuthentication`) when configured on the device, and sends `{ "confirm": "DELETE" }`. Passcode-less devices are not hard-blocked; server-side session `amr ≤ 10 min` remains the security boundary.
3. **Atomic Database Cascade, Mid-Deletion Lockdown & Durable Storage Queue:** `public.delete_user_account(p_user_id)` (`SECURITY DEFINER`, `service_role` only) executes **first**:
   - Locks the target profile and enforces the serialized `btdt_last_admin_delete_guard` advisory lock (shared with `trg_prevent_last_admin_demotion` and `trg_prevent_last_admin_delete` on `profiles`) so concurrent admin deletion/demotion/direct-DELETE cannot leave 0 approved admins and never wipes storage on `409 LAST_ADMIN`.
   - Records the user in `public.account_deletion_jobs` (`references auth.users(id) on delete cascade`, activating `trg_block_profile_insert_during_deletion` and `trg_block_storage_write_during_deletion` so no profile can be recreated and no files can be uploaded during deletion or retry).
   - Cascades `public.profiles` + OTP rows, acquires per-path advisory locks (`btdt_chat_attachment:<path>`) shared with `trg_block_queued_attachment_reuse` to eliminate write-skew races, preserves counterparty attachments still referenced in surviving threads, and persists all remaining unreferenced objects into `public.account_deletion_storage_queue` (`primary key (user_id, bucket_id, object_name)`).
4. **Storage Deletion (Fail-Closed via Storage API):** `delete-account` removes all queued objects in batches of 100 across `mentor-ids`, `avatars`, and `chat-attachments` via Supabase Storage API (running as `service_role`, bypassing `trg_lock_verified_mentor_id_object`).
5. **Auth Hard Delete, Cascade Finalization & Post-Delete Session Cleanup:** Hard-deletes `auth.users` via `auth.admin.deleteUser(uid, false)` (which atomically cascades `account_deletion_jobs` and `account_deletion_storage_queue` with zero retained rows, and frees email/OAuth identity for `B-17`), runs `public.finalize_user_account_deletion(uid)` as an idempotent safety net, and runs best-effort `auth.admin.signOut(jwt, 'global')`. Concurrent double-submit `404` / `auth_user_exists=false` responses are handled idempotently without stranding queue rows. *(Ops note: before manually deleting any `auth.users` row with an active `account_deletion_jobs` entry from Supabase Dashboard, drain its `account_deletion_storage_queue` paths via Storage API first so queued blobs are not orphaned when `ON DELETE CASCADE` clears the queue.)*
6. **Client Scrub:** iOS `BTDTStore.signOut(clearingUserId:)` wipes Keychain tokens, `@AppStorage` / `UserDefaults` (`btdt_*` keys, custom kit tasks, seen counts), local avatar/ID photo files, and in-memory state.

---

## 2. Database Tables Inventory (`auth` & `public`)

| Table | Personal Data Stored | Purpose | Retention Window | On Account Deletion (Cascade) |
|---|---|---|---|---|
| `auth.users` (+ `auth.identities`, `auth.sessions`, `auth.refresh_tokens`) | Email, password hash / Apple or Google OAuth subject, `last_sign_in_at`, session metadata | Authentication & session management | Until account deletion | **Hard deleted** (`auth.admin.deleteUser(uid, false)`) |
| `public.profiles` | Full name, email, role, status, home/target country, university, degree, year, bio, languages, availability, `calendar_connected`, `edu_email`, `edu_verified`, `avatar_url`, `student_id_url`, `id_verified_by_admin`, `reviewed_by`, `reviewed_at`, `last_online_at` | Core profile, mentor verification & audit trail | Until account deletion (`student_id_url` image due for purge >30d post-decision) | **Deleted** (`profiles.reviewed_by` on *other* users set to `NULL`) |
| `public.bookings` | `student_id`, `mentor_id`, tier, slot label, notes, status, timestamps, price (0 in beta) | Session scheduling | Until account deletion | **Cascades** (rows where user is student or mentor) |
| `public.chat_threads` | `student_id`, `mentor_id`, created timestamp | 1-on-1 Safe-Chat threading | Until account deletion | **Cascades** (threads involving deleted user) |
| `public.chat_messages` | `thread_id`, `sender_id`, text content, `image_url`, `pdf_name`, `pdf_url`, timestamps | Safe-Chat messaging | Until account deletion | **Cascades** (via `thread_id` and `sender_id`) |
| `public.chat_reports` | `message_id`, `reporter_id`, reason, timestamp | Abuse/safety reporting | Until account deletion or resolution | **Cascades** (via `message_id` and `reporter_id`) |
| `public.kit_tasks` | `user_id`, optional `mentor_id`, task title, phase, completion state | Student departure checklist | Until account deletion | Own tasks **cascade**; `mentor_id` on student tasks set to **`NULL`** |
| `public.peer_groups` | Campus group name, university, description | Campus communities | Platform lifetime | Unchanged (no personal user FK) |
| `public.group_memberships` | `group_id`, `user_id`, status, `reviewed_by`, timestamps | Campus group membership | Until account deletion | Own memberships **cascade**; `reviewed_by` on others set to **`NULL`** |
| `public.peer_group_messages` | `group_id`, `sender_id`, message text, timestamp | Campus group chat | Until account deletion | **Cascades** (sender's messages) |
| `public.peer_group_message_reports` | `message_id`, `reporter_id`, reason, timestamp | Group safety reporting | Until account deletion | **Cascades** (via `message_id` and `reporter_id`) |
| `public.mentor_reviews` | `booking_id`, `student_id`, `mentor_id`, rating (1–10), comment | Mentor feedback & Bayesian Aura | Until account deletion | **Cascades** (`trg_sync_mentor_aura_from_reviews` recomputes mentor Aura) |
| `public.mentor_busy_slots` | `mentor_id`, `start_at`, `end_at`, generic `"Busy"` reason (no Apple Calendar titles) | Hiding busy slots from student booking (14-day rolling window) | Immediately deleted on calendar disconnect (`trg_cleanup_busy_slots_on_calendar_disconnect`) or account deletion | **Cascades** |
| `public.edu_otp_codes` | `user_id`, `edu_email`, HMAC-SHA256 OTP hash, attempts, expiry | Mentor `.edu` email verification | 10-minute code TTL | **Deleted** explicitly + cascade from `auth.users` |
| `public.recovery_otp_codes` | `user_id`, email, HMAC-SHA256 OTP hash, hashed caller IP, attempts, expiry | Password recovery OTP & rate limiting | 10-minute code TTL | **Deleted** explicitly + cascade from `auth.users` |

---

## 3. Storage Buckets Inventory (`storage.objects`)

| Bucket | Visibility & Limits | Path Convention | Retention Policy | On Account Deletion |
|---|---|---|---|---|
| `mentor-ids` | **Private**, 10 MB max (`jpeg`, `png`, `webp`, `heic`) | `<lower(uid)>.jpg` | **Max 30 days post-decision** (`approved` or `rejected`) or >30 days for orphaned objects (`profile_status = 'orphaned'`). Tracked by `public.mentor_id_retention_due` (`service_role` only). | Removed via Storage API (case-insensitive SQL lookup) |
| `avatars` | **Public** URL delivery (bucket listing restricted by Migration `036`), 5 MB max (`jpeg`, `png`, `webp`) | `<lower(uid)>.jpg` | Until replaced or account deletion | Removed via Storage API (`<uid>*`, `<uid>/*`) |
| `chat-attachments` | **Private**, 15 MB max (`jpeg`, `png`, `webp`, `heic`, `pdf`) | `<lower(uid)>/<filename>` | Until account deletion (owner cannot delete sent/referenced evidence individually) | Removed via Storage API (`<uid>/*` + attachments in cascading threads) |

### Ops Runbook: Purging >30-Day Mentor Student IDs (Automated via Migration `041` + `purge-mentor-ids`)
1. Automated daily execution is handled by the `purge-mentor-ids` Edge Function (`supabase/functions/purge-mentor-ids/`) scheduled via `pg_cron` + `pg_net` + Supabase Vault (`btdt-purge-mentor-ids-daily`, see [`docs/SERVER_SETUP.md`](./SERVER_SETUP.md#5-deploy-edge-functions--configure-secrets)), authenticated exclusively with `MENTOR_ID_PURGE_SECRET` (≥32 chars).
2. Each run queries `public.mentor_id_retention_due` (bounded batch `1..100`, oldest `decision_at` first), deletes each due `object_name` from `mentor-ids` via the `service_role` Storage API (so `trg_lock_verified_mentor_id_object` permits verified-mentor deletion and S3 blobs are reclaimed), and calls `public.finalize_mentor_id_retention_purge(...)` which verifies the object is absent from `storage.objects`, clears `profiles.student_id_url`, stamps `profiles.student_id_purged_at` (preserving `id_verified_by_admin`, `edu_verified`, `student_id_verified_version`, `reviewed_by`, and `reviewed_at`), and logs an audit entry in `public.mentor_id_purge_log` (`service_role` only).
3. Manual dry-run or audit inspection (`service_role` SQL Editor):
   ```sql
   select user_id, object_name, profile_status, decision_at, days_since_decision
   from public.mentor_id_retention_due
   order by decision_at asc;

   select object_name, user_id, profile_status, profile_cleared, purged_at
   from public.mentor_id_purge_log
   order by purged_at desc
   limit 50;
   ```

---

## 4. On-Device iOS Storage

| Store | Keys / Files | Sensitive? | Cleared on Sign Out / Account Deletion? |
|---|---|---|---|
| iOS Keychain (`TokenKeychain`) | `btdt_sb_access_token`, `btdt_sb_refresh_token` | Yes (session JWTs) | Yes (with fail-closed pending wipe marker if Keychain is locked) |
| `UserDefaults` / `@AppStorage` | `btdt_sb_user_id`, `btdt_signed_in`, `btdt_user_name`, `btdt_user_email`, profile/mentor/calendar preferences, `btdt_custom_kit_tasks_<uid>`, `btdt_thread_seen_counts` | Profile & UI cache | Yes (`BTDTStore.signOut(clearingUserId:)`) |
| App Documents Directory | Local cached avatar photo files (`mentor_photo.jpg`, `student_photo.jpg`) | Cached avatar | Yes (`FileManager.default.removeItem`) |
| Apple Calendar (`EventKit`) | Read-only busy intervals (next 14 days); **event titles/notes are never read or uploaded** | Calendar availability | Disconnecting calendar sets `calendar_connected = false` and deletes `mentor_busy_slots` server-side |

---

## 5. Third-Party Sub-Processors & External Services

| Sub-Processor | Data Shared | Purpose | Notes for Privacy Policy / Nutrition Labels |
|---|---|---|---|
| **Supabase** (Postgres, Auth, Storage, Edge Functions, Realtime) | All database rows and storage buckets listed above | Primary backend infrastructure & authentication | Verify EU/regional hosting & DPA before public launch |
| **OpenAI Moderation API** (`omni-moderation-latest`) | Layer-1-clean Safe-Chat text, 60-second signed URLs for chat image attachments, booking slot labels/notes, mentor review comments | Automated Layer 2 safety & harm moderation | Invoked server-side from `send-chat-message`, `create-booking`, `create-review`; fail-closed on outage |
| **Resend** | User email address (or `.edu` email), verification/recovery OTP emails | Transactional email delivery (`send-edu-otp`, `send-recovery-otp`) | Verify domain SPF/DKIM/DMARC & DPA |
| **Apple Sign In / Google OAuth** | OAuth identity tokens, name, email (when chosen by user) | Federated authentication | Optional login providers |

---

## 6. Legal Sign-Off Checklist (Pre-Launch Blockers)
- [ ] Counsel reviews and finalizes `https://btdt.study/privacy` and `https://btdt.study/terms`.
- [ ] Remove the `DRAFT — PENDING LAWYER SIGN-OFF` badge from `LegalDocumentSheet` (`BTDT/AuthView.swift`) only after final legal copy is live.
- [ ] Verify App Store Connect Privacy Nutrition Labels match Section 2–5 above.
- [ ] Schedule recurring `service_role` purge job for `public.mentor_id_retention_due` (>30 days post-decision and orphaned `mentor-ids` >30 days old).
- [ ] **Trust & Safety / Legal Trade-Off (Rejected-User Re-Registration):** Under hard-delete `B-17`, a `rejected` user who invokes `delete-account` cascades their `chat_reports` / `peer_group_message_reports` and frees their email for clean re-registration (`status = 'approved'` as a student). Confirm with counsel whether a privacy-preserving salted hash ban-list (under GDPR Art. 6(1)(f) legitimate interest) is required post-MVP to prevent ban evasion.
