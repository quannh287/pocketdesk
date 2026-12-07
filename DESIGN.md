# Design

Pocketdesk's design system. Only **Lumen** runs today (the `Color` extension at the top of `apps/macos/Sources/FocusDesk/Views.swift`); the other themes are token tables picked in advance and not yet wired into code.

## Principles

- **Dark, warm, few colors.** One accent; everything else is a gray ramp.
- **Focus screen is AMOLED black** (`ink`) in every dark theme, so the phone saves battery and the clock is the only bright thing.
- **Android uses Material 3** (`PocketTheme` in `Theme.kt`) with these tokens mapped onto the Material color scheme; use stock Material components, not hand-drawn ones. iOS/macOS stay native SwiftUI.
- **Motion (Android):** Material 3 easing in `Motion` (`Theme.kt`): fade-through between screens, shared-axis slide inside Settings, `animateItem` on lists, sliding clock digits. Add motion with those tokens, not ad-hoc durations.
- **One font:** JetBrains Mono (OFL, bundled in `apps/macos/Sources/FocusDesk/Resources`).
- **Stock macOS Liquid Glass** for buttons and panels; no hand-drawn glass.

## Tokens

| Token | Role |
|---|---|
| `ink` | Focus screen background, overlay background |
| `graphite` | Main window background |
| `raise` | Cards, selected rows, error banner |
| `fg` | Primary text, completed Pomodoro rings |
| `fg2` | Secondary text, labels |
| `fg3` | Muted text, borders, task ids |
| `accent` | Running ring, mode-switch thumb, links (Lumen: `amber`) |
| `positive` | OK status dot (Lumen: `sage`) |
| `onAccent` | Text/icons on `accent` (currently `ink`) |

## Themes

| Token | **Lumen** (default) | **Midnight** | **Moss** | **Paper** (light) |
|---|---|---|---|---|
| `ink` | `#000000` | `#000000` | `#000000` | `#F6F2E9` |
| `graphite` | `#0F1013` | `#0B0F1A` | `#0C110E` | `#FBF9F4` |
| `raise` | `#1A1B20` | `#151B2B` | `#151C17` | `#EFEAE0` |
| `fg` | `#ECE7DE` | `#E6EAF5` | `#E4EBE0` | `#1C1B18` |
| `fg2` | `#8E8A82` | `#8A93AD` | `#86918A` | `#6B665D` |
| `fg3` | `#55524D` | `#525A73` | `#4F5A53` | `#A39E94` |
| `accent` | `#FFB13B` amber | `#7AA2FF` periwinkle | `#B8E65A` lime | `#C26A00` burnt amber |
| `positive` | `#86B89D` sage | `#6FD3C0` teal | `#5FD6A0` mint | `#3F7D5E` forest |
| `onAccent` | `#000000` | `#000000` | `#000000` | `#FFFFFF` |

- **Midnight:** cool, suits night use and OLED screens; blue accent instead of amber.
- **Moss:** terminal-like, lime accent; easy to tell from Lumen at a glance on the Pomodoro ring.
- **Paper:** the only light theme, for daytime on the Mac. `ink` is a light background here, so never use `ink` as text on the accent: use `onAccent`.

## To make themes switchable

- **Collect the tokens into one `Theme` struct** (the 9 fields above) passed through `@Environment`; replace the `Color.fg`, `Color.amber`, ... scattered across `Views.swift`.
- **Persist the choice** with `@AppStorage` like the existing settings (`Key.org`, ...) and add a picker to `SettingsView`.
- **Remove the three hard-coded dark spots** before enabling Paper: `.preferredColorScheme(.dark)` (two places), the `Color.white.opacity(0.07)` divider, and `.tint(.white).foregroundStyle(.black)` on the start button.
- **Switch `Color.ink` used as text on the accent** (check mark, mode-switch thumb) to `onAccent`.

## Unverified

- WCAG contrast is not measured for the new themes, especially `fg3` on `graphite` and Paper's `accent`.
- Not yet viewed on a real 4:3 Android screen, nor Liquid Glass over a light background.
