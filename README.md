# BTDT iOS — Been There, Done That

Native SwiftUI iOS app connecting incoming international students with verified seniors from their home country already studying at their target university.

## Screenshots

| Splash | Log In | Home | Mentors | Relocation Kit |
| :---: | :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/splash-iphone.png?raw=true" alt="BTDT Splash screen" width="160" /> | <img src="docs/screenshots/login-iphone.png?raw=true" alt="BTDT Log In screen" width="160" /> | <img src="docs/screenshots/home-iphone.png?raw=true" alt="BTDT Home screen" width="160" /> | <img src="docs/screenshots/mentors-iphone.png?raw=true" alt="BTDT Mentors screen" width="160" /> | <img src="docs/screenshots/kit-iphone.png?raw=true" alt="BTDT Relocation Kit screen" width="160" /> |

## Key Features
- **Authentication & Role-Based Onboarding:** Email/password sign-up and log-in with password strength checks, Sign in with Apple & Google OAuth (PKCE), `.edu` mentor verification + Student ID upload, and student route onboarding across 30 universities in 11 countries.
- **Route-Matched Mentors & Booking:** Connects students with seniors from their home country at their target campus, displaying Aura scores, live online status, reply times, campus peer groups, and availability-aware 1-tap booking (*Async Q&A (€15)*, *1-on-1 Video Call (€25)*, *Airport Concierge (€80)*).
- **Protected Safe-Chat:** Student–mentor messaging supporting photo and PDF document attachments while automatically blocking phone numbers, email addresses, and off-platform contact links.
- **4-Phase Relocation Kit:** Country-specific checklists (*Pre-Arrival & Applying*, *Essentials & Packing*, *Post-Landing Setup*, *Post-Arrival Essentials*) synchronized between students and matched mentors.
- **Mentor Studio & Admin Console:** Dedicated mentor workspace (Mentee Chat, Request Inbox, Earnings & Verified Sessions, custom mentee checklist push, and availability controls) alongside Admin approval & peer-group management.

## Backend Setup & Seed Data
1. Replace all `REPLACE_ME_PROJECT_REF` occurrences in [`docs/supabase_schema.sql`](docs/supabase_schema.sql) with your Supabase project reference, then run [`docs/supabase_schema.sql`](docs/supabase_schema.sql) in the Supabase SQL Editor to create tables, triggers, RLS policies, and storage buckets.
2. Apply forward migrations under [`docs/migrations/`](docs/migrations/) in strictly ascending order (`001`–`013`, `015`–`028`; `014` is retired). `026` and `028` are adoption-gated — see [`docs/SERVER_SETUP.md`](docs/SERVER_SETUP.md) for the exact apply sequence and gates.
3. Deploy the Edge Functions under [`supabase/functions/`](supabase/functions/) (`send-edu-otp`, `verify-edu-otp`, `send-chat-message`, `create-booking`). See [`docs/SERVER_SETUP.md`](docs/SERVER_SETUP.md) §5 for secrets and deploy order.
4. Local/staging verification scripts live in [`supabase/tests/`](supabase/tests/) and [`docs/ci/`](docs/ci/). **Never run any SQL file in [`archive/`](archive/)** (contains historical rollbacks that reintroduce fixed vulnerabilities).
5. Optionally run [`docs/seed_test_data.sql`](docs/seed_test_data.sql) on local/staging only to populate sample mentors, mentees, peer groups, bookings, chat threads, and checklist tasks for testing.

## Open-Source Acknowledgements
Server-side Safe-Chat and booking moderation in [`supabase/functions/_shared/moderation.ts`](supabase/functions/_shared/moderation.ts) is powered by:
- **[OpenRedaction](https://github.com/sam247/openredaction)** — PII and off-platform contact detection.
- **[Obscenity](https://github.com/jo3-l/obscenity)** — Profanity and confusable-character matching.
