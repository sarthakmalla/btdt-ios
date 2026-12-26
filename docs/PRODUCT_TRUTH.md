# BTDT iOS — Product Truth & Claims-Sweep Decision Doc

**Status:** Revised after R-1 Adversarial Review #2 (resolves A1–A5, B1–B9, C1–C5, D1–D3, E1–E2, F1–F7, G) — Ready for R-1 Re-Review & Founder Sign-Off  
**Scope:** Launch & post-launch architecture decisions for **Payments**, **Video & Airport Concierge**, **Notifications**, and **Realtime**, plus exact claims-sweep copy for `README.md`, docs, iOS UI (`BTDT/*.swift` + `BTDT/Localizable.xcstrings`), App Store Connect metadata, Privacy Nutrition Labels, and App Review verification script.  
**Hard Constraints:** Server is the trust boundary · Never run SQL against prod/seed/rollbacks · Unique sequential migration numbers allocated strictly at implementation time (currently next available: `039+`), always mirrored into `docs/supabase_schema.sql` and `docs/SERVER_SETUP.md` · Do not edit Swift/SQL/Edge Functions/`README.md` until signed off.

---

## Executive Summary & Recommended Launch Bundles

Today, the codebase enforces **Free Beta** (`price_eur = 0`), has **no video room / screen-share or Airport Concierge fulfilment workflow**, has **no APNs or transactional booking/chat emails**, and uses **adaptive REST polling** (zero WebSocket Realtime code). Live Supabase DB state, `supabase_realtime` publications, `MODERATION_BLOCKED_DOMAINS`, Resend SPF/DKIM/DMARC sender records, and Supabase region/rate-limit tier are **UNVERIFIED** (`docs/PROJECT_STATUS.md:3`, `docs/DATA_INVENTORY.md:82-84`, `docs/SERVER_SETUP.md:97`).

Two cleanly separated launch bundles are offered so founder sign-off is unambiguous:
- **Bundle 1 — Fastest Safe v1.0 Launch *(Recommended)*:** `1A` Honest Free Beta + `2C` Disable Video & Airport Concierge (server + UI migration; Async Q&A + Safe-Chat + Relocation Kit + Peer Groups active) + **In-App Booking Alerts Only** (defer `3A` email alerts to v1.0.x) + `4A` Adaptive Polling + Honest Copy. **Effort: 4–6 days + R-1** (after pre-submit legal/ops gates).
- **Bundle 2 — Full v1.0.x Expansion (staged after Bundle 1):** Add `2A` Hardened Private Daily Video Rooms (**8–12 days + R-1** after WebRTC spike + Daily DPA) and/or `3A` Hardened Resend Outbox Emails (**5–8 days + R-1** after `alerts.` DNS setup). Airport Concierge remains hidden until a dedicated fulfilment workflow is scoped.

| Area | Verified Codebase Reality | Recommended Option | Realistic Effort | Key Dependencies & Lead Times |
| :--- | :--- | :--- | :--- | :--- |
| **1. Payments** | Server hard-locks `price_eur = 0` (`docs/supabase_schema.sql:1184-1188,1412-1415`; `create-booking/handler.ts:264-272`). UI shows Free Beta (`PeersView.swift:756,784`) alongside `"Earnings"` / `€0.00` (`MentorView.swift:492,1312-1335`). `README.md:13` claims `€15 / €25 / €80`. | **1A: Honest Free Beta** (v1.0) → **1C: Stripe Checkout + Connect** (post-PMF) | **1A:** inside **4–6d** Bundle 1 sweep<br>**1C:** **3–4+ weeks** + R-1 | 1A: 7-locale l10n + plurals + screenshots.<br>1C: Connect charge-model & EU PSD2 counsel, DAC7/OSS registration (calendar lead times), per-tier **3.1.1 / 3.1.3(d) / 3.1.3(e)** ruling. |
| **2. Video & Concierge** | `"1-on-1 Video Call"` (`30-min live screen-share`, `MentorView.swift:1386-1387`) & `"Airport Concierge"` (`:1395-1402`) have no call room, screen-share, or pickup workflow (`PROJECT_STATUS.md:17`). DB defaults `accept_calls/pickup = true` (`supabase_schema.sql:31-33`). | **2C** for Bundle 1 v1.0 (DB migration + UI hide) → **2A: Private Daily Rooms + On-Demand Per-User Tokens** in v1.0.x. Hide **Airport Concierge** until fulfilment exists. | **2C:** inside **4–6d** Bundle 1 (+ R-1)<br>**2A:** **8–12 days** + R-1 | 2C: Migration flipping defaults + backfill + RPC tier lock.<br>2A: Safari vs WKWebView spike, Daily DPA/SCC lead time, cleanup worker, near-term slot picker, device QA. |
| **3. Notifications** | Mentor bell (`MentorView.swift:97-140`) lists local `store.mentorRequests` only. No APNs / `UNUserNotificationCenter` / `device_tokens`. Resend OTP code exists (`send-edu-otp`, `send-recovery-otp`), but live SPF/DKIM/DMARC is **UNVERIFIED**. | **In-App Booking Alerts Only** for Bundle 1 → **3A: Hardened Resend Outbox** (v1.0.x) → **3B: APNs Push** (v1.1) | **In-app:** inside Bundle 1<br>**3A:** **5–8 days** + R-1<br>**3B:** **4–6 days** + R-1 | 3A: Dedicated `alerts.` subdomain SPF/DKIM/DMARC propagation, `pg_cron`/`pg_net` Vault secret, Svix bounce webhook, GDPR suppression-hash retention.<br>3B: Apple `.p8` key, `aps-environment`, `device_tokens` wipe. |
| **4. Realtime** | Zero WebSocket/Realtime code in Swift. 1:1 chat polls 2s/3s (`ChatView.swift:605-623`); group chat runs **2 REST calls/sec** active (`PeersView.swift:1038-1040,1188`); foreground sync runs every 30s (`BTDTApp.swift:316-325`). `is_online` is a manual toggle (`MentorView.swift:2134`). | **4A: Keep Adaptive Polling + Honest Copy** + pre-submit live `pg_publication_tables` ops check | **4A:** inside **4–6d** Bundle 1 (+0.5d optional poll tuning) | Pre-submit ops verification of `supabase_realtime` publication & plan rate limits; 7-locale plural variations + translator glossary. |

---

## 1. Payments

### Verified Baseline
- **Server lock:** `public.bookings.price_eur` defaults to `0` (`docs/supabase_schema.sql:111-116`). Three places enforce `price_eur = 0`: `enforce_booking_integrity()` (`:1185-1188`), `mod_create_booking()` (`:1412-1415`), and `supabase/functions/create-booking/handler.ts:268-272`. `bookings.status` CHECK permits only 4 values: `pending`, `confirmed`, `completed`, `cancelled` (`:117`).
- **UI & docs drift:** `BookSessionSheet` (`PeersView.swift:756,784,949`) displays Free Beta, while `MentorView.swift:492,638,1014-1015,1289,1312-1335,1430-1432` still shows `"Earnings"`, `eurosign.circle.fill`, `€0.00`, green price column, and `"Added to Earnings"`. `README.md:13,16` lists `€15 / €25 / €80` and `Earnings & Verified Sessions`.

