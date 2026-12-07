# BTDT ("Been There, Done That") — Flutter V1 Product & Technical Specification

> **Source of Truth:** Derived from `sarthakmalla/btdt-ios` (all 12 Swift files in `BTDT/`, `README.md`, `docs/ADMIN_GUIDE.md`, `docs/SERVER_SETUP.md`, `docs/supabase_schema.sql`, `BTDT/Assets.xcassets`, `docs/screenshots/*.png`, and GitHub issue #1).  
> **Target:** Android-first (iOS later) single Flutter codebase with real end-to-end Supabase backend, Riverpod, `go_router`, `PaymentService` (Stripe V1), and `CallService` (LiveKit audio-only V1).

---

## 1. Screen Inventory

### 1.1 `SplashView` (`BTDTApp.swift`)
- **Purpose:** Branded launch splash shown for 2.5s when signed out (auto-dismissed immediately if `isSignedIn == true`, or on tap).
- **Elements:**
  - `AltiqBackground` (obsidian base, 3 layered mountain silhouettes, crimzon radial sunrise glow, dark linear gradient).
  - Rounded-square app mark container (`88x88`, black fill, white 22% border, crimzon shadow) containing `BTDTLogoMark(size: 36)`.
  - Monospace eyebrow: `"30+ GLOBAL CAMPUSES · 840+ VERIFIED PEERS"`.
  - Headline: `"Find your student buddy before you move abroad."`
  - Subtitle: `"Real seniors from your home country already at campus."`
- **States:** Static display; no loading/error/empty states.
- **Navigation:** Fades out (`0.4s` easeOut) to `AuthView` (if signed out) or authenticated root.

### 1.2 `AuthView` (`AuthView.swift`)
- **Purpose:** Email/password sign-in and sign-up, plus Google and Apple OAuth entry points.
- **Elements (Sign In mode):**
  - Top bar: `BTDTLogoMark(size: 20)` + `"Log in"` title.
  - Hero icon (`BTDTLogoMark(size: 24)` with crimzon blur glow), `"Welcome back!"`, subtitle.
  - Capsule `Email address` field (`keyboardType: .emailAddress`), capsule `Password` `SecureField`/`TextField` with eye toggle.
  - Inline red error banner (`exclamationmark.triangle.fill` + `errorMessage`).
  - Full-width crimzon capsule CTA `"Log in →"`.
  - Divider `"or continue with"`, Google capsule button, native `SignInWithAppleButton(.continue)`.
  - Mode switch link: `"Don't have an account? Sign up"`.
- **Elements (Sign Up mode):**
  - Top bar: circular back arrow button (`mode = .signIn`) + `"Sign up"` title.
  - `"Create account"` + subtitle.
  - `First name` & `Last name` capsule fields (side by side).
  - `From` country `Picker` (all ISO 2-letter regions).
  - `Email address` capsule field.
  - `Set password` field with eye toggle + 4-bar password strength indicator (`Weak` / `Strong`).
  - `Confirm password` field.
  - Terms & Privacy Policy checkbox (`"I agree to the Terms & Privacy Policy"`).
  - `"Create account →"` CTA, Google & Apple buttons, `"Already have an account? Log in"`.
- **OAuth Sheet (`oauthProvider != nil`):**
  - `"Sign up with <Provider>"`, `Full Name` field, email field, `"Continue →"` button (disabled until email regex passes), `"Cancel"` toolbar button.
- **States:**
  - *Loading:* None in iOS (required in Flutter).
  - *Error:* Client-side validation message (`errorMessage`).
  - *Success:* Sets `isSignedIn = true` and routes via root gate.
- **Navigation:** Root gate routes to `RoleGateView` (if `userRole.isEmpty`), `MentorVerifyView`, `StudentOnboardingView`, `MentorView`, or `ContentView`.

### 1.3 `RoleGateView` (`AuthView.swift`)
- **Purpose:** First-time role selection between Incoming Student and Mentor.
- **Elements:**
  - Header: `BTDTLogoMark(size: 20)`, `"Choose Your Workspace"`, `"Sign Out"` button.
  - Prompt: `"Are you an incoming international student, or a BTDT mentor?"`
  - Card 1 (`INCOMING STUDENT`): `"I am moving abroad to study"` + dynamic route preview (`homeCountry` → `targetUniversity`).
  - Card 2 (`MENTOR`): `"Been There, Done That Mentor"` + `.edu` / Student ID verification prompt.
- **States:** Static selection.
- **Navigation:** Tapping Student sets `userRole = "student"` → `StudentOnboardingView`; tapping Mentor sets `userRole = "mentor"` → `MentorVerifyView`; `"Sign Out"` → `AuthView`.

### 1.4 `MentorVerifyView` (`AuthView.swift`)
- **Purpose:** Collect mentor origin/campus, spoken languages, academic email, Student ID document, and Safe Student Protocol consent.
- **Elements:**
  - Top bar: `"← Back"` (clears `userRole`), `"MENTOR VERIFICATION"`.
  - `"Verify your campus status"` + subtitle.
  - `Home Country` & `Host University` pickers (hardcoded 10 countries, 9 universities).
  - `LANGUAGES YOU KNOW` card: text input + `"Add"` button + horizontal suggestion chips + removable selected language pills.
  - `UNIVERSITY EMAIL (.EDU / .DE / .AC)` text field.
  - Dashed/solid upload card (`"Tap to scan Student ID or enrollment doc"` / `"Student_ID_Enrollment.pdf attached"`).
  - `Toggle`: Safe Student Protocol agreement.
  - Inline error text + `"Enter Mentor Studio →"` button.
- **States:**
  - *Error:* Inline red text for invalid academic email, missing ID attachment, or unaccepted protocol.
  - *Success:* Sets `mentorVerified = true` → `MentorView`.
  - *Loading / Pending Review:* Missing in iOS (V1 Flutter must support pending admin/domain verification state).
- **Navigation:** `"← Back"` → `RoleGateView`; submit → `MentorView`.

### 1.5 `StudentOnboardingView` (`AuthView.swift`)
- **Purpose:** Collect or edit student avatar, bio, home country, target country, target university (or Undecided), and application stage.
- **Elements:**
  - Top bar: `"< Back"` (hidden when `isEditingProfile == true`), badge `"ONBOARDING"` or `"MY PROFILE"`.
  - Profile card: `PhotosPicker` circular avatar with `"Edit"` pill, user name, current stage badge, multi-line `About you` field.
  - Route card: `FROM` country menu, arrow icon, `PLANNING TO GO` country menu (11 countries from `UniversityCatalog.countries`), `UNIVERSITY` menu (filtered by country) or `"Undecided · Exploring <Country>"` + `"Undecided"`/`"Pick Uni"` toggle pill.
  - `CURRENT STAGE` 3-pill selector: `Offer Letter` (`"Offer Letter Received"`), `Applying`, `Exploring` (`"Just Exploring"`).
  - Primary crimzon capsule CTA: `"Continue →"` (onboarding) or `"Save Profile →"` (editing).
  - Destructive `"Sign Out"` button (only when `isEditingProfile == true`).
- **States:** Static form; no loading/error states in iOS.
- **Navigation:** Onboarding `"Continue"` → `ContentView`; Edit `"Save Profile"` / `"Done"` dismisses sheet; `"Sign Out"` → `AuthView`.

### 1.6 `ContentView` (Student Shell — `ContentView.swift`)
- **Purpose:** Root tab container for students (and admins) with floating glass capsule dock.
- **Elements:**
  - Active tab body (`HomeView`, `PeersView`, `ChatView`, `KitView`, `SessionsView`, and conditionally `AdminView` if `supabase.currentRole == "admin"`).
  - Floating bottom capsule dock (hidden when `store.isInChatThread == true`) with icon + label per tab and crimzon unread dot on `Chat` tab.
- **Navigation:** Switches `store.selectedTab` (`0`–`5`).

### 1.7 `HomeView` (`HomeView.swift`)
- **Purpose:** Student dashboard showing route summary, stage-aware next milestone, recent mentor chats, quick facts, and Safe-Chat banner.
- **Elements:**
  - Top bar: `BTDTLogoMark`, `"BTDT"`, tappable profile pill (name, `homeCountry → destinationLabel`, avatar) opening `StudentOnboardingView(isEditingProfile: true)` sheet.
  - Route Hero Card: stage pill, live `"X Mentors Online"` green dot, `FROM` → airplane → `DESTINATION` (uni + country), optional 2-line bio, `"Ask a Senior"` CTA (`selectedTab = 2`), `"My Sessions (N)"` button (`selectedTab = 4`).
  - `NEXT MILESTONE` card: stage-dependent title/subtitle + `"Book 15-min Mentor Call →"` (`selectedTab = 4`).
  - `Recent Mentor Activity`: `"Open Chat"` button + up to 2 recent `store.threads` cards (tapping switches to `selectedTab = 2`).
  - `<Country> Quick Facts`: 3 cards (`LIVING: €950/mo`, `INTAKE: Oct / Apr`, `HOUSING: 8w prior`).
  - `Protected Safe-Chat` info banner.
- **States:** No loading/empty/error states in iOS.
- **Navigation:** Profile sheet, Chat tab (`2`), Sessions tab (`4`).

### 1.8 `PeersView` (`PeersView.swift`)
- **Purpose:** Browse and filter route-matched mentors, view mentor profiles, or start a booking/chat.
- **Elements:**
  - Segmented filter: `"All"` / `"Top Aura"`.
  - Route header (`homeCountry → destination`) + `"N mentors"` count.
  - Mentor cards: avatar + online green dot, name, degree + year, Aura score (`"99 Aura"`), reply time (`"~9m"` or `"Offline · 2h ago"`), 1-line bio, `"Message"` button, `"Book Session"` button, languages list.
  - Toolbar: leading `BTDTLogoMark` (goes to Home), trailing `"N Online"` indicator.
- **States:**
  - *Note:* `searchText` state exists in code (`PeersView.swift:11`) and filters `filteredPeers`, but no search bar UI is rendered. No loading/empty/error states.
- **Navigation:** Tap card → `MentorDetailSheet`; `"Message"` → `selectedTab = 2`; `"Book Session"` → `BookSessionSheet`.

### 1.9 `MentorDetailSheet` (`PeersView.swift`)
- **Purpose:** Full mentor profile bottom sheet (medium/large detents).
- **Elements:** Avatar (`64x64`), name, degree + year, Aura + avg reply time, `ABOUT` card, `LANGUAGES & AVAILABILITY` card (uses `formattedAvailabilityForMentee`), `"Message"` button, `"Book Session"` button, `"Done"` toolbar button.
- **Navigation:** `"Message"` → closes sheet & goes to Chat tab; `"Book Session"` → closes sheet & opens `BookSessionSheet`; `"Done"` → dismisses.

### 1.10 `BookSessionSheet` (`PeersView.swift`)
- **Purpose:** Select a session tier and time slot and confirm booking.
- **Elements:** Mentor header, `SESSION TYPE` radio cards (`"Async Q&A (€15)"`, `"1-on-1 Video Call (€25)"`, `"Airport Concierge (€80)"`), `TIME SLOT` 3-pill selector (`"<Day1> · <Start>"`, `"<Day2> · <Start+2h>"`, `"Next Available"`), `"Confirm Booking"` CTA, `"Cancel"` toolbar button.
- **States:** Instant local append to `store.sessions`; no payment flow or loading/error state.
- **Navigation:** Confirm → dismisses sheet and switches to Sessions tab (`selectedTab = 4`).

### 1.11 `ChatView` & `ChatThreadView` (`ChatView.swift`)
- **Purpose:** List of active student–mentor threads (`ChatView`) and protected 1-on-1 messaging (`ChatThreadView`).
- **Elements (`ChatView`):**
  - List of `store.threads` (initial circle avatar, peer name, last timestamp, 1-line last message).
  - Toolbar: leading `BTDTLogoMark`, trailing `"Safe-Chat"` shield badge.
- **Elements (`ChatThreadView`):**
  - Scrollable message bubbles (crimzon for `isFromMe`, `cardSurface` for peer; supports text, inline image thumbnail, and PDF attachment card).
  - Red `blockedWarning` banner when contact info is detected.
  - Composer capsule: `+` menu (`"Photo from Gallery"`, `"Attach PDF"`), `TextField`, send arrow button.
  - Toolbar: trailing shield button opening `"Safe Student Protocol"` alert (`"I Accept"` / `"No"`).
  - Full-screen image preview cover (`PreviewImageItem`).
- **States:** Empty `Text` if no messages; contact-block warning banner; no loading/network error states.
- **Navigation:** `ChatView` row → pushes `ChatThreadView` (sets `isInChatThread = true` to hide bottom dock); declining Safe Student Protocol alert dismisses `ChatThreadView`.

### 1.12 `KitView` & `KitZoneDetailView` (`KitView.swift`)
- **Purpose:** 4-phase relocation checklist overview (`KitView`) and per-phase interactive task list (`KitZoneDetailView`).
- **Elements (`KitView`):**
  - Header banner: `"Personalized for <homeCountry> → <targetUniversity>"`.
  - 4 phase rows (`KitPhase.allCases`) with colored icon box, phase title, subtitle, and `done/total` capsule badge.
  - Toolbar: `BTDTLogoMark`, `"X/Y Done"` counter.
- **Elements (`KitZoneDetailView`):**
  - Checkable task rows: circle/checkmark icon, title (strikethrough when done), `mentorNote`, `updatedByMentor`.
  - `"Add Custom / Mentor Task"` section with text field + `"Add"` button.
- **Navigation:** Tapping a phase pushes `KitZoneDetailView`.

### 1.13 `SessionsView` (`SessionsView.swift`)
- **Purpose:** View upcoming and active booked sessions.
- **Elements:** List of `store.sessions` showing `peerName`, `status` (`"Confirmed"`, `"In Progress"`), `type`, `dateLabel`; toolbar shows `"N Active"`.
- **States:** No empty state, no loading/error states, rows are non-interactive.
- **Navigation:** Leading `BTDTLogoMark` → Home tab.

### 1.14 `AdminView` (`AdminView.swift`)
- **Purpose:** Approve/reject pending user profiles (or promote to verified mentor) and approve/reject peer group join requests.
- **Elements:**
  - Warning banner if `!SupabaseConfig.isConfigured`.
  - Optional `statusMessage` banner.
  - `Pending Students & Mentors (N)` list with `"Approve"`, `"Approve as Mentor"`, `"Reject"` buttons.
  - `Pending Group Join Requests (N)` list with `"Approve"`, `"Reject"` buttons.
  - Refresh toolbar button (`arrow.clockwise`).
- **States:** Empty text (`"No pending approvals"`, `"No pending group requests"`), error message in `statusMessage`, `isLoading` tracked in state (not rendered in UI).
- **Navigation:** Top-level tab (`selectedTab == 5`) when `supabase.currentRole == "admin"`.

### 1.15 `MentorView` & Tabs (`MentorView.swift`)
- **Purpose:** Mentor Studio with 4-tab floating dock (`Chat`, `Requests`, `Earnings`, `Profile`) and shared `MentorTopBar`.
- **`MentorTopBar`:** Leading Online/Offline toggle pill; trailing Bell notifications button (opens `Notifications` sheet listing `store.mentorRequests`) + optional `"Sign Out"` button (on Profile tab).
- **`MentorMenteesTab`:** `"Add Custom Checklist Item"` button (opens `New Checklist Item` sheet: Mentee picker, Phase picker, Title, Note, `"Send to Mentee Checklist"`), plus list of `store.mentorThreads` navigating to `ChatThreadView`.
- **`MentorRequestsTab`:** Filter pills (`"All"`, `"Pending"`, `"Accepted"`), boarding-pass style request cards (avatar, student name, route, tier badge, dashed divider, quote topic, slot, `"Decline"` / `"Accept"` buttons or status indicator).
- **`MentorEarningsTab`:** Payout hero card (`"PAYOUT BALANCE"`, `"Stripe Instant"`, `"€460.00"`, `"24 sessions"` → opens `Verified Sessions` sheet), and 3 `ServiceToggleCard`s (`Async Q&A €15`, `1-on-1 Video Call €25`, `Airport Pickup Add-On +€40`).
- **`MentorProfileTab`:**
  - `Profile & About Me` (photo picker, name, lock icon, `ShareLink`, Aura `99/100` button → `Aura` reviews sheet, availability summary, online status, editable bio).
  - `Origin & Campus` (view/edit home country, study country, host university with `uni_*` crest image, degree/year).
  - `Languages Known` (view/edit chips with autocomplete).
  - `Availability & Calendar` row → `Availability` sheet (weekday toggles `Mon`–`Sun`, From/To `DatePicker`s, `"Show as Online"` toggle, `"Sync Apple Calendar"` toggle).

---

## 2. User Flows

### 2.1 Incoming Student Flow
1. **Launch:** `SplashView` (2.5s or tap) → `AuthView` (if signed out).
2. **Authenticate:** Sign in with email/password, Sign up (name, home country, email, password, terms), Google, or Apple.
3. **Select Role:** `RoleGateView` → tap **Incoming Student**.
4. **Onboard:** `StudentOnboardingView` → upload optional avatar, write short bio, pick `FROM` country, `PLANNING TO GO` country, `UNIVERSITY` (or toggle `Undecided`), choose stage (`Offer Letter` / `Applying` / `Exploring`), tap **Continue**.
5. **Explore Dashboard (`HomeView`):** View route card, stage-based next milestone, recent mentor messages, quick facts; tap profile pill anytime to edit profile or sign out.
6. **Find & Book a Mentor (`PeersView`):** Filter `All` / `Top Aura`, tap a mentor card to inspect `MentorDetailSheet`, tap **Book Session** → pick tier + time slot in `BookSessionSheet` → **Confirm Booking** → lands on `SessionsView`.
7. **Safe-Chat (`ChatView` → `ChatThreadView`):** Accept Safe Student Protocol alert on first entry → send text, photos, or PDFs (contact info is blocked client-side and must be enforced server-side in V1).
8. **Relocation Kit (`KitView` → `KitZoneDetailView`):** Browse 4 phases, check off items, add custom tasks, and read mentor notes.

### 2.2 Mentor Flow
1. **Launch & Auth:** `SplashView` → `AuthView` → `RoleGateView` → tap **Mentor**.
2. **Verify Campus Status (`MentorVerifyView`):** Choose Home Country & Host University, add spoken languages, enter academic email (`.edu` / `.ac.` / `.de` / `.uk`), attach Student ID / enrollment doc, accept Safe Student Protocol → **Enter Mentor Studio**.
3. **Manage Availability & Profile (`MentorProfileTab`):** Edit bio, origin/campus/degree, languages, avatar, and open `Availability` sheet to set days/hours, online status, and calendar sync.
4. **Handle Requests (`MentorRequestsTab`):** Filter `All` / `Pending` / `Accepted`; **Accept** or **Decline** incoming student requests.
5. **Chat & Customize Kits (`MentorMenteesTab`):** Open `ChatThreadView` with mentees (same Safe-Chat rules) or open **Add Custom Checklist Item** sheet to push tailored tasks to a mentee's Relocation Kit.
6. **Track Earnings & Toggle Services (`MentorEarningsTab`):** View payout balance & verified sessions breakdown; toggle which service tiers are bookable.

### 2.3 Admin Flow (`AdminView`)
1. Sign in with an account whose `profiles.role = 'admin'` in Supabase.
2. Open the **Admin** tab (`selectedTab = 5`).
3. Review pending student/mentor profiles (**Approve**, **Approve as Mentor** which sets `edu_verified = true`, or **Reject**) and pending `group_memberships` (**Approve** / **Reject**).

---

## 3. Data Models (Current Swift App)

### `Peer` (`Models.swift`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `UUID` | Generated client-side (`UUID()`) |
| `name` | `String` | Full name |
| `degree` | `String` | e.g. `"M.Sc. Computer Science"` |
| `year` | `String` | e.g. `"Year 2 · TU Munich"` |
| `languages` | `[String]` | Spoken languages |
| `replyMinutes` | `Int` | Average reply time in minutes |
| `aura` | `Int` | Score (0–100) |
| `isOnline` | `Bool` | Live online status |
| `bio` | `String` | Short bio |

### `ChatMessage` (`Models.swift`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `UUID` | Generated client-side |
| `text` | `String` | Message body |
| `isFromMe` | `Bool` | Sender flag |
| `timestamp` | `String` | Display label (e.g. `"9:41 AM"`, `"Now"`) |
| `imageData` | `Data?` | In-memory image bytes |
| `pdfName` | `String?` | Attached PDF filename |

### `ChatThread` (`Models.swift`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `UUID` | Generated client-side |
| `peer` | `Peer` | Conversation counterpart |
| `messages` | `[ChatMessage]` | Ordered messages |
| `unread` | `Bool` | Unread badge flag |

### `KitTask` & `KitPhase` (`Models.swift`, `Codable`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `UUID` | Default `UUID()` |
| `phase` | `KitPhase` | Enum: `.preArrival`, `.essentials`, `.dayOne`, `.postArrival` |
| `title` | `String` | Task title |
| `subtitle` | `String` | Task summary |
| `updatedByMentor` | `String` | Attribution string |
| `mentorNote` | `String` | Guidance note |
| `isDone` | `Bool` | Default `false` |
| `decision` | `String` | `"pending"`, `"accepted"`, `"declined"` (unused in UI) |
| `recipientEmail` | `String` | Target mentee email (unused in filtering) |

### `UniversityOption` (`Models.swift`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `String` | Slug matching `uni_<id>` asset (30 universities) |
| `name` | `String` | Display name |
| `country` | `String` | One of 11 countries |

### `SessionBooking` (`Models.swift`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `UUID` | Client-generated |
| `peerName` | `String` | Mentor name |
| `type` | `String` | Tier name |
| `dateLabel` | `String` | Display slot string |
| `status` | `String` | e.g. `"Confirmed"`, `"In Progress"` |

### `MentorRequest` (`Models.swift`)
| Field | Type | Notes |
| :--- | :--- | :--- |
| `id` | `UUID` | Client-generated |
| `studentName` | `String` | Student name |
| `route` | `String` | e.g. `"India → TU Munich"` |
| `tier` | `String` | e.g. `"€25 Call"` |
| `topic` | `String` | Student note |
| `status` | `String` | `"pending"`, `"accepted"`, `"declined"` |

### `RemoteProfile` & `RemoteGroupMembership` (`SupabaseService.swift`)
- `RemoteProfile`: `id: String`, `email: String`, `full_name: String`, `role: String`, `status: String`, `home_country: String?`, `target_country: String?`, `target_university: String?`, `edu_verified: Bool?`.
- `RemoteGroupMembership`: `id: String`, `group_id: String`, `user_id: String`, `status: String`.

---

## 4. Business Rules (Flutter V1)

1. **V1 Pricing Tiers:**
   - **Async Q&A:** `€15` (text/attachment Q&A thread).
   - **1-on-1 Voice Call:** `€25` (30-min audio-only LiveKit session via `CallService`). *(Note: iOS called this "1-on-1 Video Call"; Flutter V1 is audio-only.)*
   - **Airport Concierge (`€80` / `+€40` add-on in iOS):** **Deferred to V1.1** — do not expose as a bookable/payable tier in V1.
2. **Aura Score Inputs:**
   - Displayed as `0–100` (e.g. `99/100 · Very Good Aura`).
   - V1 backend must compute Aura server-side (via Edge Function / DB trigger, never client-writable) from: completed verified sessions, post-session mentee ratings (1–10 scale as seen in `auraReviews`), average response time (`reply_minutes`), and accepted vs. declined/expired requests.
3. **Chat Protection Rules (Safe-Chat):**
   - Users must accept the **Safe Student Protocol** before sending/viewing messages in a thread.
   - Block messages containing:
     - Off-platform app/email provider keywords: `whatsapp`, `telegram`, `instagram`, `snapchat`, `signal`, `gmail`, `yahoo`, `outlook` (case-insensitive).
     - Email addresses and `@username` handles (while allowing standalone `"@"` prepositions such as `"meet @ 5"`).
     - Phone numbers (`7+` digits, including formatted numbers).
   - **V1 Requirement:** Enforce this **both** in Flutter UI (instant warning) **and** in a Supabase Edge Function / DB trigger before inserting into `chat_messages` so clients cannot bypass it.
   - Attachments: Images and PDFs only, stored in private `chat-attachments` bucket and accessed via short-lived signed URLs.
4. **Relocation Kit Phases & Checklist Items:**
   - 4 fixed phases (`KitPhase`):
     1. `1. Pre-Arrival & Applying` (Documents, Proof of Funds, Visa Interview)
     2. `2. Essentials & Packing` (Packing & shopping list)
     3. `3. Post-Landing Setup` (eSIM/SIM, Airport-to-Campus Transit, Student Bank Account)
     4. `4. Post-Arrival Essentials` (Public Health Insurance, City Registration, Residence Permit & Student ID)
   - Country-specific defaults exist for `Poland`, `United Kingdom`, `United States`, `Netherlands`, and a generic fallback (plus Germany-specific defaults in `Models.swift`).
   - Mentors can add custom tasks for a specific mentee; students can toggle completion (`is_done`) and add personal custom tasks.
5. **Mentor University-Domain Verification Rules:**
   - iOS checks `email.hasSuffix(".edu") || email.contains(".ac.") || email.hasSuffix(".de") || email.hasSuffix(".uk")` (too permissive—allows `gmail.de`).
   - **V1 Rule:** Each row in `universities` has `allowed_domains text[]` (e.g. `['tum.de', 'mytum.de']`). Mentor verification checks the university email domain against `universities.allowed_domains`, sends an OTP/verification email via Supabase Auth or Edge Function, and requires Student ID/enrollment upload to private Storage + admin approval (`edu_verified = true`).
6. **Availability Rules:**
   - Mentors select available weekdays (`Mon`–`Sun`), local `start_time` and `end_time`, `is_online` toggle (updating `last_online_at` when going offline), and optional calendar sync flag.
   - Mentees see mentor availability converted to their home-country timezone (`formattedAvailabilityForMentee`).

---

## 5. Hardcoded, Faked, `@AppStorage`-Only & No-Op Audit

| Area | What is Hardcoded / Faked / Local-Only | No-Op / Broken UI |
| :--- | :--- | :--- |
| **Auth (`AuthView.swift`)** | `submitSignIn` & `submitSignUp` never call Supabase Auth; hardcoded backdoors (`1`/`1` → Admin, `2`/`3`/`4` → mock mentees); `registeredEmails` stored in `@AppStorage`. | Google OAuth button opens a fake name/email sheet; `acceptedTerms` checkbox is **ignored** in `submitSignUp()`. |
| **Mentor Verification (`AuthView.swift`)** | `universities` picker has only 9 hardcoded unis (instead of 30); `idUploaded` is a boolean toggle (`idUploaded.toggle()`). | No real file/camera picker, no Storage upload, no email OTP check. |
| **Mentors Directory (`PeersView.swift`)** | `routePeers` generates 3 hardcoded fake mentors per `homeCountry`. | `searchText` state & filter exist, **but there is no search input UI**; `"Message"` button only switches to tab 2 without opening that mentor's thread. |
| **Booking & Sessions (`PeersView.swift`, `SessionsView.swift`)** | `BookSessionSheet` slots are generated from `store.mentorStartTime` + `store.availableDays`; `store.sessions` is in-memory only (lost on restart). | No payment step; `SessionsView` rows have no tap action (no join call, cancel, or chat link). |
| **Home (`HomeView.swift`)** | Quick Facts (`€950/mo`, `Oct / Apr`, `8w prior`) are hardcoded for all countries. | `QuickTile` struct (`HomeView.swift:293`) is defined and never used. |
| **Chat (`ChatView.swift`)** | `store.threads` and `store.mentorThreads` are seeded in `BTDTStore.init()` and kept in memory only (lost on restart); images/PDFs are not uploaded. | Tapping a PDF bubble does nothing; no realtime sync. |
| **Relocation Kit (`KitView.swift`, `Models.swift`)** | Default tasks come from `defaultKitTasks`; custom tasks save to `UserDefaults` (`btdt_custom_kit_tasks`). | `recipientEmail` and `decision` on `KitTask` are never used to filter or accept/decline tasks on the student side. |
| **Mentor Studio (`MentorView.swift`)** | `€460.00`, `24 sessions`, `completedPayouts`, `Aura 99/100`, and `auraReviews` are hardcoded. | `Stripe Instant` is a static label; `ServiceToggleCard` toggles (`acceptAsync`, `acceptCalls`, `acceptPickup`) don't affect student booking; `"Sync Apple Calendar"` toggle does nothing; `ShareLink` points to non-existent `btdt.app/mentor/...`; `universityAsset(for:)` is unused. |
| **Supabase (`SupabaseService.swift`)** | `SupabaseConfig` reads env vars with placeholder defaults; only `AdminView` calls `SupabaseService`. | `accessToken` and `currentUserId` are never set because auth is local-only. |

---

## 6. Known Bugs (Including Open GitHub Issue)

- **GitHub Issue #1 (Open):** [`"grade the homework"`](https://github.com/sarthakmalla/btdt-ios/issues/1) — opened 2026-12-02 by `sarthakmalla`, body: `"@hasparus pls grade it"`, status: Backlog.
- **Admin Tab Unreachable:** `ContentView.swift:16` checks `supabase.currentRole == "admin"`, which defaults to `"student"` and is never updated by `AuthView` (`store.isAdmin = true`).
- **Academic Email Check Bypass:** `isAcademicEmail` (`AuthView.swift:639`) accepts any `.de` or `.uk` address (e.g. `user@gmail.de`).
- **Missing Terms Validation:** `submitSignUp()` (`AuthView.swift:76`) never checks `acceptedTerms`.
- **Custom Kit Tasks Not Loaded on Init:** `BTDTStore.init()` (`Models.swift:331`) sets `kitTasks = Self.defaultKitTasks(...)` without prepending `Self.loadCustomKitTasks()`.
- **Overly Broad `@` Block in Chat:** `containsPersonalContact` (`ChatView.swift:76`) blocks any `@` character (even `"meet @ library"`).
- **Admin Silent Network Failures & Missing Loading UI:** `AdminView.swift` tracks `isLoading` without rendering a spinner, and `SupabaseService.swift` does not validate HTTP status codes before decoding.
- **RLS Security Holes in `docs/supabase_schema.sql`:**
  - `profiles` UPDATE policy allows any user to update their own `role`, `status`, `aura`, `edu_verified`, and `is_online`.
  - `bookings` INSERT/UPDATE policies allow clients to set arbitrary `price_eur` and `status` without payment.
  - `chat_messages` INSERT policy checks `sender_id = auth.uid()` without verifying the user belongs to `thread_id`.

---

## 7. Visual Assets in Use & Keep/Replace Plan

- **Colors (`BTDTApp.swift:55-60`):**
  - `obsidian`: `#141213` (app background) — **Keep**
  - `cardSurface`: `#1C1C1E` (cards, inputs, floating dock) — **Keep**
  - `crimzon`: `#FF5A2E` (primary brand accent, CTAs, active tabs) — **Keep**
  - `crimzonDeep`: `#3A1A12` (radial glow & hero card gradient) — **Keep**
  - Semantic: `.green` (online/verified/done), `.red` (errors/offline/sign-out), `.orange`/`.blue` (kit phases). — **Keep via design tokens**
- **Typography:** System SF Pro (`.rounded` for large display titles like `"Welcome back!"`, `.monospaced` for eyebrows/badges/codes/numbers, default sans for body). — **Keep hierarchy via Flutter `TextTheme` tokens.**
- **Images (`BTDT/Assets.xcassets`):**
  - `AppIcon.png` — **Keep**
  - `mountain_far.png`, `mountain_mid.png`, `mountain_fg.png` (Altiq layered background) — **Keep**
  - 30 university crests (`uni_asu.png` through `uni_yale.png`) — **Keep** (bundle in Flutter `assets/images/universities/`).
- **Icons:** SF Symbols throughout (e.g. `house.fill`, `person.2.fill`, `bubble.left.and.bubble.right.fill`, `briefcase.fill`, `calendar`, `shield.checkered`, `airplane`, `sparkles`, `checkmark.seal.fill`). — **Replace** with consistent Flutter icon set (e.g. `lucide_icons` or `cupertino_icons` / Material Symbols) in `lib/core/design`.

---

## 8. Proposed Postgres Data Model & RLS Outline

All schema changes live in `supabase/migrations/`. RLS is **ON** for every table. Sensitive writes (`role`, `status`, `edu_verified`, `aura`, `payments`, `bookings.status`, `chat_messages` insert, `bans`) happen **only** via Edge Functions (`service_role`) or `SECURITY DEFINER` functions.

| Table | Key Columns | Indexes |
| :--- | :--- | :--- |
| `universities` | `id text PK`, `name text`, `country text`, `crest_code text`, `asset_key text`, `allowed_domains text[] not null`, `quick_facts jsonb` | `(country)`, GIN on `allowed_domains` |
| `profiles` | `id uuid PK FK auth.users`, `email text`, `full_name text`, `role text ('student','mentor','admin')`, `status text ('pending','approved','rejected','banned')`, `home_country text`, `target_country text`, `university_id text FK universities`, `university_undecided bool`, `student_stage text`, `degree text`, `year text`, `bio text`, `languages text[]`, `aura int`, `reply_minutes int`, `is_online bool`, `last_online_at timestamptz`, `edu_email text`, `edu_verified bool`, `id_doc_path text`, `avatar_url text`, `safe_protocol_accepted_at timestamptz`, `created_at timestamptz` | `(role, status, home_country, university_id)`, `(aura desc)` |
| `mentor_availability` | `mentor_id uuid PK FK profiles`, `available_days text[]`, `start_minute int`, `end_minute int`, `timezone text`, `date_overrides jsonb`, `accept_async bool`, `accept_calls bool`, `calendar_connected bool`, `updated_at timestamptz` | PK on `mentor_id` |
| `bookings` | `id uuid PK`, `student_id uuid FK profiles`, `mentor_id uuid FK profiles`, `tier text ('async_qa','voice_call')`, `price_eur int`, `status text ('pending_payment','pending_mentor','confirmed','declined','completed','cancelled')`, `topic text`, `scheduled_at timestamptz`, `created_at timestamptz` | `(student_id, created_at desc)`, `(mentor_id, status)` |
| `payments` | `id uuid PK`, `booking_id uuid unique FK bookings`, `student_id uuid FK profiles`, `mentor_id uuid FK profiles`, `provider text ('stripe')`, `provider_payment_intent_id text unique`, `amount_eur int`, `platform_fee_eur int`, `mentor_payout_eur int`, `status text ('requires_payment','succeeded','refunded','failed')`, `created_at timestamptz` | `(mentor_id, status)`, `(provider_payment_intent_id)` |
| `call_rooms` | `id uuid PK`, `booking_id uuid unique FK bookings`, `room_name text unique`, `status text ('scheduled','active','ended')`, `started_at timestamptz`, `ended_at timestamptz`, `student_joined_at timestamptz`, `mentor_joined_at timestamptz`, `duration_seconds int` | `(booking_id)` |
| `chat_threads` | `id uuid PK`, `student_id uuid FK profiles`, `mentor_id uuid FK profiles`, `last_message_at timestamptz`, `created_at timestamptz`, `unique(student_id, mentor_id)` | `(student_id, last_message_at desc)`, `(mentor_id, last_message_at desc)` |
| `chat_messages` | `id uuid PK`, `thread_id uuid FK chat_threads`, `sender_id uuid FK profiles`, `body text`, `attachment_path text`, `attachment_type text ('image','pdf')`, `attachment_name text`, `created_at timestamptz` | `(thread_id, created_at asc)` |
| `kit_tasks` | `id uuid PK`, `student_id uuid FK profiles`, `mentor_id uuid FK profiles nullable`, `phase text`, `title text`, `subtitle text`, `mentor_note text`, `is_done bool`, `is_custom bool`, `created_at timestamptz` | `(student_id, phase)` |
| `reviews` | `id uuid PK`, `booking_id uuid unique FK bookings`, `student_id uuid FK profiles`, `mentor_id uuid FK profiles`, `score int (1..10)`, `comment text`, `created_at timestamptz` | `(mentor_id, created_at desc)` |
| `peer_groups` & `group_memberships` | `peer_groups(id, name, university_id, home_country)`, `group_memberships(id, group_id, user_id, status, reviewed_by, created_at, unique(group_id, user_id))` | `(group_id, status)`, `(user_id)` |
| `consents` | `id uuid PK`, `user_id uuid FK profiles`, `doc_type text ('terms','privacy','safe_chat')`, `doc_version text`, `accepted_at timestamptz`, `ip_hash text`, `unique(user_id, doc_type, doc_version)` | `(user_id, doc_type)` |
| `reports` | `id uuid PK`, `reporter_id uuid FK profiles`, `reported_user_id uuid FK profiles`, `thread_id uuid FK chat_threads nullable`, `reason text`, `details text`, `status text ('open','reviewed','dismissed')`, `created_at timestamptz` | `(status, created_at desc)`, `(reported_user_id)` |
| `blocks` | `id uuid PK`, `blocker_id uuid FK profiles`, `blocked_id uuid FK profiles`, `created_at timestamptz`, `unique(blocker_id, blocked_id)` | `(blocker_id)` |
| `filter_violations` | `id uuid PK`, `user_id uuid FK profiles`, `thread_id uuid FK chat_threads`, `rule_triggered text`, `redacted_snippet text`, `created_at timestamptz` | `(user_id, created_at desc)` |
| `device_tokens` | `id uuid PK`, `user_id uuid FK profiles`, `platform text ('android','ios')`, `token text unique`, `updated_at timestamptz` | `(user_id)` |

### RLS Policy Outline
- **`universities`:** `SELECT` public/authenticated; writes admin-only.
- **`profiles`:** `SELECT` approved profiles (or own profile or `is_admin()`); `INSERT` own `id` with `role = 'student'` & `status = 'pending'` via trigger; `UPDATE` own safe fields only (`full_name`, `bio`, `home_country`, `target_country`, `university_id`, `languages`, `avatar_url`, `student_stage`, `safe_protocol_accepted_at`) — `role`, `status`, `aura`, `edu_verified`, `reply_minutes` locked to Edge Functions / `SECURITY DEFINER`.
- **`mentor_availability`:** `SELECT` authenticated; `INSERT`/`UPDATE` own `mentor_id = auth.uid()`.
- **`bookings` & `payments` & `call_rooms`:** `SELECT` participants (`student_id = auth.uid() or mentor_id = auth.uid()`) or `is_admin()`. All `INSERT`/`UPDATE` handled by Edge Functions (Stripe webhook, mentor accept/decline, call lifecycle).
- **`chat_threads` & `chat_messages`:** `SELECT` thread participants or `is_admin()`. `chat_messages` `INSERT` only via Edge Function (`send-message`) which enforces Safe-Chat rules and thread membership.
- **`kit_tasks`:** `SELECT` own tasks (`student_id = auth.uid()`) or matched `mentor_id = auth.uid()`; students can toggle `is_done` & insert personal tasks; mentors can insert tasks for mentees with an active booking/thread.
- **`reviews`:** `SELECT` authenticated; `INSERT` only via Edge Function after `booking.status = 'completed'`.
- **`consents`:** `SELECT`/`INSERT` own `user_id = auth.uid()` (immutable—no `UPDATE`/`DELETE`).
- **`reports`:** `INSERT` own `reporter_id = auth.uid()`; `SELECT`/`UPDATE` admin-only (`is_admin()`).
- **`blocks`:** `SELECT`/`INSERT`/`DELETE` own `blocker_id = auth.uid()`.
- **`filter_violations`:** `SELECT` admin-only (`is_admin()`); `INSERT` only via Edge Function (`send-message`).
- **`device_tokens`:** `SELECT`/`INSERT`/`UPDATE`/`DELETE` own `user_id = auth.uid()`.

---

## 9. Proposed Flutter Folder Structure & Package List

### Folder Structure
```text
lib/
  main.dart
  app.dart
  core/
    config/          # Env (--dart-define SUPABASE_URL, SUPABASE_ANON_KEY)
    design/          # Tokens (colors, typography, spacing, radii) & shared widgets
    l10n/            # ARB files (app_en.arb) & generated localizations
    router/          # go_router config & auth/role redirect guards
    services/        # Supabase client, PaymentService interface, CallService interface
    utils/           # Safe-Chat validator, timezone helpers, error mapper
  features/
    auth/            # data, domain, presentation (Splash, Auth, RoleGate, Onboarding, MentorVerify)
    home/            # data, domain, presentation (Student Home dashboard)
    mentors/         # data, domain, presentation (Directory, MentorDetail, BookSession)
    chat/            # data, domain, presentation (Threads, Safe-Chat, Attachments)
    kit/             # data, domain, presentation (4-Phase Relocation Kit)
    sessions/        # data, domain, presentation (Bookings & LiveKit audio call screen)
    mentor_studio/   # data, domain, presentation (Mentees, Requests, Earnings, MentorProfile)
    admin/           # data, domain, presentation (Approvals console)
supabase/
  migrations/        # Numbered SQL migrations + RLS policies
  functions/         # Deno TypeScript Edge Functions (stripe-checkout, stripe-webhook, send-message, livekit-token, verify-mentor, admin-actions)
test/
  ...                # Unit, widget, and repository tests
```

### Package List
| Package | One-Line Reason |
| :--- | :--- |
| `flutter_riverpod` | Reactive state management and dependency injection across features. |
| `go_router` | Declarative routing with auth, role, and onboarding redirect guards. |
| `supabase_flutter` | Supabase Auth, Postgres queries, Storage signed URLs, Realtime, and Edge Functions. |
| `flutter_localizations` & `intl` | ARB-based localization (English first) and date/currency/timezone formatting. |
| `flutter_stripe` | V1 Stripe PaymentSheet implementation behind the `PaymentService` interface. |
| `livekit_client` | V1 audio-only 1-on-1 voice calls behind the `CallService` interface. |
| `image_picker` | Selecting profile avatars and chat photos from camera/gallery. |
| `file_picker` | Selecting PDF documents for Safe-Chat attachments and mentor ID uploads. |
| `cached_network_image` | Efficient caching and loading/error placeholders for avatars and media. |
| `permission_handler` | Requesting microphone permission cleanly before LiveKit audio calls. |
| `drift` | Offline-first local SQLite persistence for the Relocation Kit checklist. |
| `flutter_lints` / `mocktail` | Strict static analysis (`flutter analyze`) and clean unit/widget mocking in tests. |
