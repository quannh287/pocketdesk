# Pocketdesk

<img src="docs/brand/3d/pocket-hero.png" width="320" alt="A phone with a focus ring on its screen, tucked into a stitched green pocket">

**Pocketdesk** is a desktop admin app you drive from your phone; the design lives in [docs/README.md](docs/README.md) (written in Vietnamese). The first module is **Focus**: a todo list plus Pomodoro/Timer. The phone works on its own; paired with a Mac (SwiftUI, macOS 26), the Mac becomes one more data source ([ADR 0009](docs/adr/0009-phone-standalone-sources.md)).

**Status:** no stable release yet. Only `-beta` builds ship (latest `v0.1.1-beta`) until step 11 of the [roadmap](docs/roadmap.md) is done.

| Mac · Tasks + inspector | Mac · Focus window |
|---|---|
| <img src="docs/screenshots/mac-tasks-inspector.png" width="560"> | <img src="docs/screenshots/mac-focus.png" width="400"> |

| Mac · Today | Mac · Week | Mac · Stats | Mac · Settings |
|---|---|---|---|
| <img src="docs/screenshots/mac-today.png" width="320"> | <img src="docs/screenshots/mac-week.png" width="320"> | <img src="docs/screenshots/mac-stats.png" width="320"> | <img src="docs/screenshots/mac-settings.png" width="320"> |

| Phone · list | Phone · focusing |
|---|---|
| <img src="docs/screenshots/ios-todo.png" width="150"> | <img src="docs/screenshots/ios-focus.png" width="330"> |

The phone screenshots above come from the iOS Simulator with sample data; Android screenshots taken on a real device (Samsung SM-A266B) are in [docs/screenshots](docs/screenshots) (`android-*.png`).

## What's in it

- **Phone (Android):** runs standalone or connects to a Mac over USB/Wi-Fi; each source keeps its own tasks, selection and timer. Two sections: **Today** (in-progress work, one row per project that can be focused as a whole, habits) and **Week** (by planned day; `All` is a 2-level tree). Tap the circle to put a task in the session, tap the name to edit, swipe right for done, swipe left to push to a later day, with Undo ([ADR 0032](docs/adr/0032-today-on-the-phone.md)); tap the floating button to start Pomodoro, hold it to start Timer ([ADR 0015](docs/adr/0015-focus-mode-chosen-at-start.md)). When focusing a Mac task, the Sound pill next to the clock changes the Mac's preset, volume and ticking ([ADR 0029](docs/adr/0029-sound-module-in-core.md)). Task search matches substrings and ignores diacritics.
- **Focus screen:** AMOLED-black background, large clock, auto-rotates, a Pomodoro ring that fills with focused time. Below the clock is a sprint line: time left and a progress bar based on estimates (local tasks without an iteration count the whole list as the sprint, like the Kindle panel; the name is typed in the "Sprint name" field on the Mac Tasks page). Entering Focus dims the screen and pins 60 Hz.
- **Auto phase change:** by default, after 25 minutes it goes straight to the break, and after the break the next round starts by itself, up to one set of 4 rounds (it waits for a tap after the long break or when the device woke late, [ADR 0042](docs/adr/0042-auto-advance-one-set.md)). Settings > Pomodoro on the Mac can enable overtime (the clock counts up, press `Break` to settle, real time is added to the task) and turn off auto-start of the next round ([ADR 0016](docs/adr/0016-pomodoro-overtime.md), [ADR 0020](docs/adr/0020-auto-advance-by-default.md)).
- **Phase-end alerts:** OS notifications, even when the app is in the background; the core only wakes on the deadline, so idling costs almost no battery. Not yet verified on a real device.
- **Mac:** one admin window with a three-row sidebar — Today, Sources, Settings, with every other page behind one of them ([ADR 0043](docs/adr/0043-three-item-sidebar.md)) — that follows the colour theme ([ADR 0011](docs/adr/0011-macos-admin-window.md), [ADR 0037](docs/adr/0037-themed-main-window.md)): Today (a focus-session card with clock and start button, in-progress work, one row per project that can be focused as a whole without picking a task — [ADR 0034](docs/adr/0034-focus-by-project.md)), Week (project × day grid, drag and drop), List (substring search ignoring diacritics, inspector, ⌘N, ⌘⌫ then ⌘Z), Projects & habits (by minutes or count, office hours — [ADR 0030](docs/adr/0030-areas-today-and-office-hours.md), [ADR 0031](docs/adr/0031-habits.md); a timed habit can be attention training: a sun to look at with its planets flying through the galaxy, a key for each lapse, longer sessions offered once it is a routine — [ADR 0040](docs/adr/0040-attention-training.md)), Stats, Sound (Background Sounds mixer, presets, ticking, music that starts/stops with the focus session, `pocketdesk://sound/...`), Sources, Devices, Activity, Settings (⌘,; includes Pin window: dims everything except the chosen window while focusing, following the Pomodoro phase) — merged from SoundBar ([ADR 0022](docs/adr/0022-soundbar-merged.md)). Focus is a separate window with a Sound pill next to the clock for preset, volume and ticking; the menu bar shows connection and the clock; choose Dock or menu-bar only; can open at login; the attention training sky (solar system or a Gargantua-like black hole) can run as a live wallpaper on every display, by default turning into the black hole during a focus round, with a ship crossing over it to show how far the round has come ([ADR 0041](docs/adr/0041-black-hole-sky.md)).
- **Stats:** focus today and over 14 days, most effective hours, round completion rate, real time vs estimate; attention training: longest unbroken stretch per day and lapses per minute. Numbers never leave the machine ([ADR 0013](docs/adr/0013-local-analytics.md)).
- **Agent on the same machine:** MCP server via `deskctl` for Claude Code, Codex, Antigravity, Gemini CLI, OpenCode — install/remove in Settings › Agent; agents read in-app data freely; when you turn on a time-limited lease they can drive every page and delete local tasks, while writing to ADO, importing Jira, changing connections or removing devices still asks you each time ([agent.md](docs/agent.md), [ADR 0033](docs/adr/0033-agent-controls-the-whole-app.md)).
- **Design:** Lumen palette, JetBrains Mono font, macOS Liquid Glass, five app icons to choose from in Settings on each device ([DESIGN.md](DESIGN.md)); displayed text goes through i18n, currently Vietnamese only ([ADR 0014](docs/adr/0014-localization.md)). UI labels quoted here are translated from Vietnamese.

