# BTDT ("Been There, Done That") — Design System Specification

> **Derived from:** `docs/design/web_tokens.css`, `docs/SPEC.md`, and `docs/DESIGN_REFS.md`.  
> **Code Location:** `lib/core/design/` (all screens must consume tokens and shared widgets from here—never hardcode colors, font sizes, spacing, radii, or user-facing strings).

---

## 1. Color System & WCAG AA Verification

### Primary & Single Accent
- **Primary Monochrome Base:** `#141213` (`obsidian`) in dark mode; `#FAF9F8` (`alabaster`) in light mode.
- **Single Brand Accent:** `#FF5A2E` (`crimzon`) from `--accent` in `docs/design/web_tokens.css`. No second accent color and no default Material blue (`#2196F3`).

### 10-Step Neutral Scale (`N0` – `N900`)
| Step | Hex | Role |
| :--- | :--- | :--- |
| `N0` | `#FFFFFF` | Light surface / Dark primary text |
| `N50` | `#FAF9F8` | Light scaffold background |
| `N100` | `#F2EFF0` | Light recessed well / subtle fill |
| `N200` | `#E3DFE0` | Light hairline border (`1px`) |
| `N300` | `#C7C1C3` | Light disabled text / subtle divider |
| `N400` | `#8C8587` | Dark muted text / Light placeholder (`--text-muted`) |
| `N500` | `#6E686A` | Dark disabled / secondary icon |
| `N600` | `#5E585A` | Light secondary text |
| `N700` | `#2C292A` | Dark hairline border / elevated well |
| `N800` | `#1C1C1E` | Dark card & input surface (`--bg-surface-ios`) |
| `N900` | `#141213` | Dark scaffold background (`--bg`) & Light primary text |

*(Plus `#0F0E0F` `well` for recessed dark containers from `--bg-well`.)*

### Semantic Colors
| Semantic | Dark Mode (on `#1C1C1E`) | Light Mode (on `#FFFFFF`) |
| :--- | :--- | :--- |
| **Success** | `#34C759` (**7.66:1**) | `#147A33` (**5.44:1**) |
| **Warning** | `#FF9F0A` (**8.28:1**) | `#9E5600` (**5.55:1**) |
| **Error** | `#FF6961` (**6.03:1**) | `#C9231B` (**5.62:1**) |
| **Info** | `#5AC8FA` (**8.97:1**) | `#0062CC` (**5.80:1**) |

### Exact WCAG AA Contrast Ratios
| Pair | Ratio | WCAG AA (`>= 4.5:1` normal, `>= 3.0:1` large) |
| :--- | :--- | :--- |
| Dark: `#FFFFFF` on `#141213` (bg) | **18.66:1** | Pass (AAA) |
| Dark: `#FFFFFF` on `#1C1C1E` (surface) | **17.01:1** | Pass (AAA) |
| Dark: `#A39C9E` (secondary) on `#141213` | **6.93:1** | Pass (AA) |
| Dark: `#A39C9E` (secondary) on `#1C1C1E` | **6.32:1** | Pass (AA) |
| Dark: `#8C8587` (muted) on `#141213` | **5.17:1** | Pass (AA) |
| Dark: `#FF5A2E` (crimzon) on `#141213` | **6.00:1** | Pass (AA) |
| Dark: `#FF744D` (crimzonText) on `#141213` | **6.98:1** | Pass (AA) |
| Primary CTA: `#141213` text on `#FF5A2E` fill | **6.00:1** | Pass (AA) — used for `BtdtPrimaryButton` |
| Light: `#141213` on `#FAF9F8` (bg) | **17.74:1** | Pass (AAA) |
| Light: `#141213` on `#FFFFFF` (surface) | **18.66:1** | Pass (AAA) |
| Light: `#5E585A` (secondary) on `#FAF9F8` | **6.61:1** | Pass (AA) |
| Light: `#5E585A` (secondary) on `#FFFFFF` | **6.95:1** | Pass (AA) |
| Light: `#C83810` (crimzonText) on `#FAF9F8` | **4.96:1** | Pass (AA) |
| Light: `#C83810` (crimzonText) on `#FFFFFF` | **5.21:1** | Pass (AA) |

> **Note:** White `#FFFFFF` on `#FF5A2E` is only **3.11:1** (fails AA normal text). Therefore primary `#FF5A2E` buttons use `#141213` (`obsidian`) foreground text (**6.00:1**) in both light and dark themes.

---

## 2. Typography

- **Font Family:** `Inter` (bundled locally in `assets/fonts/Inter-Regular.ttf` — never fetched at runtime).
- **Weight Budget:** Maximum **two font weights** on any screen: `FontWeight.w400` (Regular) and `FontWeight.w600` (SemiBold).
- **7-Step Type Scale:**
  1. `displayLarge`: `28sp` / `1.2` line-height / `w600` / `-0.5` tracking (Auth/Onboarding headlines, balances)
  2. `headlineMedium`: `22sp` / `1.25` / `w600` / `-0.3` tracking (Section headers, sheet titles)
  3. `titleMedium`: `17sp` / `1.3` / `w600` / `-0.2` tracking (App bar title, card headers)
  4. `bodyLarge`: `15sp` / `1.45` / `w400` (Primary body copy, inputs, chat messages)
  5. `bodyMedium`: `13sp` / `1.4` / `w400` (Secondary descriptions, subtitles)
  6. `labelLarge`: `14sp` / `1.2` / `w600` (Buttons, chips, tabs)
  7. `labelSmall`: `11sp` / `1.2` / `w600` / `+0.6` tracking (Uppercase eyebrows, timestamps, badges, tabular counts)

---

## 3. Spacing, Radii, Borders, Elevation & Motion

- **4pt Spacing Grid:** `xxs = 4`, `xs = 8`, `sm = 12`, `md = 16`, `lg = 20`, `xl = 24`, `xxl = 32`.
- **Radius Scale:** `sm = 8` (badges/inner chips), `md = 12` (wells/inputs), `lg = 16` (cards/dialogs), `xl = 20` (hero cards/bottom sheets), `pill = 999` (buttons, search/pill inputs, chips, floating dock).
- **Borders & Elevation:** Zero stacked drop shadows (`elevation: 0` everywhere). Cards, inputs, and sheets use tonal surface contrast + `1.0px` (`BtdtSpacing.borderThin`) translucent hairline borders (`1.5px` on focused/error states).
- **Motion (150–250ms, Non-Bouncy):**
  - `fast = 150ms` (`Curves.easeOut`) — press state, ripples, focus border.
  - `normal = 200ms` (`Curves.easeOutCubic`) — toggles, chips, tab switches, snackbars.
  - `slow = 250ms` (`Cubic(0.22, 1.0, 0.36, 1.0)`) — bottom sheets, dialogs, page transitions.
  - No `Curves.bounce*` or `Curves.elastic*`.

---

## 4. Iconography & Haptics

- **Icon Set:** Material Symbols / Icons (`Icons.*_rounded`) consistently across the app. **Zero emoji** used as icons anywhere.
- **Haptics (`BtdtHaptics`):**
  - `primaryAction()` → `HapticFeedback.lightImpact()` on primary button taps and confirmations.
  - `selection()` → `HapticFeedback.selectionClick()` on toggles, chips, tabs, and segmented filters.

---

## 5. Forbidden Patterns (Enforced)
- No purple-to-blue gradients.
- No glassmorphism / heavy backdrop blurs.
- No stacked drop shadows.
- No emoji as UI icons.
- No second accent color or default Material blue.
- No lorem ipsum—all text uses `AppLocalizations` (ARB) or realistic international-student domain copy.
