# BTDT ("Been There, Done That") — Design References & Token Guide

> **Sources Inspected:**
> - `sarthakmalla/btdt-alpha-upgraded`: `index.html` (Altiq website tokens), `app-demo/app.css` (iOS web clone tokens), `ref/auth.png`
> - `sarthakmalla/btdt-ios`: `BTDT/BTDTApp.swift`, `docs/screenshots/{login-iphone.png, onboarding-iphone.png, home-iphone.png, mentors-iphone.png}`

---

## 1. Monochrome + Crimzon Color Tokens

Both the website (`index.html`) and the mobile app (`app-demo/app.css`, `BTDTApp.swift`) share a strict dark-first monochrome foundation punctuated by a single warm orange-red accent (**Crimzon**).

| Token | Hex / Value | Role |
| :--- | :--- | :--- |
| `obsidian` / `--bg` | `#141213` | Primary app & page background |
| `surface` / `--bg-surface` | `#1B191A` (web) / `#1C1C1E` (app) | Cards, capsule inputs, sheets, floating dock |
| `well` / `--bg-well` | `#0F0E0F` | Recessed containers & route wells (`rgba(0,0,0,0.28)` in app) |
| `crimzon` / `--accent` | `#FF5A2E` | Primary CTAs, active tabs, eyebrows, links, unread dots |
| `crimzonLight` / `--accent-light` | `#FF8A55` | Subtle highlight / gradient accent |
| `crimzonTint` / `--accent-tint` | `rgba(255, 90, 46, 0.14–0.24)` | Active pill fills, hero card glow, badge backgrounds |
| `crimzonDeep` / `--accent-deep` | `#3A1A12` | Radial top sunrise glow & hero card gradient stop |
| `textPrimary` | `#FFFFFF` | Headlines, primary labels, active button text |
| `textQuote` | `#D8D2D3` | Quoted bio / review text |
| `textSecondary` | `#A39C9E` / `rgba(255, 255, 255, 0.60–0.75)` | Subtitles, metadata, inactive labels |
| `textMuted` / `textTertiary` | `#8C8587` / `rgba(255, 255, 255, 0.35–0.50)` | Placeholders, uppercase mono eyebrows |
| `borderSubtle` / `--border-card` | `rgba(255, 255, 255, 0.08–0.10)` | Card & section hairline borders (`0.75–1px`) |
| `borderStrong` | `rgba(255, 255, 255, 0.12–0.14)` | Capsule inputs, floating dock, secondary buttons |
| `crimzonBorder` | `rgba(255, 90, 46, 0.30–0.45)` | Hero cards & selected option borders |
| Semantic: `success` / `error` / `info` / `warning` | `#34C759` / `#FF3B30` / `#0A84FF` / `#FF9F0A` | Online dot & verified / errors & offline / Kit phase accents |

**Color Usage Rule:** Keep 85%+ of the screen monochrome (`#141213` + `#1C1C1E` + white/gray text) so `#FF5A2E` Crimzon is reserved strictly for primary actions, active navigation, and high-signal status/route indicators.

---

## 2. Typography

| Role | Web (`index.html`) | Mobile (`app.css` / iOS) | Usage & Style |
| :--- | :--- | :--- | :--- |
| **Display** | `"Panchang", "Inter", sans-serif` | Rounded Bold (`28–38sp`, `.bold`) | Hero headlines (`Welcome back!`), payout balance (`€460.00`), splash title |
| **Body / UI** | `"Inter", sans-serif` | System Sans (`13–17sp`, regular/medium/semibold) | Card titles, bios, chat bubbles, inputs, buttons |
| **Mono / Eyebrow** | `"Geist Mono", monospace` | Monospace (`9–12sp`, `.bold`, tracking `0.4–1.4`) | Uppercase section eyebrows (`FROM`, `DESTINATION`, `NEXT MILESTONE`), route strings (`India → TU Munich`), prices (`€25`, `99 Aura`), tabular counts (`tabular-nums`) |
| **Micro / Tab Label** | — | `10sp` medium/semibold | Floating bottom dock labels & compact status tags |

---

## 3. Density, Spacing & Radii

- **Density:** Medium-high editorial density—compact cards with clear breathing room, zero wasted chrome, and scannable 2–3 line hierarchy per card.
- **Horizontal Screen Padding:** `16px` (`HomeView`, `PeersView`, `MentorView`) to `20–22px` (`AuthView`, `StudentOnboardingView`, bottom sheets).
- **Vertical Rhythm:**
  - `14–18px` between major sections/cards.
  - `8–12px` between items inside a card or form group.
  - `2–6px` between tightly coupled text lines (title + subtitle).
  - `84–88px` bottom scroll inset when the floating capsule dock is visible.
- **Corner Radii:**
  - **Hero cards & bottom sheets:** `20px` (`continuous` / smooth corners; sheets top-left/top-right `20px`).
  - **Standard cards & option rows:** `14–16px` (`12px` for inner wells & quick-fact tiles).
  - **Inputs, primary/secondary CTAs, badges, floating dock:** `9999px` (full capsule pill).
- **Borders & Elevation:** Crisp `0.75px–1px` translucent borders replace heavy drop shadows on cards; shadows are reserved for the primary Crimzon CTA (`0 5px 12px rgba(255,90,46,0.32)`) and floating glass dock (`0 6px 14px rgba(0,0,0,0.35)`).

---

## 4. Backdrop & Motion

- **Altiq Layered Backdrop (`AltiqBackground`):**
  1. `#141213` obsidian base.
  2. 3 bottom-anchored mountain silhouettes (`mountain_far` `65%` height @ `32%` opacity, `mountain_mid` `52%` @ `42%`, `mountain_fg` `40%` @ `55%`).
  3. Top-center radial Crimzon sunrise glow (`rgba(255,90,46,0.24)` → `#3A1A12` @ `22%` → transparent).
  4. Vertical dark scrim (`rgba(20,18,19,0.45)` → `rgba(20,18,19,0.86)`) for legible foreground contrast.
- **Motion Curves (`index.html` & `app.css`):**
  - **Spring / Sheet & Tab Transitions:** `cubic-bezier(0.22, 1, 0.36, 1)` (`250–280ms`, crisp deceleration with no excessive bounce).
  - **Altiq Editorial Ease:** `cubic-bezier(0.65, 0, 0.35, 1)` (`320ms` for color/state transitions).
  - **Splash / Fade:** `ease-out` `400ms` (or `200ms` fade-in for modal backdrops).
  - **Tactile Press Feedback:** Subtle scale down (`0.95` on dock items, `0.98` on primary pill buttons) in `120ms`.
