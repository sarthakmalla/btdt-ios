# BTDT Admin Guide

BTDT supports **role-based admin access** (`role = 'admin'` in the `profiles` table). Admins can:
- **Approve or reject** incoming students/peers (`status: pending → approved/rejected`).
- **Add or promote mentors** (including marking `.edu` verified).
- **Approve peer group join requests** (`group_memberships`).
- **Monitor activity** across bookings, chats, and users.

## 1. Make Yourself an Admin
1. Sign up normally in the BTDT iOS app (or Web app) with your email.
2. Open **Supabase Dashboard → Table Editor → `profiles`**.
3. Find your row and change:
   - `role` → `admin`
   - `status` → `approved`
4. Restart the app. The **Admin** tab will automatically appear.

## 2. Where to Manage Things
- **In-App Admin Tab (`btdt-ios`):** Best for quick approvals on your phone (pending students, mentor requests, group joins, and adding a mentor).
- **Web Admin Dashboard (`btdt-web`):** Best for scrolling through all users, bookings, and group requests on a larger screen.

## 3. Approval & Reject Semantics (Server-Enforced)
Access is enforced at the database boundary via `public.is_approved(auth.uid())` and `public.is_admin()` (Migration `019`):
- **Pending users (`status = 'pending'`) — Onboarding Tier only:** May insert/update their own `profiles` row (within trigger guardrails), upload verification assets (`mentor-ids` and `avatars`), and complete `.edu` OTP verification. They **cannot** create bookings, chat threads, chat messages, chat attachments, kit tasks, mentor busy slots, or peer group messages until approved.
- **Approved users (`status = 'approved'`) — Full Member Tier:** Unlocked for all post-approval writes. Bookings and new chat threads additionally require the target mentor to have `role = 'mentor'` **and** `status = 'approved'`.
- **Rejected users (`status = 'rejected'`):**
  - Blocked from all post-approval writes (`is_approved(auth.uid()) = false`), even with an existing JWT.
  - Blocked from switching roles (`trg_prevent_role_status_escalation`).
  - **Admin revocation:** `public.is_admin()` requires **both** `role = 'admin'` and `status = 'approved'`. Setting an admin's `status` to `'rejected'` (or `'pending'`) immediately strips all admin RLS access and admin RPCs (`admin_list_profiles()`).
  - Re-approving a user (`status → 'approved'`) restores normal access according to their `role`.
