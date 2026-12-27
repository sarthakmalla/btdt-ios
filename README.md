# BTDT iOS — Been There, Done That

Native SwiftUI iOS app connecting incoming international students with admin-approved seniors from their home country already studying at their target university.

## Screenshots

| Splash | Log In | Home | Mentors | Relocation Kit |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/splash-iphone.png?raw=true" alt="BTDT Splash screen" width="160" /> | <img src="docs/screenshots/login-iphone.png?raw=true" alt="BTDT Log In screen" width="160" /> | <img src="docs/screenshots/home-iphone.png?raw=true" alt="BTDT Home screen" width="160" /> | <img src="docs/screenshots/mentors-iphone.png?raw=true" alt="BTDT Mentors screen" width="160" /> | <img src="docs/screenshots/kit-iphone.png?raw=true" alt="BTDT Relocation Kit screen" width="160" /> |

## Key Features
- **Authentication & Role-Based Onboarding:** Email/password sign-up and log-in with password strength checks, in-app 6-digit password recovery OTP, Google OAuth (PKCE), `.edu` mentor verification + Student ID upload, and student route onboarding across 30 universities in 11 countries.
- **Route-Matched Mentors & Booking:** Connects students with admin-approved seniors from their home country at their target campus, displaying Aura scores, message-acceptance status, campus peer groups, and availability-aware free Beta session requests (*Async Q&A*).
- **Protected Safe-Chat:** Student–mentor messaging supporting photo and PDF document attachments while automatically blocking phone numbers and email addresses.
- **4-Phase Relocation Kit:** Country-specific checklists (*Pre-Arrival & Applying*, *Essentials & Packing*, *Post-Landing Setup*, *Post-Arrival Essentials*) synchronized between students and matched mentors.
- **Mentor Studio & Admin Console:** Dedicated mentor workspace (Mentee Chat, Request Inbox, Completed Sessions & Service Controls, custom mentee checklist assignment, and availability controls) alongside Admin approval & peer-group management.

## Backend Setup, Security & Seed Data
1. Follow the single end-to-end runbook in [`docs/SERVER_SETUP.md`](docs/SERVER_SETUP.md): replace all `REPLACE_ME_PROJECT_REF` occurrences in [`docs/supabase_schema.sql`](docs/supabase_schema.sql) with your Supabase project reference and run it in the Supabase SQL Editor for a fresh install.
2. For existing deployments, apply forward migrations under [`docs/migrations/`](docs/migrations/) in strictly ascending order (`001`–`013`, `015`–`040`; `014` is retired). Migrations `026`, `028`, `037`, `038`, and `040` are adoption/deploy-gated — see [`docs/SERVER_SETUP.md`](docs/SERVER_SETUP.md) §3 for exact gates.
3. Deploy all 8 Edge Functions under [`supabase/functions/`](supabase/functions/) (`send-edu-otp`, `verify-edu-otp`, `send-recovery-otp`, `verify-recovery-otp`, `send-chat-message`, `create-booking`, `create-review`, `delete-account`). See [`docs/SERVER_SETUP.md`](docs/SERVER_SETUP.md) §5 for secrets and deploy order.
4. Security architecture, RLS/trigger trust boundaries, and key-rotation procedures are documented in [`docs/SECURITY.md`](docs/SECURITY.md); admin workflows in [`docs/ADMIN_GUIDE.md`](docs/ADMIN_GUIDE.md); product roadmap & launch decisions in [`docs/PRODUCT_TRUTH.md`](docs/PRODUCT_TRUTH.md).
5. Local/staging verification scripts live in [`supabase/tests/`](supabase/tests/) and [`docs/ci/`](docs/ci/). **Never run any SQL file in [`archive/`](archive/)** (contains historical rollbacks that reintroduce fixed vulnerabilities).
6. Optionally run [`docs/seed_test_data.sql`](docs/seed_test_data.sql) on **local/staging only** (prod-guarded; requires explicit opt-in) to populate sample mentors, mentees, peer groups, bookings, chat threads, and checklist tasks for testing.

## Open-Source & Moderation Acknowledgements
Server-side Safe-Chat, booking, and review moderation in [`supabase/functions/_shared/moderation.ts`](supabase/functions/_shared/moderation.ts) uses:
- **[OpenRedaction](https://github.com/sam247/openredaction)** — PII and off-platform contact detection.
- **[Obscenity](https://github.com/jo3-l/obscenity)** — Profanity and confusable-character matching.
- **OpenAI Moderation API (`omni-moderation-latest`)** — Fail-closed Layer 2 safety checks on text and chat image attachments.