## Roadmap

| Step | Area | Status |
|---|---|---|
| 1–6 | Rust core (`protocol`, `app`, `focus`, `session`, LAN), FFI, Mac app, Android app | Done |
| 7 | USB | Android (`adb forward`) done; iOS not yet |
| 10 | Agent: MCP, `deskctl`, socket, lease | Whole-app control done; per-agent permissions and Windows remain |
| 10b | Battery saving | Code done; not measured on a real device |
| 11 | Security hardening | **In progress**, the release gate |
| 12 | Release: `v*` tag builds APK + `PocketDesk.app` | Partial; no install script verifying SHA-256 yet, no phone standby mode |
| 5 | iOS on the Rust core | Not yet; UI exists but runs fake commands |
| 8, 8b | `vault`, `control` (volume, media, lock) | Not yet; crates are empty |
| 9 | Windows, Linux hosts | Not yet; READMEs only |
| 13 | E-ink second screen: jailbroken Kindle running a KOReader plugin ([ADR 0017](docs/adr/0017-kindle-panel.md)) | Host, Mac and plugin done; runs on a real Paperwhite 3; e-ink performance under evaluation, fallback is a read-only monitor |
| — | ADO sync | Pulls the current sprint; writing back hours, state and priority only on your confirmation ([ADR 0021](docs/adr/0021-ado-sync-with-a-pat.md), [ADR 0023](docs/adr/0023-ado-priority-pushback.md)) |
| — | Jira import | Scan, pick the issues to create or update on ADO, then write on confirmation, all on the Jira page ([ADR 0039](docs/adr/0039-jira-one-page.md)); nothing is written back to Jira ([ADR 0024](docs/adr/0024-jira-to-ado-ingest.md)) |
| — | Jira: history, scan without writing, comments, Mappings, Item History | A dedicated page to review every import (per-HTTP-call log, Retry N Failed, Export JSON), a scan that writes nothing, comment sync, issue type/status/priority mapping from the real catalog (on the Sources page, under the Jira connection), and which revisions this host wrote ([ADR 0027](docs/adr/0027-jira-sync-depth.md)) |
| — | Jira import parity | Never overwrites items already Done on ADO; dates/estimates/HTML description; sprint from Jira on create (updates keep the ADO sprint, [ADR 0036](docs/adr/0036-ado-owns-the-sprint.md)); parent/child links; area/iteration checked before writing; Test connection, Cancel + progress; errors split Jira/ADO ([ADR 0028](docs/adr/0028-jira-import-parity.md)) |
| — | Jira run tracking | A running import shows each issue, step and elapsed time and can be stopped any time; one scan is enough to write from; work item history is picked from a list ([ADR 0035](docs/adr/0035-jira-live-run.md)) |
| — | Share tasks between Macs | Off by default; one file in iCloud Drive, one Mac at a time. If both were edited you choose a copy and the other is backed up ([ADR 0038](docs/adr/0038-icloud-drive-handoff.md)) |

