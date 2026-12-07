# BTDT iOS — Exhaustive QA Audit Coverage Map

This file is the source-of-truth coverage checklist for the single-pass forensic QA audit of `/Users/sarthakmalla/.gemini/antigravity/scratch/btdt-ios`. Every item below was read, traced end-to-end, checked against the 9 audit categories and Step 5 self-challenge criteria, and verified after final fixes.

---

## 1. Repository Files & Folders
- [x] `BTDT.xcodeproj/project.pbxproj` (Targets, build configurations, Info.plist/entitlements keys, deployment target, Swift version)
- [x] `BTDT/Info.plist` (Custom URL scheme `btdt://`)
- [x] `BTDT/BTDT.entitlements` (Sign in with Apple entitlement)
- [x] `BTDT/Assets.xcassets/` (`AppIcon.appiconset`, `mountain_far/mid/fg`, 30 `uni_*.imageset` assets)
- [x] `BTDT/BTDTApp.swift` (`BTDTApp`, `AccountRestrictedView`, `AltiqBackground`, `BTDTLogoMark`, `SplashView`)
- [x] `BTDT/Models.swift` (`Peer`, `ChatMessage`, `ChatThread`, `KitTask`, `KitPhase`, `UniversityCatalog`, `SessionBooking`, `MentorRequest`, `BTDTStore`)
- [x] `BTDT/SupabaseService.swift` (`SupabaseConfig`, `TokenKeychain`, Remote DTOs, `WebAuthContextProvider`, `SupabaseService`)
- [x] `BTDT/AuthView.swift` (`AuthView`, `RoleGateView`, `MentorVerifyView`, `StudentOnboardingView`)
- [x] `BTDT/ContentView.swift` (`ContentView`, `LiquidGlassCapsuleModifier`, student floating dock)
- [x] `BTDT/HomeView.swift` (`HomeView`, `QuickFactCard`)
- [x] `BTDT/PeersView.swift` (`PeerFilter`, `ActivePeerSheet`, `PeersView`, `MentorDetailSheet`, `BookSessionSheet`)
- [x] `BTDT/ChatView.swift` (`ChatView`, `RemoteChatImage`, `PreviewImageItem`, `ChatThreadView`)
- [x] `BTDT/KitView.swift` (`KitView`, `KitZoneDetailView`)
- [x] `BTDT/SessionsView.swift` (`SessionsView`)
- [x] `BTDT/MentorView.swift` (`MentorTopBar`, `MentorVerificationCard`, `MentorView`, `MentorRequestsTab`, `MentorMenteesTab`, `MentorEarningsTab`, `ServiceToggleCard`, `MentorProfileTab`)
- [x] `BTDT/AdminView.swift` (`AdminSignedImage`, `AdminView`)
- [x] `docs/supabase_schema.sql` (Tables, columns, constraints, indexes/RLS policies, SQL triggers, storage buckets & storage RLS)
- [x] `docs/SERVER_SETUP.md` (Server setup steps & bucket visibility docs)
- [x] `docs/ADMIN_GUIDE.md` (Admin provisioning & workflow docs)
- [x] `docs/ROADMAP_AND_REQUIREMENTS.md` & `README.md` (Feature claims, setup notes, doc parity fixed for private `mentor-ids`)

## 2. Screens & Navigation Flows
- [x] Splash Overlay -> Root Routing Gate (`AuthView`, loading gate, `AccountRestrictedView`, `RoleGateView`, `MentorVerifyView`, `MentorView`, `StudentOnboardingView`, `ContentView`)
- [x] `AuthView` (Log In, Sign Up, Password Strength, Forgot Password sheet, Google OAuth, Apple Sign-In)
- [x] `RoleGateView` (Student vs Mentor role choice & Sign Out)
- [x] `StudentOnboardingView` (Onboarding & In-App Profile Editor, avatar picker, country/uni/undecided pickers, stage selector, bio)
- [x] `MentorVerifyView` (Home/host uni, languages, degree/bio, `.edu` check, Student ID upload, Safe Student Protocol toggle)
- [x] `ContentView` (5+1 Student/Admin Floating Tab Bar, Admin tab visibility & deep links)
- [x] `HomeView` (Header + avatar edit modal, route hero card, stage milestone, recent mentor chats, quick facts, Safe-Chat banner)
- [x] `PeersView` (Route-match scoring, search, Top Aura filter, mentor cards, `MentorDetailSheet`, `BookSessionSheet`, `PeerGroups` request/re-request/open)
- [x] `ChatView` & `ChatThreadView` (Thread list, Safe-Chat warning modal, polling, text/photo/PDF sending & attachment viewing, PII moderation)
- [x] `KitView` & `KitZoneDetailView` (4-phase progress cards, task completion toggle, swipe-delete custom tasks, student custom task creation)
- [x] `SessionsView` (Upcoming/active counts, cancellation flow)
- [x] `MentorView` (4 tabs: Chat + mentee checklist builder, Requests inbox + inline `MentorVerificationCard`, Earnings + service toggles + session ledger, Profile + editable sections + Aura sheet + Availability/Calendar sheet)
- [x] `AdminView` (Pending students/mentors + Student ID signed preview, pending group requests, peer group creation, all-users approve/promote/demote/reject)

