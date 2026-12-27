# BTDT Server Setup Runbook (Supabase)

Single end-to-end setup, upgrade, verification, and backup/restore runbook for **BTDT iOS** and **BTDT Web**. For the role threat model, RLS boundaries, and key-rotation procedures, see [`docs/SECURITY.md`](./SECURITY.md).

---

## 1. Create Supabase Project & Auth Dashboard Checklist
- [ ] Create a Supabase project (choose the region closest to users, record the region in [`docs/DATA_INVENTORY.md`](./DATA_INVENTORY.md), and set a strong DB password stored in your password manager).
- [ ] In **Project Settings → API**, copy `SUPABASE_URL` and the publishable `SUPABASE_ANON_KEY`:
  - **iOS:** configure `SUPABASE_URL` / `SUPABASE_ANON_KEY` in `BTDT/SupabaseService.swift` (never commit `service_role` keys or secrets).
  - **Web:** configure `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY` in `.env` (see `.env.example`).
- [ ] In **Authentication → URL Configuration**:
  - Add **Redirect URLs:** `https://btdt.study/auth-callback` (Universal Link / signup confirmation) and `btdt://auth-callback` (OAuth callback).
- [ ] In **Authentication → Providers**:
  - Enable **Email**.
  - Enable **Google** (add Web Application Client ID & Secret from Google Cloud Console; iOS uses PKCE via `ASWebAuthenticationSession`).
  - **Apple:** disabled in current beta (`com.apple.developer.applesignin` is removed from `BTDT/BTDT.entitlements`). Only enable when ready to ship Sign in with Apple with a Services ID + `.p8` key and restored Xcode entitlement.
- [ ] In **Authentication → Sessions / JWT Settings** (required for server-side token revocation):
  - **Refresh Token Rotation:** **ON** (prevents replay of rotated refresh tokens; keep **Reuse Interval** at `10` seconds or lower).
  - **JWT Expiry Limit:** `3600` seconds (1 hour) or shorter so revoked access tokens expire quickly.
  - **Time-box user sessions / Inactivity timeout:** set maximum session/refresh token lifetimes (e.g., 30 days max, 7 days idle) to bound unrevoked device sessions. Note: iOS `signOut()` sends best-effort `POST /auth/v1/logout?scope=global` before clearing Keychain tokens so all refresh tokens for the user are revoked server-side.
