# BTDT Server Setup Checklist (Supabase)

Single end-to-end setup and upgrade checklist for **BTDT iOS** and **BTDT Web**.

---

## 1. Create Supabase Project & Configure Auth
- [ ] Create a Supabase project (choose the region closest to users and a strong DB password).
- [ ] In **Project Settings → API**, copy `SUPABASE_URL` and the publishable `SUPABASE_ANON_KEY`.
  - **iOS:** configure `SUPABASE_URL` / `SUPABASE_ANON_KEY` in `BTDT/SupabaseService.swift` (never commit `service_role` keys).
  - **Web:** configure `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY` in `.env`.
- [ ] In **Authentication → Providers / URL Configuration**:
  - Enable **Email** and **Google** (add redirect URL `btdt://auth-callback`).
  - Enable **Apple** if using Sign in with Apple on physical devices.
- [ ] In **Authentication → Sessions / JWT Settings** (required for server-side token revocation):
  - **Refresh Token Rotation:** **ON** (prevents replay of rotated refresh tokens; keep **Reuse Interval** at `10` seconds or lower).
  - **JWT Expiry Limit:** `3600` seconds (1 hour) or shorter so revoked access tokens expire quickly.
  - **Time-box user sessions / Inactivity timeout:** set maximum session/refresh token lifetimes (e.g., 30 days max, 7 days idle) to bound unrevoked device sessions. Note: iOS `signOut()` sends best-effort `POST /auth/v1/logout?scope=global` before clearing Keychain tokens so all refresh tokens for the user are revoked server-side.