### Options Comparison

| Dimension | Option 1A: Honest Free Beta *(Recommended for v1.0)* | Option 1B: Stripe Payment Links MVP *(Not Recommended in EU)* | Option 1C: Full Stripe Checkout + Connect *(Post-PMF)* |
| :--- | :--- | :--- | :--- |
| **DB & Lock Changes** | None. Keep all three `price_eur = 0` locks intact. Rename Mentor `"Earnings"` tab → `"Services"`, strip `€0.00` hero, breakdown price column, and `"Verified"` seal. | Must relax all three Free-Beta price locks (`supabase_schema.sql:1185-1188,1412-1415`; `create-booking/handler.ts:268-272`) and read prices exclusively from a server tier-price table. Must extend `bookings.status` CHECK (`:117`) to include `pending_payment` + `payment_expires_at`, include active `pending_payment` rows in `enforce_booking_integrity()` overlap checks (`:1227-1246`), run an expiry cleanup job, and add `pending_payment` UI labels in `SessionsView`/`MentorView`. | Same lock relaxation + server tier-price table + `payment_status` & ledger tables + Stripe Connect Express mentor onboarding. |
| **Webhook & State Machine** | Existing 4-state `bookings.status`. | `stripe-webhook` must verify HMAC signature **AND** assert `amount_total`, `currency == 'eur'`, and server tier-price map match `bookings.tier`/`price_eur` (prevents €15-link on €80-booking exploit) + `stripe_event_id` idempotency. | **Full transition spec required before build:** `pending_payment` (15m TTL) → `paid_pending_mentor` → `confirmed` → `completed_by_mentor` → `student_confirmed` (or auto-release timer e.g. 72h post-completion) → `payout_transferred`. Failure/edge paths: `declined_refunded` (mentor declines or 48h accept timeout), `cancelled_refunded` (tiered refund window by hours-to-session), `no_show_disputed` (freezes payout), `chargeback_open` (post-payout clawback/reserve). Must add student **Confirm / Dispute** UI keys & block mentor instant self-completion on Async (`supabase_schema.sql:1285-1292`). Required webhooks: `checkout.session.completed`, `checkout.session.expired`, `charge.refunded`, `charge.dispute.created`, `charge.dispute.closed`, `transfer.created`, `payout.failed`. |
| **App Store Classification (Per-Tier — NOT Settled)** | **Zero IAP friction.** | **Three different classifications:** *Airport Concierge* = in-person physical service (**3.1.3(e)**); *1-on-1 Video Call* = 1:1 real-time person-to-person (**3.1.3(d)**); *Async Q&A* = asynchronous digital content (**presumptive 3.1.1 IAP**). Requires counsel/App Review confirmation per tier; keep Async Q&A free or IAP-routed until cleared. | Same per-tier **3.1.1 / 3.1.3(d) / 3.1.3(e)** determination required before enabling paid tiers. |
| **EU PSD2, DAC7 & VAT** | None (€0). | Holding student funds for manual mentor payout creates EU **PSD2** money-transmission/escrow risk + manual refund ops. | **Legal gate before build:** Capturing >7 days before a session (needed because Stripe auth holds expire after 7 days) involves holding funds — Connect charge model (**Destination Charges** vs **Separate Charges & Transfers / On-Behalf-Of**) determines EU **PSD2** licensing exposure. **DAC7:** Stripe supplies KYC/reporting *data* only; BTDT retains legal EU DAC7 registration, mentor due-diligence collection (**legal name, DOB, address, TIN**), and annual Jan-31 filing, plus **OSS/VAT** and 14-day withdrawal exceptions. Registration lead times are calendar months, not dev days. |
| **Effort** | Inside **4–6d** Bundle 1 sweep. | **6–9 days** + R-1 (avoid in EU). | **3–4+ weeks** + R-1 *(contingent on Connect model & EU legal/registration completion)*. |

---

## 2. Video & Airport Concierge

### Verified Baseline
- **DB defaults trap:** `public.profiles` defaults `accept_async`, `accept_calls`, AND `accept_pickup` to `true` (`docs/supabase_schema.sql:31-33`). A UI-only hide in `MentorView.swift:1384-1402` leaves existing mentors accepting Video/Concierge via direct API or older builds, and `PeersView.swift:918,974` still falls back to `"1-on-1 Video Call"`.
- **Booking update path:** Accept/decline/cancel/complete are direct client PostgREST `PATCH`es (`BTDT/MentorView.swift:815,996-997`; `BTDT/SessionsView.swift:80`; `BTDT/SupabaseService.swift:2211-2216`). RLS allows participants to PATCH any column (`docs/supabase_schema.sql:1144-1160`) and SELECT whole rows (`:1135-1137`; `SupabaseService.swift:2204` has no column projection). `enforce_booking_integrity()` excludes admins from `restricted` (`:1169-1171,1298-1302`) and currently allows confirming past bookings (`:1277`).
- **Delete-account ordering:** `delete-account` runs `delete_user_account` RPC **first** (`supabase/functions/delete-account/handler.ts:36`), which cascades `public.bookings` (`docs/DATA_INVENTORY.md:31`).
- **Safe-Chat moderation:** `moderation.ts:44-62` blocks `URL_WITH_AUTH` (not plain URLs); domain helper `:142-162` is enforced at `:255-261` against `MODERATION_BLOCKED_DOMAINS` (`send-chat-message/index.ts:596-597`; group chat uses the same function per `SupabaseService.swift:2287`).

### Options Comparison

