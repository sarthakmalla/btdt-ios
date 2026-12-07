# BTDT — Full Requirements & Roadmap

This document tracks what is already implemented in **BTDT iOS** (`btdt-ios`) and **BTDT Web** (`btdt-web` / `btdt-alpha-upgraded`), and what remains to be completed for full production readiness.

---

## 1. Completed & Wired
- **Database Schema & Security (`docs/supabase_schema.sql`)**
  - Tables: `profiles`, `bookings`, `chat_threads`, `chat_messages`, `kit_tasks`, `peer_groups`, `group_memberships`.
  - Row-Level Security (RLS) policies + `is_admin()` helper + `prevent_role_status_escalation()` trigger.
- **Authentication (`BTDT/AuthView.swift`, `BTDT/SupabaseService.swift`)**
  - Email/Password Sign Up & Sign In wired to Supabase Auth (`/auth/v1/signup`, `/auth/v1/token`).
  - Google OAuth flow wired via `ASWebAuthenticationSession` (`btdt://auth-callback`).
  - Onboarding profile sync (`role`, `home_country`, `target_country`, `target_university`, `degree`, `bio`, `languages`).
- **Mentor Verification (`BTDT/MentorView.swift`)**
  - `MentorVerificationCard` inside Mentor Studio (hidden from students):
    - `.edu` Email OTP (`/auth/v1/otp` + `/auth/v1/verify`).
    - Student ID card photo upload via `PhotosPicker` to Supabase Storage (`mentor-ids` bucket).
- **Relocation Kit & Safe-Chat (`BTDT/KitView.swift`, `BTDT/ChatView.swift`)**
  - `KitView` syncs task completion (`is_done`) and custom task creation to `kit_tasks`.
  - `ChatView` resolves/creates `chat_threads`, polls `chat_messages` every 3s for live receiving, uploads photo/PDF attachments to `chat-attachments`, and enforces local Safe-Chat contact blocking.
- **Bookings & Peer Groups (`BTDT/PeersView.swift`, `BTDT/MentorView.swift`, `BTDT/SessionsView.swift`)**
  - `PeersView` loads approved mentors from Supabase, submits bookings to `bookings`, and lets students request to join `peer_groups` (`group_memberships`).
  - `MentorView` syncs mentor Accept/Decline booking decisions back to Supabase `bookings`.
- **Admin Consoles (`BTDT/AdminView.swift`, `btdt-web/src/AdminDashboard.tsx`)**
  - In-app **Admin** tab (visible only when `role == "admin"`).
  - Web Admin Dashboard with short-name login, stats, search/role filters, group join approvals, and Student ID photo preview.

---

## 2. Supabase Dashboard Setup Requirements (Manual Steps)
1. **Profiles Verification Columns** (run in **SQL Editor** if not already run):
   ```sql
   alter table public.profiles
     add column if not exists edu_email text default '',
     add column if not exists student_id_url text;
   ```
2. **Storage Buckets** (in **Storage**):
   - Create **`mentor-ids`** (Private, owner & admin signed-URL access) for Student ID card uploads.
   - Create **`avatars`** (Public) for user profile photos.
   - Create **`chat-attachments`** (Private) for Safe-Chat photos/PDFs.
3. **Realtime** (in **Database → Replication**):
   - Enable Realtime for `chat_messages` and `bookings`.
4. **OAuth Providers** (in **Authentication → Providers** & **URL Configuration**):
   - Add `btdt://auth-callback` under **Redirect URLs**.
   - **Google:** Add Web Application Client ID & Secret from Google Cloud Console.
   - **Apple (requires Apple Developer Program, \$99/yr):** Add Services ID + `.p8` key and enable **Sign in with Apple** capability in Xcode.

---

## 3. Remaining Engineering Tasks (Next Phase)
- **Automated Student ID Checks (Optional Server-Side):**
  - Add a Supabase Edge Function to check EXIF metadata (tamper detection) and run OCR on uploaded Student IDs before Admin review.
- **Payments (Optional):**
  - Integrate Stripe / Apple Pay for paid booking tiers (*€15 / €25 / €80*) when monetization is turned on.
- **Main Website Integration (`btdt-alpha-upgraded`):**
  - Port `AdminDashboard` into `btdt-alpha-upgraded/admin.html` using the site's native HTML/CSS/JS if you want the Admin Console hosted directly inside your main website.
- **Push Notifications:**
  - Configure APNs + Supabase Edge Function triggers for new messages, booking requests, and approval updates.