**Next:** standalone iOS, fixing per-device permissions on the Devices page, then `vault` and `control`. Details and open questions in the [roadmap](docs/roadmap.md).

## Security

Designed in [ADR 0004](docs/adr/0004-security-pairing-and-secrets.md). The core implements most of it but **has had no independent review**, so don't use it for real sensitive data.

- **Channel:** mutual TLS 1.3 on every transport, self-signed certificates pinned by fingerprint; the Mac's key lives in the Keychain.
- **Pairing:** the host shows a QR code and the phone scans it in the app; the token is single-use and expiring, the pairing window closes itself on expiry; the host asks for confirmation before pinning a device.
- **Permissions:** commands are tiered read/low/high/top, granted per device and off by default; the high tier asks again every time; every command goes into the audit log.
- **Revocation:** forget a single device, or **New key** (Khoá mới) rotates the certificate and forgets everyone at once.
- **Agent:** Unix socket `0600`, read-only by default ([ADR 0006](docs/adr/0006-agent-control-surface.md)).
- **Not done yet:** session takeover when a second machine appears, CSRF/DNS-rebinding protection for local IPC.

**No outbound connections unless you turn one on** (ADO, Jira, iCloud Drive) — no analytics, no crash reporter, no relay ([PRIVACY.md](PRIVACY.md)). Report security issues through private vulnerability reporting ([SECURITY.md](SECURITY.md)), not a public issue.

## Run

```sh
scripts/macos-app.sh       # build PocketDesk.app and copy it to /Applications; --no-install only builds
cd apps/android && ./gradlew installDebug   # Android phone, plugged in by cable
cargo install --path core/crates/cli && deskctl install   # for agents on this machine
```

- **Skip the build:** push a `v*` tag (or run the `Release` workflow) so CI builds the APK and `PocketDesk.app`, then creates a GitHub Release. The Mac app is ad-hoc signed, so on other machines remove the quarantine flag: `xattr -dr com.apple.quarantine /Applications/PocketDesk.app`.
- **Development:** `cd apps/macos && FOCUS_DEMO=1 swift run` (sample data in a temp dir), `swift test`; Rust core with `cd core && cargo test` ([apps/android](apps/android/README.md), [apps/macos](apps/macos/README.md)).

## Documentation

- **Design:** [architecture](docs/architecture.md), [protocol](docs/protocol.md), [flows](docs/flows.md), [ADR](docs/README.md).
- **Operations:** [roadmap](docs/roadmap.md), [cicd](docs/cicd.md), [agent](docs/agent.md).

## Acknowledgements

Thanks to [OpenDisplay](https://github.com/peetzweg/opendisplay) by Philip Poloczek and contributors: its public wire protocol ([PROTOCOL.md](https://github.com/peetzweg/opendisplay/blob/main/PROTOCOL.md)) and the "phone listens, Mac dials" role split were the main inspiration for this project's second-screen design. No code was copied; see [docs/README.md](docs/README.md).