| Dimension | Option 2C: Disable Video & Airport Concierge *(Recommended for Bundle 1 v1.0)* | Option 2A: Private Daily Rooms + On-Demand Per-User Tokens *(Recommended v1.0.x Video)* | Option 2B: Embedded Video SDK (Daily / Zoom) |
| :--- | :--- | :--- | :--- |
| **DB Migration & Server Boundary** | **Requires a small forward migration (next sequential ≥ `039`) + mirrored `docs/supabase_schema.sql` + `SERVER_SETUP.md` + R-1:**<br>1. Alter `profiles` defaults: `accept_calls default false`, `accept_pickup default false`, and backfill existing `profiles` rows to `false`.<br>2. Reject non-`Async Q&A` tiers in `create-booking` Edge Function + `mod_create_booking()` until 2A/Concierge ships.<br>3. Backfill disposition: cancel any existing `confirmed` Video/Concierge bookings with `scheduled_at <= now()`.<br>4. Update `PeersView.swift:918,974` fallback tier from `"1-on-1 Video Call"` to `"Async Q&A"`, and hide Video/Concierge cards in `MentorView.swift:1384-1402`.<br>**B-test:** Direct API call to `create-booking` with `tier = "1-on-1 Video Call"` or `"Airport Concierge"` fails (`400`/`22023`) even for pre-existing mentors. | **No `meeting_url` column (eliminates bearer-URL leak).** Next sequential migration (≥ `039`) + mirrored schema/setup + R-1:<br>1. Add **only** `meeting_room_name text` and `meeting_expires_at timestamptz` to `public.bookings` (never persist a join URL). Add explicit column projection to `fetchBookings()` (`SupabaseService.swift:2204`) and `RemoteBooking` (`:76-87`).<br>2. Amend `enforce_booking_integrity()`: force `meeting_room_name`/`meeting_expires_at` `NULL` on restricted INSERT; forbid modifying them on **both** restricted UPDATE **and** non-restricted admin UPDATE unless `coalesce(auth.role(), '') = 'service_role'` (`supabase_schema.sql:1169-1171,1298-1302`).<br>3. Reject direct client `pending → confirmed` for `1-on-1 Video Call`, and reject confirming past bookings (`scheduled_at <= now()`).<br>4. **`confirm-booking` Edge Function (deployed WITH JWT verification — never `--no-verify-jwt`):** calls `auth.getUser()` → loads booking via service key → verifies `uid == mentor_id`, approved mentor, `tier == '1-on-1 Video Call'`, `status == 'pending'`, `scheduled_at > now()` → calls `service_role` RPC `confirm_video_booking(p_booking_id, p_mentor_id)` which takes per-`booking_id` advisory lock, re-checks `mentor_id = p_mentor_id`, tier, status, future slot, and **claims first** (`UPDATE bookings SET status='confirmed', meeting_room_name='btdt-' || id, meeting_expires_at=scheduled_at + interval '90 minutes' WHERE id=... AND status='pending'`) → then creates/gets Daily room deterministically by name `btdt-<booking_id>` (`privacy: "private"`, `max_participants: 2`, `nbf = scheduled_at - 10m`, `exp = scheduled_at + 90m`, `eject_at_room_exp: true`). If provider HTTP call fails, booking stays confirmed with deterministic room name and `join-booking-call` retries idempotent create-or-get. | Same `confirm-booking` + `join-booking-call` server controls, rendered natively in Daily/Zoom iOS SDK (`NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, optional ReplayKit). |
| **Token Minting, Client Delivery Spike & Abuse Controls** | N/A | **`join-booking-call` Edge Function (WITH JWT verification):** verifies `auth.uid() IN (student_id, mentor_id)`, **both** parties still `status == 'approved'`, `tier == '1-on-1 Video Call'`, `status == 'confirmed'`, `meeting_room_name IS NOT NULL`, `now() BETWEEN scheduled_at - 10m AND scheduled_at + 90m`. Enforces per-participant mint cap + audit log (e.g., ≤5 tokens/participant/booking). Constructs Daily room URL transiently and returns short-lived per-user token (`user_id = auth.uid()`, `enable_screenshare: false`, `exp = min(now + 15m, room_exp)`).<br>**Mandatory Pre-Build Spike (B6):** `SFSafariViewController` has no media-capture delegate and is **assumed unavailable** for reliable WebRTC `getUserMedia`. Spike decides: **External Safari (`UIApplication.shared.open`)** vs **embedded `WKWebView`** (requires `NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, and `WKUIDelegate` `requestMediaCapturePermissionFor`), AND verifies how Daily enforces `max_participants: 2` against duplicate browser tabs for the same `user_id`.<br>**Near-term slots for QA/App Review:** Lower custom `DatePicker` minimum in `PeersView.swift:862` from `now()+1800s` to `now()+60s` (still strictly future for trigger check). | Native SDK avoids Safari `getUserMedia` issues, at +25–60 MB binary size and higher audio/background maintenance. |
| **Room Deletion Lifecycle & Residual Risk** | N/A | Create durable `public.room_cleanup_jobs` queue (**RLS enabled, zero policies, `REVOKE ALL FROM public, anon, authenticated`, `service_role` only**). Trigger on `bookings` enqueues `meeting_room_name` on transition to `cancelled` or `completed` (covering direct client PATCHes from `SessionsView.swift:80` and `MentorView.swift:996-997`). Scheduled worker (`pg_cron` + `pg_net` with Vault internal secret calling `cleanup-video-rooms`) deletes rooms via Daily API and marks jobs done. In `delete-account/handler.ts:36`, **snapshot `meeting_room_name` values BEFORE calling `delete_user_account` RPC** (which cascades bookings) and enqueue them for provider deletion.<br>**Documented residual:** Already-minted Daily tokens cannot be revoked individually; if a booking is cancelled mid-call, exposure lasts until token `exp` (≤15m) or provider room deletion completes. | Same cleanup queue + SDK leave-room signal. |
| **Safe-Chat Rule** | No meeting links exist. | **No Safe-Chat URL allowlist.** Users never paste meeting links in chat; "Join Video Call" lives solely on the booking card. Any optional chat notice is a **tokenless** text reminder inserted via `service_role` (`"Your video call is confirmed. Open Sessions to join at start time."`). | Same — zero URL allowlist. |
| **Required B-Tests** | Direct `create-booking` for Video/Concierge rejected (`22023`/`400`); old mentor rows backfilled to `false`. | (1) Participant `SELECT` on `bookings` contains no usable join URL; (2) participant & admin `PATCH` on `meeting_room_name`/`meeting_expires_at` fails; (3) direct `PATCH pending→confirmed` on Video Call fails; (4) confirming past booking fails; (5) cross-mentor `confirm-booking` → `403`; (6) 2× concurrent confirms → 1 room; (7) `join-booking-call` on Async tier, non-participant, cancelled/expired booking, or >5 mints → `403`/`410`/`429`; (8) trigger regression suite (price=0, overlap `23P01`, toggles `22023`) stays green. | Same + SDK token expiry tests. |
| **Effort** | Included in **4–6d** Bundle 1 (+ R-1). | **8–12 days + R-1** *(after WebRTC spike + Daily DPA/SCC vendor lead time)*. | **2–3+ weeks + R-1**. |

---

## 3. Notifications

### Verified Baseline
- Mentor bell (`MentorView.swift:97-140`) lists in-memory `store.mentorRequests` only; students have no notifications UI. Zero APNs / `UNUserNotificationCenter` / `device_tokens`.
- Booking accept/decline/cancel/complete are direct PostgREST `PATCH`es (`SupabaseService.swift:2215`), not Edge Functions.
- Resend OTP code exists (`send-edu-otp`, `send-recovery-otp`), but live **SPF/DKIM/DMARC** and Resend secrets are **UNVERIFIED** (`DATA_INVENTORY.md:84`, `SERVER_SETUP.md:97`, `PROJECT_STATUS.md:3`).

### Options Comparison