- [ ] In **Authentication → Providers → Email** and **Authentication → Attack Protection** (server-side password, confirmation & OTP boundary for **B-14**):
  - **Confirm email:** **ON** (required so unverified email signups cannot receive an immediate session; note: email confirmation proves inbox control, not disposable-domain blocking).
  - **Minimum password length:** `10` characters preferred (`8` character floor to match `AuthView.swift` UX; if left at Supabase's default `6` with no complexity requirements, direct API signups with 6-char weak passwords remain an accepted residual risk for **B-14**).
  - **Password requirements:** require **lowercase**, **uppercase**, and **digits** (`a-z`, `A-Z`, `0-9`; symbols optional).
  - **Leaked password protection (HaveIBeenPwned):** **ON** (rejects breached passwords on sign-up and password reset).
  - **Email OTP expiry:** set **Email OTP expiry** to `600` seconds (10 minutes) or shorter. **Do NOT enable Supabase Auth CAPTCHA** until the iOS client sends `gotrue_meta_security.captcha_token` (enabling it without client support breaks iOS login/signup/recover, and `/auth/v1/verify` is not CAPTCHA-checked). To eliminate distributed 6-digit recovery OTP guessing, track a follow-up to move recovery to a high-entropy link or add a server-side per-account attempt cap.
  - **Unknown-email reset indistinguishability:** keep default non-enumerating recovery behavior on `/auth/v1/recover` so unknown-email reset requests are indistinguishable from registered emails (the iOS client maps auth errors generically and never displays raw server bodies).

## 2. Canonical Schema Install (Fresh Project)
- [ ] Open **SQL Editor → New Query** and load [`docs/supabase_schema.sql`](./supabase_schema.sql).
- [ ] **Required before running:** replace **ALL** occurrences of `REPLACE_ME_PROJECT_REF` across [`docs/supabase_schema.sql`](./supabase_schema.sql) (CHECK constraints, profile media RPCs, chat attachment trigger, and storage policies) with your Supabase project reference (the `<ref>` in `https://<ref>.supabase.co`), and confirm zero occurrences remain.
- [ ] Run [`docs/supabase_schema.sql`](./supabase_schema.sql) — creates all tables (including `chat_reports`, `peer_group_messages`, `peer_group_message_reports`, `mentor_reviews`, `mentor_busy_slots`, `edu_otp_codes`), triggers, RLS policies, grants, and storage buckets idempotently. Re-running it is safe and preserves `012`–`030` hardening (**do not** re-run it while `030` is rolled back, as it includes `030` student auto-approval).

## 3. Incremental Migration Apply Order (Existing Deployments)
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
  21. `022_harden_chat_attachments_validation_and_rls.sql`
  22. `023_lock_down_profile_columns_and_media_rpcs.sql`
  23. `024_safechat_triggers_and_chat_reports.sql`
  24. `025_mod_insert_chat_message_rpc.sql` *(Phase B: adds service-role-only `mod_insert_chat_message` RPC; keeps direct `INSERT` policies active until Phase D / Migration `026`)*
  25. `026_revoke_direct_chat_insert.sql` *(Phase D: revokes direct `INSERT` and drops direct `INSERT` RLS policies on `chat_messages` and `peer_group_messages`. **Pre-requisite & adoption gate:** apply ONLY after Phase C iOS build is live with verified adoption — e.g. ≥95% active sessions on Phase C or zero active pre-Phase-C builds — Migration `025` is applied, and the `send-chat-message` Edge Function is deployed and verified; earlier builds posting directly to PostgREST will receive `42501` permission denied. See commented emergency rollback block at the bottom of `026_revoke_direct_chat_insert.sql` for break-glass recovery.)*
  26. `027_mod_create_booking_rpc.sql` *(Phase E1: enforces mentor `accept_async`/`accept_calls`/`accept_pickup` toggles centrally in `enforce_booking_integrity()`, adds `idx_bookings_student_created`, and adds service-role-only `mod_create_booking` RPC with an atomic 10 bookings/hour per-student cap for `create-booking`. Keeps direct `bookings` `INSERT` and `create_booking` active until Phase E2. **Phase E2 adoption gate & rollback:** do NOT revoke direct `bookings` `INSERT` / `create_booking` until the Phase E2 iOS build calling `create-booking` is live with verified adoption ≥95% active sessions or zero active pre-E2 builds, Migration `027` is applied, and `create-booking` is deployed and verified; Phase E1 rollback is non-destructive — drop `public.mod_create_booking(...)` and undeploy `create-booking` while leaving the central toggle guard intact.)*
  27. `028_revoke_direct_booking_insert.sql` *(Phase E2: revokes direct `INSERT` and drops the `"Students can create bookings"` `INSERT` RLS policy on `public.bookings`, closing direct PostgREST and `authenticated` `create_booking` bypasses so all booking inserts route through `create-booking` + `mod_create_booking`. **Pre-requisite & adoption gate:** apply ONLY after the Phase E2 iOS build calling `create-booking` is live with verified adoption — e.g. ≥95% active sessions on Phase E2 or zero active pre-E2 builds — Migration `027` is applied, and the `create-booking` Edge Function is deployed and verified; earlier builds posting directly to PostgREST or calling `create_booking` will receive `42501` permission denied. Preserves `SELECT`/`UPDATE` policies & grants, `create_booking`/`mod_create_booking` `EXECUTE` grants, and `trg_enforce_booking_integrity`. See commented emergency rollback block at the bottom of `028_revoke_direct_booking_insert.sql` for break-glass recovery.)*
  28. `029_storage_limits_delete_and_usage.sql` *(F-15: codifies `mentor-ids` 10 MB private, `chat-attachments` 15 MB private, and `avatars` 5 MB public bucket limits/MIME allow-lists; re-asserts `lower()` owner `UPDATE` `USING`/`WITH CHECK` policies; adds owner + approved-admin `DELETE` policies across all 3 buckets — owners cannot delete `chat-attachments` referenced by sent `chat_messages` so reported evidence is preserved, and rejected users require admin erasure for `mentor-ids` PII; adds service-role-only `public.storage_usage_by_user` monitoring view. Note: Storage API MIME allow-lists validate header-declared `Content-Type`, not magic bytes.)*
  29. `030_auto_approve_students.sql` *(Auto-approves student accounts in `handle_new_user()` and `"Users can insert own profile"` RLS policy; keeps mentor accounts gated at `status = 'pending'` and `rejected` accounts locked; switching to `mentor` sets `pending` and switching back to `student` preserves existing status so pending accounts cannot self-approve; atomically updates `role = 'student' AND status = 'pending'` rows and records only actually updated IDs in locked-down `public.migration_030_backfill_audit`, with a commented break-glass rollback block at the bottom of the file.)*
  30. `031_harden_edu_otp_atomic_rpcs.sql` *(F-09: adds rate-limit indexes, partial unique index `uq_edu_otp_codes_active_user_email` enforcing 1 active code per `(user_id, edu_email)`, and service-role-only `timing_safe_equal_hex`, `issue_edu_otp_code` (advisory-locked 60s cooldown, 5/hr per user, 3/hr per recipient `edu_email`), and `consume_otp_attempt` (uniqueness pre-check + single atomic `UPDATE ... WHERE attempts < 5 AND consumed_at IS NULL AND expires_at > now() RETURNING`). **Deploy order:** apply `031` BEFORE deploying updated `send-edu-otp` / `verify-edu-otp` functions and ensure `EDU_OTP_PEPPER` (≥16 chars) is set.)*
  31. `032_edu_otp_reject_and_atomic_verify.sql` *(F-09 R-1 fixes: blocks `profiles.status = 'rejected'` in both `issue_edu_otp_code` and `consume_otp_attempt`, and updates `profiles.edu_verified`/`edu_email` atomically inside `consume_otp_attempt` with unconsume rollback on `23505`.)*
  32. `033_recovery_otp_atomic_rpcs.sql` *(R-1 F2: adds locked-down `public.recovery_otp_codes` with partial unique index `uq_recovery_otp_codes_active_email` enforcing 1 active code per email, plus service-role-only `issue_recovery_otp_code` (advisory-locked 60s email cooldown, 3/hr per email, 20/hr per hashed IP, pre-consumed dummy rows for unknown/rejected/banned accounts so rate limits stay indistinguishable) and `consume_recovery_otp_attempt` (single atomic `UPDATE ... WHERE attempts < 5 AND consumed_at IS NULL AND expires_at > now() RETURNING` with constant-time digest compare and rejected-account re-check). **Deploy order:** apply `031` and `033` BEFORE deploying `send-recovery-otp` / `verify-recovery-otp` and ensure `RECOVERY_OTP_PEPPER` (≥16 chars) is set.)*
- [ ] **NEVER run any SQL file under [`archive/`](../archive/).** Archived rollbacks (such as `archive/014_rollback.sql`) reintroduce patched security vulnerabilities if executed.

## 4. Verify Storage Buckets & Realtime
- [ ] In **Storage**, confirm the 3 buckets created by `docs/supabase_schema.sql`:
  - `avatars` — **Public**, 5 MB max (`image/jpeg`, `image/png`, `image/webp`)
  - `mentor-ids` — **Private**, 10 MB max (`image/jpeg`, `image/png`, `image/webp`, `image/heic`), owner/admin signed URLs only
  - `chat-attachments` — **Private**, 15 MB max (`image/jpeg`, `image/png`, `image/webp`, `image/heic`, `application/pdf`), thread-participant/admin signed URLs only
- [ ] In **Database → Replication**, enable **Realtime** on `chat_messages` and `bookings`.

## 5. Deploy Edge Functions & Secrets
- [ ] Deploy the Edge Functions from [`supabase/functions/`](../supabase/functions/):
  ```bash
  supabase functions deploy send-edu-otp
  supabase functions deploy verify-edu-otp
  supabase functions deploy send-recovery-otp --no-verify-jwt
  supabase functions deploy verify-recovery-otp --no-verify-jwt
  supabase functions deploy send-chat-message   # Phase A SafeChat write-proxy (staging first; requires Migration 025)
  supabase functions deploy create-booking      # Phase E1 moderated booking write-proxy (staging first; requires Migration 027)
  ```
- [ ] Configure Edge Function secrets (`supabase secrets set ...`):
  - `SUPABASE_URL` *(auto-injected by Supabase)*
  - `SUPABASE_ANON_KEY` *(auto-injected by Supabase; used by `verify-recovery-otp` to exchange server-minted recovery `token_hash`)*
  - `SUPABASE_SERVICE_ROLE_KEY` *(auto-injected by Supabase)*
  - `RESEND_API_KEY` *(required by `send-edu-otp` and `send-recovery-otp`)*
  - `EDU_OTP_FROM_EMAIL` *(verified Resend sender address for `send-edu-otp`; also fallback sender for `send-recovery-otp`)*
  - `EDU_OTP_PEPPER` *(**required**, ≥16 chars, high-entropy server secret used by `_shared/edu-otp.ts` to hash OTP codes; missing or `<16` char values fail closed with HTTP `500` in both `send-edu-otp` and `verify-edu-otp`. Set before deploying these functions; rotate invalidates in-flight 10-min codes only.)*
  - `RECOVERY_OTP_PEPPER` *(**required**, ≥16 chars, high-entropy server secret dedicated to `send-recovery-otp` and `verify-recovery-otp` HMAC-SHA256 hashing of OTP codes and caller IP hashes; domain-separated from `EDU_OTP_PEPPER`; missing or `<16` char values fail closed with HTTP `500`. Set BEFORE deploying `send-recovery-otp` and `verify-recovery-otp`.)*
  - `RECOVERY_OTP_FROM_EMAIL` *(optional verified Resend sender address for `send-recovery-otp`; falls back to `EDU_OTP_FROM_EMAIL` if unset)*
- [ ] **Dashboard Auth Hardening, Cutover & Rollback (R-1 F2 / F4 / F8):**
  1. Apply Migration `031` (if not already applied) and Migration `033`, set `RECOVERY_OTP_PEPPER` (≥16 chars) and optional `RECOVERY_OTP_FROM_EMAIL`, then deploy `send-recovery-otp --no-verify-jwt` and `verify-recovery-otp --no-verify-jwt`.
  2. **Staging B-test before prod:** Verify (a) 6th failed attempt on `verify-recovery-otp` is locked out even with the right code, (b) unknown vs registered email responses/timings are indistinguishable, (c) spoofed `x-real-ip`/`x-forwarded-for` headers are overwritten by the Supabase gateway, and (d) direct `POST /auth/v1/recover` sends the non-token template below without disclosing any 6-digit OTP.
  3. **Immediate force-upgrade & template cutover:** Ship the new iOS build calling `send-recovery-otp` / `verify-recovery-otp` with force-upgrade (do **not** rely on passive organic adoption as a security boundary, because a direct-API attacker can still call `/auth/v1/recover` until the template changes), and paste the non-token [`docs/email-templates/reset-password.html`](./email-templates/reset-password.html) into **Authentication → Email Templates → Reset Password** immediately at cutover so GoTrue cannot email uncapped 6-digit `{{ .Token }}` OTPs (`admin.auth.admin.generateLink` remains functional for `verify-recovery-otp`'s server-side 256-bit `token_hash` exchange).
  4. **Rollback note (`033` + template):** Do **not** drop `public.recovery_otp_codes` or undeploy `send-recovery-otp` / `verify-recovery-otp` while iOS builds calling them are live (doing so returns 404/500 on password reset), and do **not** restore `{{ .Token }}` to the Dashboard Reset Password template during a rollback (doing so reopens native 6-digit OTP brute-force). Roll back only by redeploying the prior Edge Function revision while keeping the non-token template in place.
  - `MODERATION_BLOCKED_DOMAINS` *(comma-separated domain deny-list for `send-chat-message` and `create-booking`; **required for prod** to block off-platform handles/links such as `t.me`, `wa.me`, `instagram.com` beyond OpenRedaction defaults)*
  - `MODERATION_BLOCKED_TERMS` *(comma-separated term deny-list for `send-chat-message` and `create-booking`; **recommended for prod** to cover non-English profanity/terms beyond English-only `obscenity` defaults)*
  - `OPENAI_API_KEY` *(**required** for Layer 2 `omni-moderation-latest` safety moderation on chat text, chat image attachments via 60s signed URLs, and booking text in `send-chat-message` and `create-booking`. **Strict deploy order:** set `OPENAI_API_KEY` BEFORE deploying these updated functions — missing key, timeout >3s, 429, or 5xx fails closed with `503 moderation_unavailable` platform-wide. **Rollback:** redeploy prior function versions if Layer 2 must be bypassed during an OpenAI outage — no DB migration required, though Layer 2 safety coverage is paused. **Data flow:** Layer-1-clean text and 60s signed `chat-attachments` image URLs are sent to OpenAI; disclose OpenAI as a moderation sub-processor in Privacy Policy `F-23`.)*

## 6. Verification & Seed Data Warning (Local / Staging Only)
- [ ] Run [`docs/ci/assert_trigger_guards.sql`](./ci/assert_trigger_guards.sql), [`supabase/tests/014_checks_and_tests.sql`](../supabase/tests/014_checks_and_tests.sql), [`supabase/tests/024_safechat_corpus_test.sql`](../supabase/tests/024_safechat_corpus_test.sql), [`supabase/tests/029_storage_limits_delete_and_usage_test.sql`](../supabase/tests/029_storage_limits_delete_and_usage_test.sql), and — **phase-gated in CI** — either [`supabase/tests/025_mod_insert_chat_message_test.sql`](../supabase/tests/025_mod_insert_chat_message_test.sql) *(pre-026 only: its final Phase B direct-insert check intentionally fails once `026` is applied)* **or** [`supabase/tests/026_revoke_direct_chat_insert_test.sql`](../supabase/tests/026_revoke_direct_chat_insert_test.sql) *(post-026)*, plus either [`supabase/tests/027_mod_create_booking_test.sql`](../supabase/tests/027_mod_create_booking_test.sql) *(pre-028 only: its Phase E1 direct-insert checks intentionally fail once `028` is applied)* **or** [`supabase/tests/028_revoke_direct_booking_insert_test.sql`](../supabase/tests/028_revoke_direct_booking_insert_test.sql) *(post-028)* on **local/staging only** to verify trigger definitions, `EXECUTE` ACLs, `chat_reports` RLS, booking length checks, `mod_create_booking` ACL/overlap/self-booking guards, storage limits/DELETE RLS/usage view ACLs, and negative security tests (**B-01** / **B-02** / **B-08** / **B-23** / **B-24** / **B-25**).
- [ ] **SafeChat Content Moderation & Rollout Status:** Migration `024_safechat_triggers_and_chat_reports.sql` ships `public.chat_reports` and booking text length limits; Phase A (`send-chat-message` Edge Function) and Phase B (`025_mod_insert_chat_message_rpc.sql`, enforcing atomic per-kind 20 DM/min + 20 group/min limits) add server-side PII/profanity moderation and atomic service-role persistence; Phase C migrates iOS sends to `send-chat-message`; Phase D (`026_revoke_direct_chat_insert.sql`) revokes direct `INSERT` and drops direct `INSERT` RLS policies on `chat_messages` and `peer_group_messages`, closing the PostgREST bypass so all chat writes flow through `send-chat-message` + `mod_insert_chat_message`. **Strict rollout order & adoption gate:** Phase C iOS build (verified adoption ≥95% active sessions or zero active pre-Phase-C builds) + Migration `025` + `send-chat-message` Edge Function MUST be live and verified BEFORE applying Migration `026`. **Break-glass rollback:** if Phase D must be rolled back during an outage, run the commented rollback block at the bottom of `026_revoke_direct_chat_insert.sql` (re-grants `authenticated` `INSERT` and restores the Migration 019 policies; reopens unmoderated direct REST until `026` is re-applied); if rolling back Phase B before Phase C/D ships, only drop `public.mod_insert_chat_message(...)` (keep `chat_reports` intact to avoid losing user report data). **Accepted residual risk:** image attachments are now scanned for safety harms via OpenAI `omni-moderation-latest` (not OCR for phone numbers/handles inside screenshots), while **PDF content** remains unscanned (text, `pdf_name`, and storage basenames only); user reports are handled via `public.chat_reports` and `public.peer_group_message_reports`.
- [ ] **NEVER run [`docs/seed_test_data.sql`](./seed_test_data.sql) (or any local `supabase/seed.local.sql`) against production.** It is guarded against prod-named databases and requires an explicit per-transaction opt-in (`SET LOCAL app.allow_local_seed = 'I_UNDERSTAND_LOCAL_ONLY';`), generates a one-time random password via `gen_random_uuid()` printed in `RAISE NOTICE`, and must be used on local or disposable staging databases only. Keep any custom local seed overrides in gitignored `supabase/seed.local.sql`.
