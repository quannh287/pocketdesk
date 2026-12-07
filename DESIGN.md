# Design

Pocketdesk's design system. The user picks one of the four themes below in Settings on each device; Lumen is the default.

## Principles

- **Dark, warm, few colors.** One accent; everything else is a gray ramp.
- **Focus screen is AMOLED black** (`ink`) in every dark theme, so the phone saves battery and the clock is the only bright thing.
- **Android uses Material 3** (`PocketTheme` in `Theme.kt`) with these tokens mapped onto the Material color scheme; use stock Material components, not hand-drawn ones. iOS/macOS stay native SwiftUI.
- **Motion (Android):** Material 3 easing in `Motion` (`Theme.kt`): fade-through between screens, shared-axis slide inside Settings, `animateItem` on lists, sliding clock digits. Add motion with those tokens, not ad-hoc durations.
- **One font:** JetBrains Mono (OFL, bundled in `apps/macos/Sources/FocusDesk/Resources`).
- **Stock macOS Liquid Glass** for buttons and panels; no hand-drawn glass.
- **Icons are platform symbols, never Unicode glyphs** (`✓`, `›`, `▦`...). iOS/macOS: SF Symbols via `Image(systemName:)`. Android: Material Symbols, each one copied as a 24dp vector drawable `res/drawable/ic_<symbol_name>.xml` (same format as `ic_settings.xml`) and drawn with `Icon(painterResource(...))`; no icon library dependency.
- **Mac main window is a native admin window** ([ADR 0011](docs/adr/0011-macos-admin-window.md)): sidebar `List`, `Table`, grouped `Form`, inspector and toolbar in system colors and system font, tinted with `accent`. The Focus window keeps the token look (`ink`, JetBrains Mono).
- **Settings follow each platform's native pattern:** macOS `Settings` with tabs and grouped `Form`; iOS `Form` sections, `NavigationLink` rows, `.navigationLink` pickers; Android `TopAppBar` + `ListItem` sections, choices in a radio `AlertDialog`, system back via `BackHandler`.

## Tokens

| Token | Role |
|---|---|
| `ink` | Focus screen background, overlay background |
| `graphite` | Phone main screen background |
| `raise` | Cards, selected rows, error banner |
| `fg` | Primary text, completed Pomodoro rings |
| `fg2` | Secondary text, labels |
| `fg3` | Muted text, borders, task ids |
| `accent` | Running ring, mode-switch thumb, links (Lumen: `amber`) |
| `positive` | OK status dot (Lumen: `sage`) |
| `onAccent` | Text/icons on `accent` (currently `ink`) |

## Themes

| Token | **Lumen** (default) | **Midnight** | **Moss** | **Everforest** | **Kanagawa** | **Moonlit** | **Paper** (light) |
|---|---|---|---|---|---|---|---|
| `ink` | `#000000` | `#000000` | `#000000` | `#1E2326` | `#0D0C0C` | `#0B140E` | `#F6F2E9` |
| `graphite` | `#0F1013` | `#0B0F1A` | `#0C110E` | `#272E33` | `#12120F` | `#122117` | `#FBF9F4` |
| `raise` | `#1A1B20` | `#151B2B` | `#151C17` | `#2E383C` | `#1D1C19` | `#1C2B1E` | `#EFEAE0` |
| `fg` | `#ECE7DE` | `#E6EAF5` | `#E4EBE0` | `#D3C6AA` | `#C5C9C5` | `#EAF5EE` | `#1C1B18` |
| `fg2` | `#8E8A82` | `#8A93AD` | `#86918A` | `#9DA9A0` | `#8A9A7B` | `#8BAF8E` | `#6B665D` |
| `fg3` | `#55524D` | `#525A73` | `#4F5A53` | `#7A8478` | `#625E5A` | `#4A7C59` | `#A39E94` |
| `accent` | `#FFB13B` amber | `#7AA2FF` periwinkle | `#B8E65A` lime | `#A7C080` moss | `#87A987` grey-green | `#A1E3C2` pale mint | `#C26A00` burnt amber |
| `positive` | `#86B89D` sage | `#6FD3C0` teal | `#5FD6A0` mint | `#83C092` aqua | `#8EA4A2` aqua | `#92C992` | `#3F7D5E` forest |
| `onAccent` | `#000000` | `#000000` | `#000000` | `#1E2326` | `#0D0C0C` | `#122117` | `#FFFFFF` |

- **Midnight:** cool, suits night use and OLED screens; blue accent instead of amber.
- **Moss:** terminal-like, lime accent; easy to tell from Lumen at a glance on the Pomodoro ring.
- **Everforest / Kanagawa / Moonlit:** softer greens adapted from the Everforest (dark hard), Kanagawa Dragon and "Moonlit Moss" palettes; `ink` is the palette's darkest tone, not pure black.
- **Paper:** the only light theme, for daytime on the Mac. `ink` is a light background here, so never use `ink` as text on the accent: use `onAccent`.

## How themes are wired

- **Swift:** `Theme` + `ThemeStore` (top of `Views.swift`). `Color.fg`, `Color.accent`, ... read the observable store, so any view that uses a token redraws on its own. Use `.preferredColorScheme(.app)`, never `.dark`.
- **Android:** `Theme` + `C` in `Theme.kt`. `C.fg`, ... read a Compose state, so switching recomposes; `PocketTheme` rebuilds the Material scheme and system bar icons.
- **Saved per device:** `UserDefaults` key `theme` on Apple, the `pocketdesk` SharedPreferences on Android.
- **No hard-coded white/black** for UI: dividers use `fg` at 7%, and text on `accent` uses `onAccent`. The pairing QR keeps its white background so it stays scannable.

## Unverified

- WCAG contrast is not measured for the new themes, especially `fg3` on `graphite` and Paper's `accent`.
- Not yet viewed on a real 4:3 Android screen, nor Liquid Glass over a light background.