| Dimension | Bundle 1 Option: In-App Booking Alerts Only *(Recommended for Fastest v1.0)* | Option 3A: Hardened Resend Outbox Emails *(Recommended v1.0.x)* | Option 3B: Native APNs Push *(v1.1)* |
| :--- | :--- | :--- | :--- |
| **Mechanism & Schema Security** | Rename Mentor bell sheet from `"Notifications"` to `"Booking Alerts"` (`MentorView.swift:100,102,131`). Make zero email-alert or push-notification claims in UI/App Store copy. | Next sequential migration (≥ `039`) + mirrored schema/setup + R-1:<br>- `public.notification_outbox`: booking transitions keyed `UNIQUE (booking_id, event_type, recipient_id)` where `event_type` encodes transition (e.g. `booking.pending_to_confirmed`).<br>- `public.chat_digest_outbox` (separate table so chat digests are never permanently silenced): keyed `UNIQUE (thread_id, recipient_id, window_start)` (15-min bucket).<br>- `public.email_suppressions` (hashed email + reason) for bounces/complaints; document GDPR Art. 6(1)(f) legal-interest retention & erasure route on account deletion.<br>- `profiles.email_notifications_enabled boolean not null default true` + **Settings UI toggle** (load + sync-on-appear; confirm with counsel whether booking-transactional is default-on while chat-digest is opt-in/default-off).<br>- **Mandatory RLS on ALL new internal tables** (mirroring `docs/supabase_schema.sql:4029-4030`): `ENABLE ROW LEVEL SECURITY`, zero client policies, `REVOKE ALL FROM public, anon, authenticated`, `service_role` only. | Add `aps-environment`, `UNUserNotificationCenter`, `public.device_tokens` (owner-only RLS + wiped in `delete-account`), and APNs HTTP/2 `.p8` JWT worker draining the same outbox tables. |
| **Drain Worker, Auth & Anti-Abuse** | N/A | **Drain mechanism:** `pg_cron` + `pg_net` using a Supabase Vault-stored internal secret calling `send-notification-email` (rejects `anon` and `authenticated` JWTs).<br>- Endpoint accepts **only** `(outbox_id)` — **never** caller-supplied recipient/subject/body; re-checks `profiles.email_notifications_enabled` and `email_suppressions` **at send time** inside worker; dead-letters after 5 failed attempts.<br>- **Anti-phishing templates:** Fixed HTML-escaped templates with generic subjects (`"Update on your BTDT booking"`, `"New message on BTDT"`). Explicitly **forbid** `notes`, `slot_label`, topic, chat body, and unvalidated user `full_name` in emails (use `"your mentor"` / `"your student"`, never attacker-controlled strings like `"Visa-Expiry-Team"`).<br>- **Quota decoupling & rate cap:** Dedicated Resend API key + `alerts.btdt.study` subdomain (isolated from auth/OTP `auth.btdt.study`), paid/monitored tier, per-recipient hourly cap for booking alerts (blocks sybil booking floods), and **Svix HMAC signature verification + secret rotation** on Resend bounce/complaint webhooks (blocks forged victim suppression).<br>- **Required B-tests:** (1) `anon`/`authenticated` SELECT on outbox/digest/suppression tables denied/empty; (2) `authenticated` JWT calling `send-notification-email` → `403`; (3) two chat bursts >15m apart → 2 emails; (4) opt-out while queued → not sent; (5) invalid Svix signature on bounce webhook → `401`. | Generic lock-screen payloads; invalidate token on APNs `410 Unregistered`. |
| **Effort** | Inside **4–6d** Bundle 1 sweep. | **5–8 days + R-1** *(plus `alerts.` DNS SPF/DKIM/DMARC propagation)*. | **4–6 days + R-1** *(after Apple Dev `.p8` setup)*. |

---

## 4. Realtime

### Verified Baseline
- **Zero WebSocket/Realtime code in Swift.** Verified client polling profile:
  - **1:1 Chat (`ChatView.swift:605-623`):** 2s active / 3s idle (**0.33–0.5 req/s**, backoff 3s→30s).
  - **Peer Group Chat (`PeersView.swift:1038-1040,1188`):** `loadAll()` runs **2 parallel REST calls** (`fetchPeerGroupMessages` + `fetchPeerGroupMembers`) every 1s active / 4s idle = **2.0 req/s** active (**0.5 req/s** idle).
  - **Foreground App Sync (`BTDTApp.swift:316-325`):** Multi-table `store.loadFromSupabase()` every **30s** while foregrounded (**~0.033 sync cycles/s**; 0 req/s only when backgrounded).
- **Abuse surface:** RLS limits row visibility (`supabase_schema.sql:1135-1137`), not request rate; live Supabase plan & PostgREST rate limits are **UNVERIFIED**.
- **Manual toggle:** `profiles.is_online` (`MentorView.swift:2134`) + `last_online_at` (`Models.swift:400-406`) is a manual persisted switch, not live socket presence.

### Options Comparison

| Dimension | Option 4A: Keep Adaptive Polling + Honest Copy *(Recommended for Launch)* | Option 4B: Full Supabase Realtime | Option 4C: Chat-Only Realtime + Polling Fallback |
| :--- | :--- | :--- | :--- |
| **Implementation & Optional Tuning** | Keep polling for v1.0. Optional 0.5d follow-up tuning: slow active group poll 1s → 2–3s; fetch `fetchPeerGroupMembers` only on sheet open, message send, and pull-to-refresh (documenting accepted member-list staleness between refreshes); use **`(created_at, id)` tuple cursor** or paginated window + periodic full reconcile (avoiding `created_at > last_ts` equal-timestamp skips and missing admin deletions from `SupabaseService.swift:2326`). | Add `supabase-swift` Realtime + Presence + WS JWT refresh + background reconciliation. | Chat-only `postgres_changes` + 3s polling fallback. |
| **Pre-Submit Ops Gates** | Moved to **§5.3 Pre-Submit Ops Gates** (owned by ops/founder, NOT a code PR): run read-only `SELECT schemaname, tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime';` in live Supabase, attach output, and remove `chat_messages`/`peer_group_messages`/`bookings` in Dashboard if present; also record live Supabase plan & PostgREST rate limits. | Audit RLS-on-WAL CPU + publication allowlist. | Same for chat tables. |
| **Effort** | Inside **4–6d** Bundle 1 sweep (+0.5d optional poll tuning). | **2–3 weeks + R-1**. | **1–2 weeks + R-1**. |

---

## 5. Exact Claims-Sweep Copy Table

### Localization Catalog Audit (`BTDT/Localizable.xcstrings`)
Verified counts: **486 total keys** across 7 locales (`de`, `en`, `hi`, `pl`, `ru`, `uk`, `zh-Hans`) — **432** full 7-locale, **44** `en`-only, **10** with zero localizations.
- **Missing keys to create (all 7 locales):** `mentor.pending.subtitle` (`MentorView.swift:637-638`), `auth.legal.privacy_draft` (`AuthView.swift:42` — delete unused `auth.legal.privacy_placeholder` at `Localizable.xcstrings:3458`).
- **Plural variations required (currently plain `stringUnit`):** `home.mentors_online`, `peers.count_summary`, `presence.last_online_minutes`, `presence.last_online_hours`, `presence.last_online_days` — convert to `xcstrings` plural variations so `1` vs `2–4` vs `5+` renders grammatically in `pl`, `ru`, `uk`, `de`, `en`, `hi`, `zh-Hans`.
- **Canonical Presence Vocabulary & Translator Glossary (STRICT — zero drift):**
  - Use **ONE** concept everywhere: **Accepting messages** / **Not accepting messages** (short pill: **Accepting** / **Not accepting**).
  - **FORBIDDEN** in all 7 locales: *"Online"*, *"Offline"*, *"Live"*, *"Available now"*, *"Active"*, *"Away"*, *"Paused"*, *"Open"* (e.g., **forbid** Russian `"В сети"`).
  - Reference translations: `de` = `"Nimmt Nachrichten an"` / `"Nimmt keine Nachrichten an"` (short: `"Aktiviert"` / `"Deaktiviert"` or `"An"` / `"Aus"` — strictly messaging-scoped); `ru` = `"Принимает сообщения"` / `"Не принимает сообщения"`.
