# Design

Pocketdesk's design system. The user picks one of the four themes below in Settings on each device; Lumen is the default.

## Principles

- **Dark, warm, few colors.** One accent; everything else is a gray ramp.
- **Focus screen is AMOLED black** (`ink`) in every dark theme, so the phone saves battery and the clock is the only bright thing.
- **Android uses Material 3** (`PocketTheme` in `Theme.kt`) with these tokens mapped onto the Material color scheme; use stock Material components, not hand-drawn ones. iOS/macOS stay native SwiftUI.
- **Motion (Android):** Material 3 easing in `Motion` (`Theme.kt`): fade-through between screens, shared-axis slide inside Settings, `animateItem` on lists, sliding clock digits. Add motion with those tokens, not ad-hoc durations.
- **Motion (iOS/macOS):** SwiftUI's own only. State that comes back from the host animates with `.moves(with:)` (`Motion.swift`): `.snappy`, off under Reduce Motion. Numbers use `numericText`, symbols `symbolEffect(.replace)`, a card changing place `matchedGeometryEffect`. Nothing on the Mac animates on every tick or without end (rolling clock digits, a gliding ring, a pulsing `waveform`): each one redraws its window nonstop and costs about a third of a core.
- **One font:** JetBrains Mono (OFL, bundled in `apps/macos/Sources/FocusDesk/Resources`).
- **Stock macOS Liquid Glass** for buttons and panels; no hand-drawn glass.
- **Icons are platform symbols, never Unicode glyphs** (`✓`, `›`, `▦`...). iOS/macOS: SF Symbols via `Image(systemName:)`. Android: Material Symbols, each one copied as a 24dp vector drawable `res/drawable/ic_<symbol_name>.xml` (same format as `ic_settings.xml`) and drawn with `Icon(painterResource(...))`; no icon library dependency.
- **App icon:** five designs in `docs/brand`, one idea each, readable at 18 px. The mark stays inside a 470-unit radius of the 1024 tile so Android's circle mask never cuts it. The tile is one element, `id="bg-tile"`; `scripts/app-icons.sh` needs that id. Clay is the default and the only one with depth.
- **Mac menu bar icon**, first match wins: paused `pause.circle.fill`, Timer `stopwatch.fill`, overtime `flame.fill`, short break `cup.and.heat.waves.fill`, long break `beach.umbrella.fill`, Pomodoro `brain.head.profile.fill`, error `exclamationmark.triangle.fill`, phone connected `iphone.radiowaves.left.and.right`, otherwise the Pocket mark, a pocket with a flap and a dot (`NSImage.pocketMark`, the one icon here that is not an SF Symbol). Always monochrome (template), so shape alone carries the state.
- **Mac main window is a native admin window** ([ADR 0011](docs/adr/0011-macos-admin-window.md)): sidebar `List`, `Table`, grouped `Form`, inspector and toolbar stay stock controls in the system font. Surfaces are opaque and follow the theme ([ADR 0037](docs/adr/0037-themed-main-window.md)): sidebar `ink`, page and sheet `graphite`, cards `raise` (`pageSurface`, `sheetSurface`, `card` in `AdminStyle.swift`).
- **JetBrains Mono on the Mac means measured time and counts:** the clock on Today, in the sidebar and in the Focus window, and the numbers on stat tiles. Everything else in the main window is the system font.
- **Accent on the Mac marks one thing per group:** today, the running session, P1, late work, the primary button. In a chart one bar gets the full accent and the rest 45%. Success is `fg2`; only a failure gets a color.
- **Settings follow each platform's native pattern:** macOS `Settings` with tabs and grouped `Form`; iOS `Form` sections, `NavigationLink` rows, `.navigationLink` pickers; Android `TopAppBar` + `ListItem` sections, choices in a radio `AlertDialog`, system back via `BackHandler`.

## Tokens

| Token | Role |
|---|---|
| `ink` | Focus screen background, overlay background, Mac sidebar |
| `graphite` | Phone main screen background, Mac pages and sheets |
| `raise` | Cards, selected rows, error banner |
| `fg` | Primary text, completed Pomodoro rings |
| `fg2` | Secondary text, labels |
| `fg3` | Muted text, borders, task ids |
| `accent` | Running ring, mode-switch thumb, links (Lumen: `amber`) |
| `positive` | OK status dot (Lumen: `sage`) |
| `onAccent` | Text/icons on `accent` (currently `ink`) |

## Themes

| Token | **Lumen** (default) | **Midnight** | **Everforest** | **Paper** (light) |
|---|---|---|---|---|
| `ink` | `#000000` | `#000000` | `#1E2326` | `#F6F2E9` |
| `graphite` | `#0F1013` | `#0B0F1A` | `#272E33` | `#FBF9F4` |
| `raise` | `#1A1B20` | `#151B2B` | `#2E383C` | `#EFEAE0` |
| `fg` | `#ECE7DE` | `#E6EAF5` | `#D3C6AA` | `#1C1B18` |
| `fg2` | `#8E8A82` | `#8A93AD` | `#9DA9A0` | `#6B665D` |
| `fg3` | `#55524D` | `#525A73` | `#7A8478` | `#A39E94` |
| `accent` | `#FFB13B` amber | `#7AA2FF` periwinkle | `#A7C080` moss | `#C26A00` burnt amber |
| `positive` | `#86B89D` sage | `#6FD3C0` teal | `#83C092` aqua | `#3F7D5E` forest |
| `onAccent` | `#000000` | `#000000` | `#1E2326` | `#FFFFFF` |

- **Midnight:** cool, suits night use and OLED screens; blue accent instead of amber.
- **Everforest:** the one green theme, adapted from Everforest (dark hard); `ink` is the palette's darkest tone, not pure black.
- **Paper:** the only light theme, for daytime on the Mac. `ink` is a light background here, so never use `ink` as text on the accent: use `onAccent`.

## How themes are wired

- **Swift:** `Theme` + `ThemeStore` (top of `Views.swift`). `Color.fg`, `Color.accent`, ... read the observable store, so any view that uses a token redraws on its own. Use `.preferredColorScheme(.app)`, never `.dark`.
- **Android:** `Theme` + `C` in `Theme.kt`. `C.fg`, ... read a Compose state, so switching recomposes; `PocketTheme` rebuilds the Material scheme and system bar icons.
- **Saved per device:** `UserDefaults` key `theme` on Apple, the `pocketdesk` SharedPreferences on Android.
- **No hard-coded white/black** for UI: dividers use `fg` at 7%, and text on `accent` uses `onAccent`. The pairing QR keeps its white background so it stays scannable.
- **Attention training is the exception:** its window is a black sky in every theme, and the sun, planets and stars keep their real colors (`SolarSystem.swift`, maps in `Surface.swift`, sun and shading in `SkyShader.swift`). The live wallpaper (`LiveWallpaper.swift`) shows the same sky and adds what starts and stops: comets and twinkling stars (`SkyView.Parts.events`). Attention training never gets those, because sudden motion pulls the eye away from the sun. Its other scene, and the wallpaper during a focus round, is a black hole (`BlackHole.swift`, [ADR 0041](docs/adr/0041-black-hole-sky.md)) with its own real colors.

## Unverified

- WCAG contrast is not measured for the new themes, especially `fg3` on `graphite` and Paper's `accent`.
- Not yet viewed on a real 4:3 Android screen, nor Liquid Glass over a light background.