## 3. Data Models & Persistence
- [x] `@AppStorage` keys & `UserDefaults` lifecycle (`signOut()` cleanup including per-user scoped `btdt_custom_kit_tasks_<uid>` & `_local` keys)
- [x] Auth token & credential persistence (`accessToken` / `refreshToken` migrated from `UserDefaults` into iOS Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`)
- [x] Local image files (`mentor_avatar.jpg`, `student_avatar.jpg`) & photo compression with safe directory fallback (`documentsDirectory`)
- [x] Deterministic UUID seeding & `KitTask` merge/persistence (`btdt_custom_kit_tasks_<uid>`, `btdt_thread_seen_counts`)
- [x] `UniversityCatalog` (30 campuses, 11 countries, asset names, crest codes, `HomeView.quickFacts` parity)

## 4. Supabase REST, Auth & Storage API Endpoints
- [x] Auth: `/auth/v1/token?grant_type=password`, `/auth/v1/signup`, `/auth/v1/recover`, `/auth/v1/authorize` + `/auth/v1/token?grant_type=pkce`, `/auth/v1/token?grant_type=id_token`, `/auth/v1/user`, `/auth/v1/token?grant_type=refresh_token`, `/auth/v1/otp`, `/auth/v1/verify`
- [x] REST `profiles`: `fetchMyProfile`, `fetchProfilesByIds`, `fetchPendingProfiles`, `fetchAllProfiles`, `fetchApprovedMentors`, `updateProfile`, `saveProfileDetails` (core + additive fallback)
- [x] REST `chat_threads` & `chat_messages`: `fetchChatThreads`, `createOrGetThread`, `fetchMessages`, `sendChatMessage`
- [x] REST `bookings`: `createBooking`, `fetchBookings`, `updateBookingStatus`
- [x] REST `kit_tasks`: `fetchKitTasks`, `upsertKitTask`, `toggleKitTask`, `createKitTask`, `deleteKitTask`
- [x] REST `peer_groups` & `group_memberships`: `fetchPeerGroups`, `createPeerGroup`, `fetchMyGroupMemberships`, `requestGroupJoin`, `fetchPendingGroupMemberships`, `updateGroupMembership`
- [x] Storage (`avatars`, `mentor-ids`, `chat-attachments`): `uploadAvatar`, `uploadStudentID`, `uploadChatAttachment`, `signedStorageURL`, `signedChatAttachmentURL`, `fetchAuthenticatedData`

## 5. External Services, Platform Permissions & End-to-End Journeys
- [x] `ASWebAuthenticationSession` (`btdt://auth-callback`) & `ASAuthorizationAppleIDCredential`
- [x] `PhotosPicker` (`NSPhotoLibraryUsageDescription`) & `.fileImporter` detached security-scoped PDF reads with 20 MB cap
- [x] End-to-End Flow 1: New Student Signup -> Email/OAuth -> Role Gate -> Onboarding -> Browse Mentors -> Chat + Attachments -> Kit -> Book Session -> Cancel/Logout
- [x] End-to-End Flow 2: New Mentor -> Role Gate -> Verification -> Pending Review -> Accept/Decline/Complete Booking -> Send Mentee Checklist Task -> Update Services & Availability -> Sign Out
- [x] End-to-End Flow 3: Admin Login -> Approve Mentor / Promote Student / Demote Mentor / Reject Account -> Create & Approve Peer Groups (`reviewed_by`) -> Switch Users Without Leakage
- [x] Step 5 Self-Challenge Pass (Concurrency refresh coalescing, Keychain token storage, detached I/O, force-unwrap removal, dead UI pruning, edge-case hardening)
