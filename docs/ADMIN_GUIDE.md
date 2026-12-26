# BTDT Admin Guide

BTDT supports **role-based admin access** (`role = 'admin'` and `status = 'approved'` in `public.profiles`). Admins can:
- **Approve or reject** incoming mentors and moderate user accounts (`status: pending → approved/rejected`).
- **Verify Student IDs** (`id_verified_by_admin = true`, bound to the rendered `mentor-ids` object version) and promote/demote mentors.
- **Approve peer group join requests** (`group_memberships`) and create campus peer groups.
- **Review reports & monitor activity** across bookings, chats, reviews, and users.

## 1. Make Yourself an Admin
1. Sign up normally in the BTDT iOS app (or Web app) with your email.
2. Open **Supabase Dashboard → Table Editor → `profiles`**.
3. Find your row and change:
   - `role` → `admin`
   - `status` → `approved`
4. Restart the app. The **Admin** tab will automatically appear (derived solely from your server-verified profile).

## 2. Where to Manage Things
- **In-App Admin Tab (`btdt-ios`):** Dedicated admin view with biometric/device-passcode step-up (`LocalAuthentication`, 5-minute TTL, cleared on background/sign-out — client defense-in-depth per `F-22`) gating approvals, rejections, demotions, Student ID previews, user emails, and group actions.
- **Web Admin Dashboard (`btdt-web`):** Larger-screen view for browsing users, bookings, and group requests.

## 3. Approval, Verification & Reject Semantics (Server-Enforced)
All authorization is enforced at the database and Edge Function boundary via parameterless `public.is_approved()`, `public.is_admin()`, `public.is_not_rejected()`, and `public.can_write_own_mentor_id()` (Migrations `019`, `030`, `032`, `034`, `035`, `036`, `038`):

- **Student auto-approval vs. pending mentors (Migration `030`):**
  - New **student** sign-ups are created with `role = 'student'` and `status = 'approved'`.
  - Users switching `role` to `'mentor'` are automatically forced to `status = 'pending'` (`trg_prevent_role_status_escalation`). Switching back to `'student'` preserves their current `status` so pending accounts cannot self-approve.
- **Pending users (`status = 'pending'`) — Onboarding Tier only:**
  - May update allowed profile fields (within trigger guardrails), upload verification assets (`mentor-ids` and `avatars`), and complete `.edu` OTP verification (`send-edu-otp` / `verify-edu-otp`).
  - **Cannot** create or update bookings, chat threads, chat messages, chat attachments, kit tasks, mentor reviews, mentor busy slots, peer group memberships, or peer group messages (`public.is_approved() = false`).
- **Approved users (`status = 'approved'`) — Full Member Tier:**
  - Unlocked for post-approval writes according to `role`. Bookings and new chat threads additionally require the target mentor to have `role = 'mentor'` **and** `status = 'approved'`.
  - Parameterless `public.is_approved()` checks `auth.uid()` only; `public.is_approved(uuid)` is revoked from `authenticated` (Migration `035`) to prevent cross-user status enumeration.
- **Rejected users (`status = 'rejected'`) — Full Lockout (F-05 / Migrations `019`, `032`, `035`, `036`):**
  - Blocked from **all** post-approval writes and updates (`bookings`, `chat_threads`, `chat_messages`, `kit_tasks`, `mentor_reviews`, `mentor_busy_slots`, `group_memberships`, `peer_group_messages`), even with an existing JWT.
  - Blocked from reading prior campus peer groups (`peer_group_messages`, member lists, fellow member profiles, and group reports) via hardened `public.is_approved_group_member(uuid)` (Migration `035`).
  - Blocked from switching roles (`trg_prevent_role_status_escalation`), initiating or verifying `.edu` OTP or password-recovery OTP (`032`, `033`), writing/listing `avatars` (`036`), and uploading/updating/deleting `mentor-ids` (`029`, `034` — admin erasure is required for rejected `mentor-ids` PII).
  - **Admin revocation:** `public.is_admin()` requires **both** `role = 'admin'` and `status = 'approved'`. Setting an admin's `status` to `'rejected'` (or `'pending'`) immediately strips all admin RLS access and admin RPCs (`admin_list_profiles()`, `admin_get_mentor_id_version()`).
  - **Last-admin protection (Migration `038`):** `trg_prevent_last_admin_demotion` and `trg_prevent_last_admin_delete` block demoting, rejecting, or deleting the final approved admin account.
  - Re-approving a user (`status → 'approved'`) restores normal access according to their `role`.
- **Admin Student ID Verification Audit & Lock (Migration `034`):**
  - Verifying a mentor's Student ID sets `id_verified_by_admin = true` bound to `student_id_verified_version` (from `admin_get_mentor_id_version(uid)`) and stamps server-side `reviewed_by` and `reviewed_at` (`reviewed_by` is redacted from non-admins in `get_my_private_profile()`).
  - Once `id_verified_by_admin = true`, `trg_lock_verified_mentor_id_object` locks the user's `mentor-ids` object against swaps or self-deletion.
  - Purge verified/rejected Student ID images >30 days after decision using the `service_role`-only `public.mentor_id_retention_due` view (see [`docs/DATA_INVENTORY.md`](./DATA_INVENTORY.md)).
