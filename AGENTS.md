# Pocketdesk

Desktop admin app you drive from your phone. The first module is Focus (ADO sprint tasks + Pomodoro/Timer). Overview in `README.md`, architecture and ADRs in `docs/README.md`, visual system in `DESIGN.md`.

## Layout

- `core/` — shared Rust core (workspace `core/crates/*`: protocol, session, app, focus, ado, vault, ...).
- `apps/macos/` — SwiftPM package; SwiftUI app for macOS 26 in `Sources/FocusDesk/` (the directory keeps its old name). `apps/ios` builds the phone UI from the same sources.
- `apps/<platform>/` — native app per platform, READMEs only for now.
- `docs/` — design docs and ADRs; a changed architectural decision gets a new ADR.

## Commands

- `cd apps/macos && swift run` / `swift test` — Swift app; `FOCUS_DEMO=1 swift run` runs the host on a temp dir with sample tasks (`FOCUS_DEMO=focus` also starts a session). For screenshots: `FOCUS_PAGE=sources|devices|activity`, `FOCUS_TASK=<id>` (inspector), `FOCUS_PAIR=1` (QR sheet), `-theme paper`.
- `scripts/macos-core.sh` — rebuild the Rust host and Swift bindings after changing `core/crates/host*`.
- `cd core && cargo test` — Rust core.
- `cd core && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace` — cổng bắt buộc trước khi mở PR chạm `core/`; đúng ba lệnh CI chạy, đừng để CI bắt hộ.
- `cd core && cargo ndk -t arm64-v8a clippy -p pocketdesk-host --all-targets -- -D warnings` — thêm bước này khi đụng code có `cfg(target_os = "macos")`; CI chạy Linux còn clippy trên Mac không thấy phần bị cfg loại bỏ.

## Conventions

- UI uses the tokens in `DESIGN.md`; do not hard-code new colors.
- Icons: SF Symbols on iOS/macOS; on Android copy the Material Symbol into `res/drawable/ic_<name>.xml`. Never Unicode glyphs as icons.
- New code and new UI use i18n: user-visible text (labels, accessibility descriptions, toasts, notifications, errors) is never a literal in UI code. Android: add it to `res/values/strings.xml` and read it with `stringResource` / `getString`, using positional args (`%1$s`) rather than concatenation. Swift: `String(localized:)` / String Catalog (not set up yet, so existing macOS/iOS text is still inline). Only the default Vietnamese `values/` exists; add a language by adding `values-<lang>/`, not by touching code. Logs and test ids are not user text.
- The ADO PAT lives in the Keychain; never log it or write it to a file.
- For UI changes, run `FOCUS_DEMO=1 swift run` in `apps/macos` and look at it before reporting done.
- A change to business behavior (what the app does, its data model, protocol, flows or a decision) updates the docs in the same change: `README.md`, `docs/roadmap.md` progress, and whichever of `docs/protocol.md`, `docs/flows.md`, `docs/architecture.md` or an ADR it touches.
- Commit with Conventional Commits; no agent attribution.
