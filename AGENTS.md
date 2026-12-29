# Pocketdesk

Desktop admin app you drive from your phone. The first module is Focus (ADO sprint tasks + Pomodoro/Timer). Overview in `README.md`, architecture and ADRs in `docs/README.md`, visual system in `DESIGN.md`.

## Layout

- `core/` — shared Rust core (workspace `core/crates/*`: protocol, session, app, focus, ado, vault, ...).
- `apps/macos/` — SwiftPM package; SwiftUI app for macOS 26 in `Sources/FocusDesk/` (the directory keeps its old name). `apps/ios` builds the phone UI from the same sources.
- `apps/<platform>/` — native app per platform, READMEs only for now.
- `docs/` — design docs and ADRs; a changed architectural decision gets a new ADR.

## Commands

- `cd apps/macos && swift run` / `swift test` — Swift app; `FOCUS_DEMO=1 swift run` runs the host on a temp dir with sample tasks (`FOCUS_DEMO=focus` also starts a session, `FOCUS_DEMO=habit` one on a habit, `FOCUS_DEMO=project` one on a project). For screenshots: `FOCUS_PAGE=today|week|tasks|areas|sources|devices|activity|jira`, `FOCUS_NOW=HH:mm` (office or home hours), `FOCUS_SHEET=import|mappings|history|sound|area|close|attention` (`sound` opens the Focus window sound popover, `mappings` expands the Jira mappings on `sources`) with `FOCUS_FAKE=<url>` (server: `scripts/demo-fake-server.py`), `FOCUS_TASK=<id>` (inspector), `FOCUS_PAIR=1` (QR sheet), `FOCUS_ICLOUD=<folder>` (stands in for iCloud Drive; two runs on one folder share tasks), `FOCUS_SKY=<seconds>` (where the sky starts; a comet passes at 75–139, live wallpaper with `-liveWallpaper YES`, a black hole while a session runs or with `-wallpaperScene blackHole`; `-attentionScene blackHole` for attention training), `FOCUS_AGENT=1` (agent lease on; drive it with `POCKETDESK_DIR=$TMPDIR/pd-demo-… deskctl`), `-theme paper`.
- `scripts/macos-core.sh` — rebuild the Rust host and Swift bindings after changing `core/crates/host*`. Bindings come from BoltFFI (ADR 0026); install its CLI once with `cargo install boltffi_cli@0.32.1 --locked`.
- `scripts/macos-saver.sh` — build and install `Gargantua.saver`, a standalone screen saver made from the app's sky sources (`apps/macos/Saver/`); it reads nothing from the app, so rerun it after changing the black hole or the ship. `apps/macos/Saver/Gargantua.saver.zip` is the built copy for other Macs; refresh it with `ditto -c -k --norsrc --keepParent apps/macos/build/Gargantua.saver apps/macos/Saver/Gargantua.saver.zip`.
- `scripts/i18n-sync.sh` — refresh the Swift String Catalog after adding or changing user-visible text (builds macOS and the iOS Simulator).
- `cd core && cargo test` — Rust core.
- `cd core && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace` — the required gate before opening a PR that touches `core/`; these are the three commands CI runs, so don't leave it to CI to catch.
- `cd core && cargo ndk -t arm64-v8a clippy -p pocketdesk-host --no-default-features --all-targets -- -D warnings` — add this step when touching code with `cfg(target_os = "macos")` or `feature = "ado"`; CI runs Linux, and clippy on a Mac does not see what cfg strips out. The Android build omits the HTTP layer.

## Conventions

- UI uses the tokens in `DESIGN.md`; do not hard-code new colors.
- Icons: SF Symbols on iOS/macOS; on Android copy the Material Symbol into `res/drawable/ic_<name>.xml`. Never Unicode glyphs as icons.
- New code and new UI use i18n: user-visible text (labels, accessibility descriptions, toasts, notifications, errors) is never a literal in UI code. Android: add it to `res/values/strings.xml` and read it with `stringResource` / `getString`, using positional args (`%1$s`) rather than concatenation. Swift (macOS and iOS share `apps/macos/Sources/FocusDesk/Localizable.xcstrings`, ADR 0014): `Text("…")`/`Label`/`Button` literals are already keys; every other string (properties, `NSAlert`, notifications, `value:` args) uses `String(localized:)`, and a helper that takes text declares `LocalizedStringKey`, never `String`. Run `scripts/i18n-sync.sh` after changing text. Only Vietnamese exists; add a language with `values-<lang>/` or a catalog translation, not by touching code. Logs, test ids and demo data are not user text.
- The ADO PAT lives in the Keychain; never log it or write it to a file.
- For UI changes, run `FOCUS_DEMO=1 swift run` in `apps/macos` and look at it before reporting done.
- A change to business behavior (what the app does, its data model, protocol, flows or a decision) updates the docs in the same change: `README.md`, `docs/roadmap.md` progress, and whichever of `docs/protocol.md`, `docs/flows.md`, `docs/architecture.md` or an ADR it touches.
- Commit with Conventional Commits; no agent attribution.