- **Explicitly Out-of-Scope Internal/Admin Strings:** `BTDT/AdminView.swift` (admin-only console) and `BTDT/MentorView.swift:178-200` (`Verified Mentor` / `VERIFIED` self-only verification card reflecting the mentor's own `edu_verified` status — not shown to students). Internal key/struct names (`mentor.earnings.*`, `MentorEarningsTab`) may remain internal identifiers.

---

### 5.1 `README.md` & Docs

| File & Line | Area | Current Copy | Replacement — **Bundle 1 (`1A` + `2C` + In-App Alerts + `4A`)** | Conditional / Bundle 2 (`2A` / `3A`) |
| :--- | :--- | :--- | :--- | :--- |
| `README.md:3` | Verification | `Native SwiftUI iOS app connecting incoming international students with verified seniors from their home country already studying at their target university.` | `Native SwiftUI iOS app connecting incoming international students with admin-approved seniors from their home country already studying at their target university.` | — |
| `README.md:9` | Screenshots | Embedded `docs/screenshots/{home,mentors}-iphone.png` showing old `"Mentors Online"`, `"~Xm avg reply"`, Earnings UI. | Regenerate `home-iphone.png` and `mentors-iphone.png` from the swept build using demo data (zero real PII). | — |
| `README.md:13` | Payments, Video, Realtime | `- **Route-Matched Mentors & Booking:** Connects students with seniors from their home country at their target campus, displaying Aura scores, live online status, reply times, campus peer groups, and availability-aware 1-tap booking (*Async Q&A (€15)*, *1-on-1 Video Call (€25)*, *Airport Concierge (€80)*).` | `- **Route-Matched Mentors & Booking:** Connects students with admin-approved seniors from their home country at their target campus, displaying Aura scores, message-acceptance status, campus peer groups, and availability-aware free Beta session requests (*Async Q&A*).` | **If 2A ships:** append `and *1-on-1 Video Call* (hosted via private Daily rooms with short-lived per-user tokens)`. Only add prices if **1C** ships. |
| `README.md:14` | Safe-Chat | `- **Protected Safe-Chat:** Student–mentor messaging supporting photo and PDF document attachments while automatically blocking phone numbers, email addresses, and off-platform contact links.` | **Variant A (if live `MODERATION_BLOCKED_DOMAINS` verified):** keep as-is.<br>**Variant B (if `MODERATION_BLOCKED_DOMAINS` unverified/empty):** `- **Protected Safe-Chat:** Student–mentor messaging supporting photo and PDF document attachments while automatically blocking phone numbers and email addresses.` | Same. |
| `README.md:16` | Payments / Sessions | `- **Mentor Studio & Admin Console:** Dedicated mentor workspace (Mentee Chat, Request Inbox, Earnings & Verified Sessions, custom mentee checklist push, and availability controls) alongside Admin approval & peer-group management.` | `- **Mentor Studio & Admin Console:** Dedicated mentor workspace (Mentee Chat, Request Inbox, Completed Sessions & Service Controls, custom mentee checklist assignment, and availability controls) alongside Admin approval & peer-group management.` | Keep `Earnings` only if **1C** ships. |
| `docs/ROADMAP_AND_REQUIREMENTS.md:21,42-43,54-59` | Realtime, Payments, Notifications | Claims 3s polling + local Safe-Chat, instructs enabling Realtime on `chat_messages`/`bookings`, lists Stripe & APNs. | Update `:21` to adaptive REST polling (2s/3s 1:1; group polling) + server-side `send-chat-message`; update `:42-43` to `Realtime NOT used in Beta (verify tables excluded from supabase_realtime)`; align `:54-59` to signed-off §6 roadmap. | Match §6. |
| `docs/SERVER_SETUP.md:73,78` | Realtime | `## 4. Verify Storage Buckets & Realtime` / `- [ ] Enable Realtime on chat_messages and bookings.` | `## 4. Verify Storage Buckets & Disable Unused Realtime` / `- [ ] Run SELECT schemaname, tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime'; and confirm chat_messages, peer_group_messages, and bookings are NOT published.` | Only enable subscribed tables if **4B/4C** ships. |
| `docs/DATA_INVENTORY.md:82-85,93` | Sub-processors & Retention | Lists Supabase `Realtime`; Resend OTP-only; unchecked 30d purge job. | Remove `Realtime` under **4A**; record Supabase region + DPAs/SCCs. Add **Daily** row if **2A/2B**, expand **Resend** (`alerts.` subdomain + hashed suppression list) if **3A**, add **APNs** if **3B**, add **Stripe + DAC7** if **1C**. | Per §6. |
| `docs/PROJECT_STATUS.md:1,12,17-18,86,94` | Historical snapshot | Stale Realtime / checklist-push notes. | Add top banner: `Historical snapshot — superseded by docs/PRODUCT_TRUTH.md and docs/SERVER_SETUP.md` (explicitly exempt from per-string sync; remove stale `:94` Realtime checkbox). | Same. |

---

### 5.2 iOS UI Strings & Visual Changes (`BTDT/*.swift` + `BTDT/Localizable.xcstrings`)

#### A. Payments, Mentor Studio & Self-Attestation (`1A`)

| File & Line | Key (Catalog Status) | Current String / Visual | Replacement — **Option 1A (Bundle 1)** | Alternative (**1C Paid**) |
| :--- | :--- | :--- | :--- | :--- |
| `MentorView.swift:492` | `mentor.tab.earnings` (7 loc) | `"Earnings"` (`eurosign.circle.fill`) | `"Services"` (`briefcase.fill`) | `"Earnings"` |
| `MentorView.swift:637-638` | `mentor.pending.subtitle` (**MISSING — create 7 loc**) | `"...tabs (Chat, Requests, Earnings, Profile)..."` | `"Mentor Studio tabs (Chat, Requests, Services, Profile) unlock automatically once an admin approves your mentor account."` | Keep `"Earnings"` |
| `MentorView.swift:1014-1016` | `mentor.requests.completed_earnings` / `completed_verified` (7 loc) | `"Completed · Added to Earnings"` / `"Completed · Verified Session"` | Collapse both to `"Completed"` (kills `"Verified Session"` self-attestation) | `"Completed · Awaiting Student Confirmation"` / `"Completed · Payout Scheduled"` |
| `MentorView.swift:1312` | `mentor.earnings.ledger_badge` (7 loc) | `"BOOKING LEDGER · FREE BETA"` | `"COMPLETED SESSIONS · FREE BETA"` | `"EARNINGS LEDGER · STRIPE"` |
| `MentorView.swift:1316` | `mentor.earnings.completed_only` (7 loc) | `checkmark.seal.fill` `"Completed Only"` | Plain `checkmark.circle` `"Completed"` *(remove seal icon)* | Same |
| `MentorView.swift:1322,1328` | `mentor.earnings.completed_count` (7 loc) | Hero `"€\(totalBalanceEur).00"` + trailing `"\(completedCount) completed"` | Delete `€0.00` hero; render **single** localized `mentor.earnings.completed_count` (`"%lld completed"`, pluralized) as hero metric with chevron (no duplicate count). | Server-sourced `"€\(settledBalanceEur).00"` |
| `MentorView.swift:1335` | `mentor.earnings.beta_notice` (7 loc) | `"Payments and payouts are disabled during Free Beta. Sessions are free (€0) and only completed sessions appear here."` | `"All mentoring sessions are free during Beta. Sessions appear here after you mark them completed."` | `"Payments and mentor payouts are processed via Stripe Connect after session completion and confirmation."` |
| `MentorView.swift:1289,1430-1432` | *(breakdown price column)* | Green trailing `"Free (Beta)"` / `"€\(priceEur).00"` | Remove trailing price text in Free Beta breakdown rows | Show settled `"€\(priceEur).00"` |
| `MentorView.swift:1439` | `mentor.earnings.verified_sessions_title` (7 loc) | `"Verified Sessions"` | `"Completed Sessions"` | `"Completed Sessions"` |
| `PeersView.swift:756,784` | `booking.free_beta_badge` / `service.free_beta` (7 loc) | `"Free Beta"` / `"Free (Beta)"` | Keep as-is | Remove beta badge; show server tier prices |
| `PeersView.swift:949` | `booking.action.confirm_beta` (7 loc) | `"Confirm Free Beta Booking"` | `"Request Free Beta Session"` | `"Continue to Payment"` |
| `Models.swift:552` | `booking.tier_free_beta` (7 loc) | `"\(tier) · Free (Beta)"` | Keep as-is | `"\(tier) · €\(priceEur)"` |

#### B. Video, Airport Concierge, Reply-Time, Safe-Chat & Verification (`2C` vs `2A`)

| File & Line | Key (Catalog Status) | Current String | Replacement — **Option 2C (Bundle 1)** | Replacement — **Option 2A (v1.0.x Video)** |
| :--- | :--- | :--- | :--- | :--- |
| `MentorView.swift:1377` | `service.async.subtitle` (7 loc) | `"Voice & text replies within 24h"` | `"Text, photo & PDF Q&A in Safe-Chat"` | Same |
| `MentorView.swift:1384-1392` | `service.call.title` / `subtitle` (7 loc) | `"1-on-1 Video Call"` / `"30-min live screen-share session"` | **Hide toggle** (backed by 2C migration setting `accept_calls = false` + RPC lock) | `"1-on-1 Video Call"` / `"30-min video call hosted via Daily"` *(no screen-share)* |
| `MentorView.swift:1394-1402` | `service.concierge.title` / `subtitle` (7 loc) | `"Airport Concierge"` / `"Meet at arrivals & transit setup"` | **Hide toggle** (backed by 2C migration setting `accept_pickup = false` + RPC lock) | Keep hidden until fulfilment workflow is scoped |
| `PeersView.swift:918,974` | *(tier fallback default)* | `"1-on-1 Video Call"` | Change fallback/default tier to `"Async Q&A"` | Keep `"1-on-1 Video Call"` when enabled |
| `SessionsView.swift:48-71` & `MentorView.swift:974-1007` | *(new keys for 2A only: `booking.action.join_call`, `booking.video.link_notice` — 7 loc)* | None | Tier hidden | Button `"Join Video Call"` (active only inside `[scheduled_at - 10m, scheduled_at + 90m]`); notice: `"Opens a video room hosted by Daily for your scheduled window. Do not share your join link."` |
| `HomeView.swift:186` | `home.action.browse_mentors` (7 loc) | `"Browse Verified Mentors →"` | `"Browse Mentors →"` | Same |
| `PeersView.swift:193` | `peers.empty.title` (7 loc) | `"No verified mentors yet"` | `"No mentors yet"` | Same |
| `PeersView.swift:279,281` & `:610,612` | `peers.bio.fallback_uni` / `peers.bio.fallback` (7 loc) | `"Verified campus mentor at \(uni)."` / `"Verified campus mentor on BTDT."` | `"Campus mentor at \(uni)."` / `"Campus mentor on BTDT."` | Same |
| `MentorView.swift:233` | `profile.verify_card.instructions` (7 loc) | `"Verify instantly with a 6-digit code..."` | `"Verify with a 6-digit code sent to your university email, or upload your Student ID card for manual Admin review."` | Same |
| `Models.swift:968,1085` & `PeersView.swift:267-271,573,646-647` | `peers.reply_minutes_short`, `peers.detail.aura_reply`, `peers.detail.online_reply`, `peers.detail.typical_reply` (7 loc) | Fabricated `?? 30` / `?? 15`; `"~\(peer.replyMinutes)m"`, `"\(mentor.aura) Aura · ~\(mentor.replyMinutes)m avg reply"`, `"Online now · Typically replies in ~\(mentor.replyMinutes) min"` | Make `Peer.replyMinutes: Int?` (delete `?? 30`/`?? 15` defaults; hide reply time when `nil`).<br>- `:267-271`: `"Accepting"` / `"Not accepting"` (neutral secondary tint when off).<br>- `:573`: `"\(mentor.aura) Aura"`.<br>- `:646-647`: `"Accepting messages"` / `"Not accepting messages"`. | Same |
| `HomeView.swift:269` & `PeersView.swift:1200` | `home.safe_chat.subtitle` / `peers.group_chat.safe_banner` (7 loc) | `"Phone numbers, emails, and off-platform links are automatically blocked."` / `"Safe-Chat active · Phone numbers, emails & links are blocked. Long-press a message to report."` | **Variant A (live `MODERATION_BLOCKED_DOMAINS` verified):** keep as-is.<br>**Variant B (if unverified/empty):** `"Phone numbers and email addresses are automatically blocked."` / `"Safe-Chat active · Phone numbers & emails are blocked. Long-press a message to report."` | Same |
| `ChatView.swift:742` | `chat.safe.alert_message` (7 loc) | `"...neither mentors nor mentees may share personal phone numbers, emails, or move conversations outside BTDT..."` | Keep as-is | Append: `"For confirmed video calls, use only the Join Video Call button on your booking card — do not paste links in chat."` |

#### C. Notifications & Legal (`Bundle 1` vs `3A` / `3B`)

| File & Line | Key (Catalog Status) | Current String | Replacement — **Bundle 1 (In-App Only)** | Replacement — **Option 3A (Resend Outbox)** |
| :--- | :--- | :--- | :--- | :--- |
| `MentorView.swift:100,131` | `mentor.notifications.title` (7 loc) | `"Notifications"` | `"Booking Alerts"` | `"Booking Alerts"` + footer `mentor.alerts.email_footer` (new, 7 loc): `"Email alerts are sent for booking updates. Manage in Settings."` |
| `MentorView.swift:102` | `mentor.notifications.empty` (7 loc) | `"No notifications yet."` | `"No booking alerts yet."` | `"No booking alerts yet."` |
| Settings screen *(new UI row for 3A only)* | `settings.notifications.email_toggle` (**new for 3A — 7 loc**) | Does not exist today | Not needed (no email alerts) | **Required for 3A:** Toggle `"Booking Email Alerts"` bound to `profiles.email_notifications_enabled` (loaded on appear, synced on change). |
| `AuthView.swift:38,42-43,57` | `auth.legal.privacy_draft` (**MISSING — create 7 loc; delete unused `auth.legal.privacy_placeholder`**) | `DRAFT SUMMARY — NOT FINAL LEGAL ADVICE...` | **HARD PRE-SUBMIT BLOCKER:** Replace entire draft sheet with counsel-signed Privacy Policy & Terms live at `https://btdt.study/privacy` and `https://btdt.study/terms` covering every `DATA_INVENTORY.md` §§2–5 category, retention window, transfer mechanism, and DSA contact. | Add Resend transactional alerts + suppression-list retention. |

#### D. Presence Vocabulary & Visual Indicators (`4A`)

| File & Line | Key (Catalog Status) | Current String & Color | Replacement — **Option 4A (Unified Vocabulary + Neutral Visuals)** |
| :--- | :--- | :--- | :--- |
| `HomeView.swift:84` | `home.mentors_online` (**add plural variations, 7 loc**) | Green dot + `"\(onlineCount) Mentors Online"` | Subtle secondary/accent dot + pluralized `"%lld mentor accepting messages"` / `"%lld mentors accepting messages"` |
| `PeersView.swift:174` | `peers.count_summary` (**add plural variations, 7 loc**) | `"\(totalMentors) mentors · \(onlineMentors) online"` | Pluralized `"%lld mentors · %lld accepting"` |
| `MentorView.swift:62-66` | `mentor.status.online` / `offline` (7 loc) | Green/Red dot & text `"Online"` / `"Offline"` | Neutral accent/secondary dot (remove red offline dot) + `"Accepting"` / `"Not accepting"` |
| `MentorView.swift:2134` | `mentor.availability.show_online` (7 loc) | `"Show as Online"` | `"Accepting Messages"` |
| `Models.swift:400` | `presence.online_now` (7 loc) | `"Online now"` | `"Accepting messages"` |
| `Models.swift:403-406` & `MentorView.swift:1738-1746,1949-1957` | Reuse existing `presence.last_online_minutes/hours/days` (**add plural variations, 7 loc**) | Green/Red dot + `"Last online \(n)m/h/d ago"` | Neutral secondary gray dot (remove green/red presence dots at `:1741-1745,1952-1956`) + pluralized `"Not accepting · updated %lldm ago"` / `"%lldh ago"` / `"%lldd ago"` |
| `Models.swift:680` | `time.live` (7 loc) | `"Live"` *(fallback on unparseable ISO timestamp)* | `""` *(hide timestamp when unparseable — never assert recency)* |

---

### 5.3 App Store Connect Copy, Pre-Submit Gates, Privacy Labels & Reviewer Script

#### Pre-Submission Hard Gates (Ops + Legal — Named Owner Required Before Submit)
1. **Legal Docs Live:** Counsel-finalized Privacy Policy (`https://btdt.study/privacy`) and Terms of Service (`https://btdt.study/terms`) live, including GDPR Art. 13/14 retention-per-category, EU-US transfer mechanisms (SCCs/DPF), and EU **DSA** hosting-service terms / notice-and-action contact point; `DRAFT` badge removed from `BTDT/AuthView.swift:38-57`.
2. **Sub-Processor DPAs & Region Recorded:** Record Supabase project hosting region (`DATA_INVENTORY.md:82`), Supabase plan & PostgREST API rate limits, and executed DPAs/SCCs for Supabase, OpenAI, Resend (plus Daily if 2A/2B, Stripe if 1C).
3. **Automated 30-Day Mentor-ID Purge Scheduled (A3):** `public.mentor_id_retention_due` (`supabase_schema.sql:3976`) only *identifies* expired IDs (`DATA_INVENTORY.md:93`). Schedule & verify the recurring `service_role` Storage purge job **before** claiming `"purged ≤30d post-decision"` in Privacy Policy or Nutrition Labels (otherwise omit the 30-day claim until active).
4. **Live Ops Checks Recorded (E2 / F3):**
   - Run read-only SQL `SELECT schemaname, tablename FROM pg_publication_tables WHERE pubname = 'supabase_realtime';` in live Supabase, attach output, and remove `chat_messages`/`peer_group_messages`/`bookings` in Dashboard if published under `4A`.
   - Verify live `MODERATION_BLOCKED_DOMAINS` secret (determines Safe-Chat Variant A vs Variant B copy above) and live Resend SPF/DKIM/DMARC records.
5. **Mentor Verification Copy Policy (A2):** Under Bundle 1, ship **honest copy only** (`admin-approved seniors`; no student-facing `"Verified"` badge claims since `Peer` in `Models.swift:6-29` has no verification field and `PeersView.swift` renders none). If adding a student-facing verification badge post-v1.0, predicate must be `edu_verified OR id_verified_by_admin` (not `edu_verified` alone, which would exclude ID-only mentors allowed by Migration `034`), after auditing `profiles` column visibility.
6. **App Store Screenshots Regenerated (A4):** Re-capture all App Store Connect & `README.md:9` screenshots from the swept build using demo accounts (zero real PII; no `"Mentors Online"`, `"~Xm avg reply"`, or Earnings-era UI).

#### App Store Connect Metadata — Bundle 1 (`1A` + `2C` + In-App Alerts + `4A`)
- **Subtitle (≤30 chars):** `Campus Mentors From Home`
- **Promotional Text (≤170 chars):** `Connect free during Beta with admin-approved university seniors from your home country—get protected Safe-Chat, campus peer groups, and relocation checklists.`
- **Description Feature Bullets:**
  - **Admin-Approved Campus Mentors:** Connect with seniors from your home country already studying at your target university.
  - **Free Beta Mentoring Sessions:** Request Async Q&A sessions at no cost during Beta for personalized guidance on visas, housing, and campus life. *(If **2A** ships: add `and 1-on-1 Video Calls launched from confirmed booking cards via Daily`.)*
  - **Protected Safe-Chat:** Message mentors and campus peer groups with text, photos, and PDFs while automated safety moderation blocks phone numbers and email addresses *(append `, and external contact links` only if live `MODERATION_BLOCKED_DOMAINS` is verified)*.
  - **4-Phase Relocation Kit:** Track country-specific pre-arrival and post-landing checklists alongside custom tasks assigned by your mentor.
  - *(Add only if **3A** ships:)* **Booking Email Alerts:** Receive email updates for booking requests and status changes (manage anytime in Settings).

#### Privacy Nutrition Labels Reconciliation (Mapped to `docs/DATA_INVENTORY.md` §§2–5)

**Data Used to Track You:** `None` (Tracking = **No** across all categories).

| Apple Privacy Category | Exact Data Collected | Linked to Identity? | Purpose | Active Under |
| :--- | :--- | :--- | :--- | :--- |
| **Contact Info** | Name, Email Address, optional `.edu` University Email | Yes | App Functionality (Auth, OTP, Profile; + alerts if 3A) | All bundles |
| **Photos or Videos** | Profile Avatars, Mentor Student ID Photos *(state ≤30d purge ONLY after Gate #3 is live)*, Safe-Chat Photo Attachments (screened via 60s signed URLs by OpenAI Moderation API) | Yes | App Functionality, Safety & Moderation | All bundles |
| **Other User Content** | Safe-Chat Text & PDF Attachments (screened by OpenAI Moderation API), Peer Group Messages, Booking Notes, Mentor Reviews, Relocation Kit Tasks | Yes | App Functionality, Safety & Moderation | All bundles |
| **Identifiers** | User ID (Supabase UUID / Apple or Google OAuth subject) | Yes | App Functionality | All bundles |
| **Other Data** | Academic & Route Profile (home/target country, university, degree, year, bio, languages) + optional Apple Calendar 14-day busy time intervals (event titles/notes never read or stored) | Yes | App Functionality | All bundles |
| **Diagnostics / Usage (Server Logs)** | Hashed caller IP in `recovery_otp_codes` (`DATA_INVENTORY.md:43`) + Supabase Auth/Edge/Storage request IP & access metadata — **founder/counsel to declare under Diagnostics/Other Usage Data or document operational-log exemption pre-submit** | Review w/ Counsel | Security, Rate-Limiting & App Functionality | All bundles |
| **Audio / Video & Diagnostics** | Real-time video/audio streams, IP address, and browser/device call telemetry processed by Daily | Yes | App Functionality | **Only if 2A or 2B ships** |
| **Identifiers (Device ID)** | APNs push device token (deleted on sign-out & account deletion) | Yes | App Functionality | **Only if 3B ships** |
| **Financial / Purchases & Tax Info** | Stripe Checkout payment metadata & purchase history; **DAC7 mentor legal name, DOB, address, and TIN** (for EU platform tax reporting) | Yes | App Functionality & Legal Compliance | **Only if 1C ships** |

#### Executable App Review Verification Script (Paste into App Store Connect)
> **Payments:** All mentoring sessions in this release are free during Beta (no in-app purchases, subscriptions, or external checkout flows are active).  
> **Pre-Provisioned Production Demo Accounts (No Admin Wait Required):**
> - **Demo Student:** `<review-student@btdt.study>` / `<password-in-ASC-only>` (pre-approved; route: India → Germany, TU Munich)
> - **Demo Mentor:** `<review-mentor@btdt.study>` / `<password-in-ASC-only>` (pre-approved; `accept_async = true` [and `accept_calls = true` if 2A])
> - **Pre-Seeded Completed Booking (persists indefinitely for Step 4):** One `completed`, unreviewed `Async Q&A` booking between Demo Student and Demo Mentor so rating can be verified immediately without waiting for a future slot to elapse.
>
> **Verification Steps:**
> 1. Sign in as **Demo Student** → **Mentors** → open **Demo Mentor** → tap **Book Session** → submit a free **Async Q&A** request with a future slot and topic note.
> 2. Sign out and sign in as **Demo Mentor** → **Requests** → tap **Accept** → tap **Open Chat** → send a message (sending a phone number or email demonstrates automated Safe-Chat blocking).
> 3. *(Only if **2A** ships, which lowers custom picker minimum to `now()+60s`:)* As Demo Student, book a **1-on-1 Video Call** for 2 minutes from now → accept as Demo Mentor → tap **Join Video Call** on either account to verify the short-lived Daily room.
> 4. Sign in as **Demo Student** → **Sessions** → locate the pre-seeded **Completed** booking with Demo Mentor → tap **Rate Mentor** and submit a review.
> 5. To test account deletion (Guideline 5.1.1(v)), sign up with a throwaway email and tap **Profile → Delete Account** (please leave the shared demo accounts intact until Steps 1–4 finish).

---

## 6. Founder Sign-Off & Sequential Implementation Order

**Migration Ordering Rule:** Zero migration numbers are pre-allocated here. Whichever DB feature ships first takes `039`, the next takes `040`, etc. (if `2C` ships in Bundle 1, `2C` takes `039`; subsequent `2A`/`3A` migrations start at `040+` and extend any shared trigger/outbox definitions sequentially). Every migration PR **must** mirror changes in `docs/supabase_schema.sql` and `docs/SERVER_SETUP.md`, include negative B-tests + trigger regression tests, and pass R-1 cross-model review.

| Area | Selected Option (Check One) | Target Release | Founder Sign-Off |
| :--- | :--- | :--- | :--- |
| **Payments** | `[ ] 1A Honest Free Beta (Bundle 1 Rec)` · `[ ] 1C Checkout + Connect (Post-PMF)` | v1.0 / Post-PMF | |
| **Video** | `[ ] 2C Disable Video via Migration (Bundle 1 Rec)` · `[ ] 2A Private Daily Rooms (8–12d after spike + DPA)` · `[ ] 2B SDK` | v1.0 / v1.0.x | |
| **Airport Concierge** | `[ ] Disable via 2C Migration (Bundle 1 Rec)` · `[ ] Keep (requires fulfilment spec first)` | v1.0 / Post-PMF | |
| **Notifications** | `[ ] In-App Booking Alerts Only (Bundle 1 Rec)` · `[ ] 3A Hardened Resend Outbox (5–8d)` · `[ ] 3B APNs (4–6d)` | v1.0 / v1.0.x / v1.1 | |
| **Realtime** | `[ ] 4A Adaptive Polling + Honest Copy (Bundle 1 Rec)` · `[ ] 4B Full Realtime` · `[ ] 4C Chat-Only Hybrid` | v1.0 / Scale | |

**Signed off by:** ___________________________ &nbsp;&nbsp; **Date:** _______________

### Unlocked Follow-Up Tasks (Execute One Objective Per Task After Sign-Off)
1. **Bundle 1 — 2C Migration + Claims/Localization/Screenshots Sweep (4–6d + R-1):**
   - Migration `039` + mirrored `supabase_schema.sql`/`SERVER_SETUP.md`: flip `accept_calls`/`accept_pickup` defaults to `false`, backfill profiles, reject non-Async tiers in `create-booking`/`mod_create_booking`, cancel past confirmed Video/Concierge rows.
   - Apply §5.1–§5.2 copy/color/optional-`replyMinutes` sweep across `README.md`, docs, `BTDT/*.swift`, and all 7 locales in `BTDT/Localizable.xcstrings` (creating missing `mentor.pending.subtitle` & `auth.legal.privacy_draft`, removing dead `auth.legal.privacy_placeholder`, converting count/time keys to plural variations with translator glossary).
   - Regenerate `docs/screenshots/{home,mentors}-iphone.png` and App Store screenshots with clean demo data.
2. **Pre-Submit Ops & Legal Gates (§5.3 #1–#6):** Final legal docs live, DPAs/SCCs/region/DSA recorded, 30d mentor-ID purge job scheduled, live `pg_publication_tables` & `MODERATION_BLOCKED_DOMAINS` verified, pre-seeded demo accounts provisioned.
3. **Optional Group-Chat Poll Tuning (0.5d):** Slow active group poll 1s → 2–3s, fetch members on open/send/pull-to-refresh, adopt `(created_at, id)` cursor + periodic reconcile.
4. **v1.0.x Feature PRs (each separate objective, sequential migration `040+`, B-tests + R-1):**
   - **If `2A` (8–12d after spike + DPA):** WebRTC delivery spike (Safari vs WKWebView) → `meeting_room_name`/`meeting_expires_at` trigger + `confirm-booking` + `join-booking-call` + `room_cleanup_jobs` worker + `delete-account` pre-RPC snapshot + `DatePicker` min `now()+60s`.
   - **If `3A` (5–8d after `alerts.` DNS):** `notification_outbox` + `chat_digest_outbox` + `email_suppressions` (all RLS locked, service-role only) + `pg_cron`/`pg_net` Vault worker + Svix bounce webhook + Settings email toggle.