- [ ] In **Authentication → Providers → Email** and **Authentication → Attack Protection** (server-side password, confirmation & OTP boundary for **B-14**):
  - **Confirm email:** **ON** (required so unverified email signups cannot receive an immediate session; note: email confirmation proves inbox control, not disposable-domain blocking).
  - **Minimum password length:** `10` characters preferred (`8` character floor to match `AuthView.swift` UX; leaving Supabase's default `6` with no complexity allows weak direct-API signups).
  - **Password requirements:** require **lowercase**, **uppercase**, and **digits** (`a-z`, `A-Z`, `0-9`; symbols optional).
  - **Leaked password protection (HaveIBeenPwned):** **ON** (rejects breached passwords on sign-up and password reset).
  - **Email OTP expiry:** set to `600` seconds (10 minutes) or shorter. **Do NOT enable Supabase Auth CAPTCHA** until the iOS client sends `gotrue_meta_security.captcha_token` (enabling it without client support breaks iOS login/signup/recover, and `/auth/v1/verify` is not CAPTCHA-checked).
  - **Unknown-email reset indistinguishability:** keep default non-enumerating recovery behavior on `/auth/v1/recover` (the iOS client maps auth errors generically and never displays raw server bodies).
- [ ] In **Authentication → Email Templates**:
  - **Confirm signup:** paste [`docs/email-templates/confirm-signup.html`](./email-templates/confirm-signup.html).
  - **Reset password:** paste the non-token [`docs/email-templates/reset-password.html`](./email-templates/reset-password.html) immediately at cutover (see §5 below) so GoTrue cannot email uncapped 6-digit `{{ .Token }}` OTPs while `admin.auth.admin.generateLink` remains active for `verify-recovery-otp`.
  - Configure custom SMTP (Resend) with verified SPF/DKIM/DMARC records before public launch.

---

## 2. Canonical Schema Install (Fresh Project)
- [ ] Open **SQL Editor → New Query** and load [`docs/supabase_schema.sql`](./supabase_schema.sql).
- [ ] **Required before running:** replace **ALL** occurrences of `REPLACE_ME_PROJECT_REF` across [`docs/supabase_schema.sql`](./supabase_schema.sql) (CHECK constraints, profile media RPCs, chat attachment trigger, and storage policies) with your Supabase project reference (the `<ref>` in `https://<ref>.supabase.co`), and confirm zero occurrences remain.
- [ ] Run [`docs/supabase_schema.sql`](./supabase_schema.sql) — idempotently creates all **16 public tables** (`profiles`, `bookings`, `chat_threads`, `chat_messages`, `chat_reports`, `kit_tasks`, `peer_groups`, `group_memberships`, `peer_group_messages`, `peer_group_message_reports`, `mentor_reviews`, `mentor_busy_slots`, `edu_otp_codes`, `recovery_otp_codes`, `account_deletion_jobs`, `account_deletion_storage_queue`), **2 service-role monitoring views** (`storage_usage_by_user`, `mentor_id_retention_due`), triggers, RPCs, RLS policies, grants, and storage buckets matching migrations `001`–`040` (`014` retired).
  - Re-running it is safe on a fresh/up-to-date project (**do not** re-run it while `030` is intentionally rolled back, as it includes `030` student auto-approval).

---

## 3. Incremental Migration Apply Order (Existing Deployments)
- [ ] Take a Supabase dashboard backup / verify PITR before applying migrations in production (see §7).
- [ ] Apply **only** forward migrations under [`docs/migrations/`](./migrations/) in strictly ascending numeric order (`014` is permanently retired):
  1. `001_signup_home_country.sql`
  2. `002_profile_last_online_at.sql`
  3. `003_profile_available_tz.sql`
  4. `004_peer_group_messages.sql`
  5. `005_mentor_reviews.sql`
  6. `006_mentor_busy_slots.sql`
  7. `007_booking_slot_and_beta_pricing.sql`
  8. `008_chat_messages_attachment_url_check.sql` *(update project host if not the default project)*
  9. `009_harden_anon_and_profile_insert.sql`
  10. `010_storage_buckets_mime_and_avatar_rls.sql`
  11. `011_grant_reviews_and_group_messages.sql`
  12. `012_edu_otp_codes_and_verification.sql`
  13. `013_fix_role_status_escalation_trigger.sql`
  14. `015_harden_booking_trigger_profile_insert_and_grants.sql`
  15. `016_drop_rogue_generic_storage_policies.sql`
  16. `017_grant_service_role_public_tables.sql`
  17. `018_restrict_profiles_select_and_add_private_rpcs.sql`
  18. `019_gate_writes_and_admin_on_approved_status.sql`
  19. `020_booking_overlap_completion_and_review_integrity.sql`
  20. `021_kit_group_immutability_checks_and_indexes.sql`
  21. `022_harden_chat_attachments_validation_and_rls.sql` *(update project host if not the default project)*
  22. `023_lock_down_profile_columns_and_media_rpcs.sql` *(update project host if not the default project)*
  23. `024_safechat_triggers_and_chat_reports.sql`
  24. `025_mod_insert_chat_message_rpc.sql` *(Phase B: adds service-role-only `mod_insert_chat_message` RPC; keeps direct `INSERT` policies active until Phase D / Migration `026`)*
  25. `026_revoke_direct_chat_insert.sql` *(Phase D: revokes direct `INSERT` and drops direct `INSERT` RLS policies on `chat_messages` and `peer_group_messages`. **Adoption gate:** apply ONLY after Phase C iOS build is live with verified adoption ≥95% active sessions or zero active pre-Phase-C builds, Migration `025` is applied, and `send-chat-message` is deployed and verified; earlier builds receive `42501`. Break-glass rollback block is commented at the bottom of the file.)*
  26. `027_mod_create_booking_rpc.sql` *(Phase E1: enforces mentor service toggles in `enforce_booking_integrity()`, adds `idx_bookings_student_created`, and adds service-role-only `mod_create_booking` RPC with an atomic 10 bookings/hour per-student cap. Keeps direct `bookings` `INSERT` and `create_booking` active until Phase E2.)*
  27. `028_revoke_direct_booking_insert.sql` *(Phase E2: revokes direct `INSERT` and drops `"Students can create bookings"` on `public.bookings` so all booking inserts route through `create-booking` + `mod_create_booking`. **Adoption gate:** apply ONLY after Phase E2 iOS build is live with verified adoption ≥95% active sessions or zero active pre-E2 builds, Migration `027` is applied, and `create-booking` is deployed and verified; earlier builds receive `42501`. Break-glass rollback block is commented at the bottom of the file.)*
  28. `029_storage_limits_delete_and_usage.sql` *(F-15: codifies `mentor-ids` 10 MB private, `chat-attachments` 15 MB private, and `avatars` 5 MB public bucket limits/MIME allow-lists; re-asserts `lower()` owner `UPDATE` policies; adds owner + approved-admin `DELETE` policies across all 3 buckets — owners cannot delete `chat-attachments` referenced by sent `chat_messages` and rejected users require admin erasure for `mentor-ids`; adds service-role-only `public.storage_usage_by_user` view. Note: Storage API MIME allow-lists validate header-declared `Content-Type`, not magic bytes.)*
  29. `030_auto_approve_students.sql` *(Auto-approves student accounts in `handle_new_user()` and `"Users can insert own profile"`; keeps mentors `pending` and `rejected` locked; switching to `mentor` sets `pending` and switching back to `student` preserves existing status; records backfilled IDs in locked-down `public.migration_030_backfill_audit`. Break-glass rollback block is commented at the bottom of the file.)*
  30. `031_harden_edu_otp_atomic_rpcs.sql` *(F-09: adds rate-limit indexes, partial unique index `uq_edu_otp_codes_active_user_email`, and service-role-only `timing_safe_equal_hex`, `issue_edu_otp_code` (60s cooldown, 5/hr per user, 3/hr per recipient), and `consume_otp_attempt` (atomic `attempts < 5`). **Deploy order:** apply `031` BEFORE deploying updated `send-edu-otp` / `verify-edu-otp` and ensure `EDU_OTP_PEPPER` (≥16 chars) is set.)*
  31. `032_edu_otp_reject_and_atomic_verify.sql` *(F-09 R-1 fixes: blocks `profiles.status = 'rejected'` in `issue_edu_otp_code` and `consume_otp_attempt`, and updates `profiles.edu_verified`/`edu_email` atomically inside `consume_otp_attempt` with unconsume rollback on `23505`.)*
  32. `033_recovery_otp_atomic_rpcs.sql` *(R-1 F2: adds locked-down `public.recovery_otp_codes` with partial unique index `uq_recovery_otp_codes_active_email`, plus service-role-only `issue_recovery_otp_code` (60s email cooldown, 3/hr per email, 20/hr per hashed IP, pre-consumed dummy rows for unknown/rejected/banned accounts) and `consume_recovery_otp_attempt` (atomic `attempts < 5`, constant-time digest compare, rejected-account re-check). **Deploy order:** apply `031` and `033` BEFORE deploying `send-recovery-otp` / `verify-recovery-otp` and ensure `RECOVERY_OTP_PEPPER` (≥16 chars) is set.)*
  33. `034_profile_admin_verification_audit.sql` *(F-16 / B-16: adds `id_verified_by_admin`, `student_id_verified_version`, `reviewed_by`, and `reviewed_at` on `public.profiles`; adds object-version helpers and `trg_lock_verified_mentor_id_object` to lock `mentor-ids` storage writes once verified; redacts `reviewed_by` in `get_my_private_profile()` for non-admins; updates `profiles_edu_verified_requires_email_chk` to allow ID-only verified mentors. Rollback: `docs/migrations/rollbacks/034_profile_admin_verification_audit_rollback.sql`.)*
  34. `035_harden_rejected_pending_rls_and_is_approved.sql` *(F-05 / F-19: adds parameterless `public.is_approved()`, hardens `public.is_approved_group_member(uuid)` with `public.is_approved()`, scopes/gates `group_memberships` INSERT/UPDATE (including `reviewed_by IS NULL`), `bookings` UPDATE, and `kit_tasks` UPDATE/DELETE, repoints all 8 existing RLS policies to `public.is_approved()`, and revokes `EXECUTE` on `public.is_approved(uuid)` from `public, anon, authenticated`. Update project host if not the default project. Rollback: `docs/migrations/rollbacks/035_harden_rejected_pending_rls_and_is_approved_rollback.sql`.)*
  35. `036_restrict_avatars_select_policy.sql` *(F-15: replaces `"Anyone reads avatars"` `SELECT` policy on `storage.objects` with `"Users read own avatar, admins read all"` scoped `TO authenticated` for `public.is_admin()` or non-rejected owner `<lower(uid)>.jpg`. Blocks `anon`, `rejected`, and non-owner bucket listing while keeping public `GET /storage/v1/object/public/avatars/<uid>.jpg` delivery and owner `x-upsert` working. Commented break-glass rollback at bottom.)*
  36. `037_mod_create_review_and_revoke_direct_insert.sql` *(F-10: adds service-role-only `public.mod_create_review(...)` with advisory-locked Aura serialization, drops `"Students can review completed bookings once"`, and revokes direct `INSERT` on `public.mentor_reviews` from `public, anon, authenticated` so all reviews flow through `create-review` Layer 1 + Layer 2 moderation. **Deploy order:** ensure `OPENAI_API_KEY`, `MODERATION_BLOCKED_DOMAINS`, and `MODERATION_BLOCKED_TERMS` are set, deploy `create-review` and the updated iOS build, then apply `037`. Commented break-glass rollback at bottom.)*
  37. `038_account_deletion_retention_and_calendar_cleanup.sql` *(F-23 / B-17: adds `service_role`-only `account_deletion_jobs` + `account_deletion_storage_queue` with mid-deletion lockdown triggers and per-path `btdt_chat_attachment:<path>` advisory locks; adds `public.delete_user_account(uuid)` and `public.finalize_user_account_deletion(uuid)` RPCs; adds `trg_prevent_last_admin_demotion` and `trg_prevent_last_admin_delete`; adds `trg_cleanup_busy_slots_on_calendar_disconnect`, `trg_enforce_busy_slot_calendar_connected`, tightened `mentor_busy_slots` policies, and stale busy-slot cleanup; adds `service_role`-only `public.mentor_id_retention_due` (`security_invoker = true`). **Adoption gate:** ship and adopt the updated iOS build setting `calendar_connected = true` before `replaceMyBusySlots` BEFORE applying `038` in prod. **Rollback order:** undeploy `delete-account` and verify `account_deletion_jobs` is empty BEFORE dropping RPCs/tables. **Manual ops warning:** before manually deleting an `auth.users` row with an active `account_deletion_jobs` entry in Dashboard, drain its `account_deletion_storage_queue` rows via Storage API first (`ON DELETE CASCADE` clears the queue). See [`docs/DATA_INVENTORY.md`](./DATA_INVENTORY.md).)*
  38. `039_security_audit_hardening.sql` *(Post-Phase-7 security audit hardening: locks `bookings.id`/`created_at`, requires approved student target on `chat_threads` INSERT, blocks rejected users from directory reads/self-UPDATE/`mentor-ids` SELECT, grants `DELETE` on `peer_groups` to `authenticated` (admin RLS-gated), enforces `kit_tasks` student/mentor column separation, tightens `chat-attachments` to lowercase UUID folders, removes pre-match email enumeration from `consume_otp_attempt()`, blocks mid-deletion recovery OTP issuance, and erases email-keyed dummy rows in `delete_user_account()`.)*
  39. `040_disable_video_and_concierge_tiers.sql` *(F-24 Bundle 1 / 2C: flips `accept_calls`/`accept_pickup` defaults to `false`, backfills profiles, cancels active non-Async bookings, and locks `mod_create_booking()` / `enforce_booking_integrity()` to `Async Q&A` only during Beta.)*
  40. `041_mentor_id_retention_purge.sql` *(Gate #3 / F-23: adds server-managed `profiles.student_id_purged_at`, allows already-verified mentors to retain `id_verified_by_admin = true` when `student_id_url` is cleared post-purge while still requiring live ID + version on new verifications, and adds `service_role`-only `public.mentor_id_purge_log` + `public.finalize_mentor_id_retention_purge(...)` RPC for the scheduled `purge-mentor-ids` Edge Function.)*
- [ ] **NEVER run any SQL file under [`archive/`](../archive/).** Archived rollbacks (such as `archive/014_rollback.sql`) reintroduce patched security vulnerabilities if executed.

---

## 4. Verify Storage Buckets & Disable Unused Realtime
- [ ] In **Storage**, confirm the 3 buckets created by `docs/supabase_schema.sql`:
  - `avatars` — **Public**, 5 MB max (`image/jpeg`, `image/png`, `image/webp`), direct `/object/public/avatars/<uid>.jpg` delivery only (bucket listing restricted via Migration `036` to own avatar or approved admins).
  - `mentor-ids` — **Private**, 10 MB max (`image/jpeg`, `image/png`, `image/webp`, `image/heic`), owner/admin signed URLs only; writes locked post-verification (`034`); schedule >30-day post-decision purge using `public.mentor_id_retention_due` (see [`docs/DATA_INVENTORY.md`](./DATA_INVENTORY.md)).
  - `chat-attachments` — **Private**, 15 MB max (`image/jpeg`, `image/png`, `image/webp`, `image/heic`, `application/pdf`), thread-participant/admin signed URLs only.
- [ ] **Verify Unused Realtime Is Disabled** (per [`docs/PRODUCT_TRUTH.md`](./PRODUCT_TRUTH.md) Option `4A`, Beta uses adaptive REST polling and zero WebSocket Realtime):
  ```sql
  SELECT schemaname, tablename
  FROM pg_publication_tables
  WHERE pubname = 'supabase_realtime';
  ```
  Confirm `chat_messages`, `peer_group_messages`, and `bookings` are **NOT** published in `supabase_realtime` (if present, remove them under **Database → Replication**).

---

## 5. Deploy Edge Functions & Configure Secrets
- [ ] Configure all required Edge Function secrets (`supabase secrets set ...`) **before** deploying functions that fail closed on missing secrets:
  - `SUPABASE_URL` *(auto-injected by Supabase)*
  - `SUPABASE_ANON_KEY` *(auto-injected by Supabase; used by `verify-recovery-otp` to exchange server-minted recovery `token_hash`)*
  - `SUPABASE_SERVICE_ROLE_KEY` *(auto-injected by Supabase)*
  - `RESEND_API_KEY` *(**required** by `send-edu-otp` and `send-recovery-otp`)*
  - `EDU_OTP_FROM_EMAIL` *(**required** verified Resend sender address for `send-edu-otp`; fallback sender for `send-recovery-otp`)*
  - `EDU_OTP_PEPPER` *(**required**, ≥16 chars, high-entropy secret for `_shared/edu-otp.ts` HMAC-SHA256 hashing; missing or `<16` chars fails closed with HTTP `500` in both `send-edu-otp` and `verify-edu-otp`)*
  - `RECOVERY_OTP_PEPPER` *(**required**, ≥16 chars, high-entropy secret dedicated to `send-recovery-otp` and `verify-recovery-otp` OTP + caller-IP HMAC-SHA256 hashing; domain-separated from `EDU_OTP_PEPPER`; missing or `<16` chars fails closed with HTTP `500`)*
  - `RECOVERY_OTP_FROM_EMAIL` *(optional verified Resend sender address for `send-recovery-otp`; falls back to `EDU_OTP_FROM_EMAIL` if unset)*
  - `MODERATION_BLOCKED_DOMAINS` *(comma-separated domain deny-list for `send-chat-message`, `create-booking`, and `create-review`; **required for prod** to block off-platform handles/links such as `t.me`, `wa.me`, `instagram.com` beyond OpenRedaction defaults)*
  - `MODERATION_BLOCKED_TERMS` *(comma-separated term deny-list for `send-chat-message`, `create-booking`, and `create-review`; **recommended for prod** to cover off-platform providers like `whatsapp`/`telegram` — including spaced/delimited forms — and non-English profanity beyond English-only `obscenity` defaults)*
  - `OPENAI_API_KEY` *(**required** for Layer 2 `omni-moderation-latest` safety moderation on chat text, chat image attachments via 60s signed URLs, booking text, and mentor review comments in `send-chat-message`, `create-booking`, and `create-review`. **Strict deploy order:** set `OPENAI_API_KEY` BEFORE deploying these functions — missing key, timeout >3s, 429, or 5xx fails closed with `503 moderation_unavailable` platform-wide. **Rollback:** redeploy prior function versions if Layer 2 must be bypassed during an OpenAI outage; no DB migration required, though Layer 2 safety coverage is paused. **Data flow:** Layer-1-clean text and 60s signed `chat-attachments` image URLs are sent to OpenAI; disclose OpenAI as a moderation sub-processor in Privacy Policy `F-23`.)*
  - `MENTOR_ID_PURGE_SECRET` *(**required**, ≥32 chars, high-entropy shared secret dedicated to `purge-mentor-ids`; missing or `<32` chars fails closed with HTTP `500`. Store the identical secret in Supabase Vault for `pg_cron` + `pg_net` instead of storing `SUPABASE_SERVICE_ROLE_KEY` in Vault.)*
- [ ] Deploy all **9 Edge Functions** from [`supabase/functions/`](../supabase/functions/) (dependencies are pinned in [`supabase/functions/deno.json`](../supabase/functions/deno.json) + [`supabase/functions/deno.lock`](../supabase/functions/deno.lock), and `verify_jwt` + `import_map` are declared per function in [`supabase/config.jsonc`](../supabase/config.jsonc): `verify_jwt = true` on `send-edu-otp`, `verify-edu-otp`, `send-chat-message`, `create-booking`, `create-review`, `delete-account`; `verify_jwt = false` on unauthenticated `send-recovery-otp`, `verify-recovery-otp`, and secret-authenticated `purge-mentor-ids`):
  ```bash
  supabase functions deploy send-edu-otp          # requires Migration 031 + 032, EDU_OTP_PEPPER, RESEND_API_KEY
  supabase functions deploy verify-edu-otp        # requires Migration 031 + 032, EDU_OTP_PEPPER
  supabase functions deploy send-recovery-otp --no-verify-jwt    # requires Migration 031 + 033, RECOVERY_OTP_PEPPER, RESEND_API_KEY
  supabase functions deploy verify-recovery-otp --no-verify-jwt  # requires Migration 031 + 033, RECOVERY_OTP_PEPPER
  supabase functions deploy send-chat-message     # requires Migration 025, OPENAI_API_KEY, MODERATION_BLOCKED_*
  supabase functions deploy create-booking        # requires Migration 027, OPENAI_API_KEY, MODERATION_BLOCKED_*
  supabase functions deploy create-review         # requires Migration 037, OPENAI_API_KEY, MODERATION_BLOCKED_*
  supabase functions deploy delete-account        # requires Migration 038 (enforces 10-min recent-reauth AMR check)
  supabase functions deploy purge-mentor-ids --no-verify-jwt     # requires Migration 038 + 041, MENTOR_ID_PURGE_SECRET
  ```
- [ ] **Schedule Daily >30-Day Mentor ID Purge (`pg_cron` + `pg_net` + Supabase Vault):**
  1. Enable extensions `pg_cron` and `pg_net` in **Database → Extensions** (and ensure `supabase_vault` is enabled).
  2. Set `MENTOR_ID_PURGE_SECRET` via `supabase secrets set MENTOR_ID_PURGE_SECRET="$(openssl rand -hex 32)"` and deploy `purge-mentor-ids --no-verify-jwt` (after applying Migration `041` and shipping the updated iOS build).
  3. Store the project URL and purge secret in Vault and schedule a daily run (`03:15 UTC`) in the Supabase SQL Editor:
     ```sql
     select vault.create_secret('https://<PROJECT_REF>.supabase.co', 'btdt_project_url');
     select vault.create_secret('<IDENTICAL_MENTOR_ID_PURGE_SECRET>', 'btdt_mentor_id_purge_secret');

     select cron.schedule(
       'btdt-purge-mentor-ids-daily',
       '15 3 * * *',
       $$
       select net.http_post(
         url := (select decrypted_secret from vault.decrypted_secrets where name = 'btdt_project_url')
                || '/functions/v1/purge-mentor-ids',
         headers := jsonb_build_object(
           'Content-Type', 'application/json',
           'Authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'btdt_mentor_id_purge_secret')
         ),
         body := jsonb_build_object('limit', 50, 'dry_run', false)
       );
       $$
     );
     ```
  4. Verify with a dry run first (`'dry_run', true`) and confirm audit rows appear in `public.mentor_id_purge_log` (`service_role` only).
- [ ] **Recovery OTP Cutover & Rollback (R-1 F2 / F4 / F8):**
  1. Apply Migrations `031` and `033`, set `RECOVERY_OTP_PEPPER` (≥16 chars) and optional `RECOVERY_OTP_FROM_EMAIL`, then deploy `send-recovery-otp --no-verify-jwt` and `verify-recovery-otp --no-verify-jwt`.
  2. **Staging B-test before prod:** verify (a) 6th failed attempt on `verify-recovery-otp` is locked out even with the right code, (b) unknown vs registered email responses/timings are indistinguishable, (c) spoofed `x-real-ip`/`x-forwarded-for` headers are overwritten by the Supabase gateway, and (d) direct `POST /auth/v1/recover` sends the non-token template without disclosing any 6-digit OTP.
  3. **Immediate force-upgrade & template cutover:** ship the iOS build calling `send-recovery-otp` / `verify-recovery-otp` with force-upgrade and paste [`docs/email-templates/reset-password.html`](./email-templates/reset-password.html) into **Authentication → Email Templates → Reset Password** immediately at cutover so GoTrue cannot email uncapped 6-digit `{{ .Token }}` OTPs.
  4. **Rollback:** do **not** drop `public.recovery_otp_codes` or undeploy `send-recovery-otp` / `verify-recovery-otp` while iOS builds calling them are live, and do **not** restore `{{ .Token }}` to the Reset Password template (reopens 6-digit OTP brute-force). Roll back only by redeploying the prior Edge Function revision while keeping the non-token template in place.

---

## 6. Verification Tests, CI & Seed Data Warning (Local / Staging Only)
- [ ] **Automated Local CI & `B-01..B-18` Verification (Local Ephemeral Stack Only — NEVER Production):**
  - Prerequisites: Docker (Docker Desktop / OrbStack / Colima), `supabase` CLI (`v3.7.0+`), `deno` (`v2.9+`), `psql`, `curl`, `jq`, and (optional) `gitleaks`.
  - Run static SQL/config lint & frozen Edge Function checks (no Docker required):
    ```bash
    ./supabase/tests/lint_sql.sh
    deno check --config=supabase/functions/deno.json --frozen supabase/functions/*/*.ts
    deno test --config=supabase/functions/deno.json --frozen --allow-env supabase/functions/
    ```
  - Run the ephemeral DB reset + full `B-01..B-18` negative/concurrency/Auth suite + intentional-break red-proof (`run_b_matrix.sh` refuses any non-localhost `DATABASE_URL`):
    ```bash
    supabase start -x studio,mailpit,logflare,vector,imgproxy
    ./supabase/tests/run_b_matrix.sh --bootstrap --red-proof
    supabase stop --no-backup
    ```
  - Run generic unsigned iOS compilation check (macOS / Xcode):
    ```bash
    xcodebuild -project BTDT.xcodeproj -scheme BTDT -configuration Release \
      -destination 'generic/platform=iOS' \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" build
    ```
  - GitHub Actions CI ([`.github/workflows/ci.yml`](../.github/workflows/ci.yml), all actions pinned by commit SHA) runs `gitleaks`, SQL/config lint, frozen Deno tests, ephemeral `supabase db reset` + `B-01..B-18` + red-proof, and generic `xcodebuild` on every pull request and push to `main`.
- [ ] Run the SQL verification suite on **local or staging only** (never production):
  - [`docs/ci/assert_trigger_guards.sql`](./ci/assert_trigger_guards.sql)
  - [`supabase/tests/b_matrix_ci.sql`](../supabase/tests/b_matrix_ci.sql)
  - [`supabase/tests/014_checks_and_tests.sql`](../supabase/tests/014_checks_and_tests.sql)
  - [`supabase/tests/024_safechat_corpus_test.sql`](../supabase/tests/024_safechat_corpus_test.sql)
  - **Phase-gated chat test:** [`supabase/tests/025_mod_insert_chat_message_test.sql`](../supabase/tests/025_mod_insert_chat_message_test.sql) *(pre-`026` only)* **or** [`supabase/tests/026_revoke_direct_chat_insert_test.sql`](../supabase/tests/026_revoke_direct_chat_insert_test.sql) *(post-`026`)*
  - **Phase-gated booking test:** [`supabase/tests/027_mod_create_booking_test.sql`](../supabase/tests/027_mod_create_booking_test.sql) *(pre-`028` only)* **or** [`supabase/tests/028_revoke_direct_booking_insert_test.sql`](../supabase/tests/028_revoke_direct_booking_insert_test.sql) *(post-`028`)*
  - [`supabase/tests/029_storage_limits_delete_and_usage_test.sql`](../supabase/tests/029_storage_limits_delete_and_usage_test.sql)
  - [`supabase/tests/031_edu_otp_atomic_test.sql`](../supabase/tests/031_edu_otp_atomic_test.sql)
  - [`supabase/tests/034_mentor_verification_gate_test.sql`](../supabase/tests/034_mentor_verification_gate_test.sql)
  - [`supabase/tests/035_rejected_pending_rls_and_oracle_test.sql`](../supabase/tests/035_rejected_pending_rls_and_oracle_test.sql)
  - [`supabase/tests/036_restrict_avatars_select_policy_test.sql`](../supabase/tests/036_restrict_avatars_select_policy_test.sql)
  - [`supabase/tests/037_mod_create_review_and_revoke_direct_insert_test.sql`](../supabase/tests/037_mod_create_review_and_revoke_direct_insert_test.sql)
  - [`supabase/tests/038_account_deletion_test.sql`](../supabase/tests/038_account_deletion_test.sql) *(plus end-to-end staging **B-17** delete → storage/profile/auth check → clean re-register)*
  - [`supabase/tests/039_security_audit_hardening_test.sql`](../supabase/tests/039_security_audit_hardening_test.sql)
  - [`supabase/tests/040_disable_video_and_concierge_tiers_test.sql`](../supabase/tests/040_disable_video_and_concierge_tiers_test.sql)
- [ ] **SafeChat Content Moderation & Residual Risk:** All chat (`026`), booking (`028`), and review (`037`) writes route through Edge Function proxies enforcing Layer 1 (OpenRedaction + Obscenity + `MODERATION_BLOCKED_*`) and fail-closed Layer 2 (`omni-moderation-latest`). **Accepted residual risk:** chat image attachments are scanned for safety harms via OpenAI `omni-moderation-latest` (not OCR for phone numbers/handles inside screenshots), while **PDF content** remains unscanned (text, `pdf_name`, and storage basenames only); user reports are handled via `public.chat_reports` and `public.peer_group_message_reports`.
- [ ] **NEVER run [`docs/seed_test_data.sql`](./seed_test_data.sql) (or any local `supabase/seed.local.sql`) against production.** It is guarded against prod-named databases, requires an explicit per-transaction opt-in (`SET LOCAL app.allow_local_seed = 'I_UNDERSTAND_LOCAL_ONLY';`), generates a one-time random password via `gen_random_uuid()` printed in `RAISE NOTICE`, and must be used on local or disposable staging databases only. Keep custom local overrides in gitignored `supabase/seed.local.sql`.

---

## 7. Backup, PITR & Restore Runbook
- [ ] **Pre-Launch Backup Configuration (Supabase Dashboard → Database → Backups):**
  - Confirm **Daily Backups** are active (included on Pro) and enable **Point-in-Time Recovery (PITR)** before public launch so recovery granularity is seconds rather than 24 hours.
  - Record the backup retention window and project region in your ops log alongside [`docs/DATA_INVENTORY.md`](./DATA_INVENTORY.md).
- [ ] **Pre-Migration Gate:** Before applying any forward migration in production, verify the latest backup timestamp (or trigger a manual logical `pg_dump` snapshot for staging/pre-cutover checkpoints) and confirm zero active `account_deletion_jobs` rows if altering deletion/storage paths.
- [ ] **Mandatory Staging Restore Drill (Run At Least Once Pre-Launch & Quarterly):**
  1. Restore a production backup (or PITR target timestamp) into a **separate disposable staging project** — never overwrite production in place without verifying the snapshot first.
  2. Run [`docs/ci/assert_trigger_guards.sql`](./ci/assert_trigger_guards.sql) and verify row counts on `profiles`, `bookings`, `chat_messages`, and `mentor_reviews`, plus confirm `pg_publication_tables` excludes unused Realtime tables (§4).
  3. Confirm Storage bucket policies (`avatars`, `mentor-ids`, `chat-attachments`) and Edge Function secrets exist in the restored environment (note: **Postgres backups do NOT back up Storage object binaries or Edge Function secrets** — keep object lifecycle rules and secret inventory in your password manager).
  4. **Post-restore privacy check (Migration `038`):** If restoring a production database to an earlier point in time after a user completed GDPR account deletion, re-verify any deleted accounts against your deletion log so erased users are not silently resurrected; also verify `account_deletion_storage_queue` is empty or drained via Storage API.
- [ ] **Production Emergency Restore Order:**
  1. Freeze writes / pause affected Edge Functions if corruption or an unauthorized schema change is ongoing.
  2. Restore via **Supabase Dashboard → Database → Backups (PITR)** to the exact timestamp immediately preceding the incident.
  3. Re-verify trigger guards (`docs/ci/assert_trigger_guards.sql`), Edge Function revisions, and Auth Dashboard settings (confirm non-token `reset-password.html` is intact).
  4. If credentials or `service_role` keys were exposed during the incident, execute the rotation runbook in [`docs/SECURITY.md`](./SECURITY.md#3-key-rotation--incident-runbook) **before** re-enabling traffic.
