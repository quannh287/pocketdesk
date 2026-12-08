# Handoff

> Generated: 2026-12-08
> Project: ado-focus-desk (Pocketdesk), branch `feat/kindle-panel` (uncommitted)
> Session summary: Turn a jailbroken Kindle Paperwhite 3 into a desk Focus panel. The host-side HTTPS "panel" surface, FFI and macOS UI are done; the KOReader plugin is half written; the ADR and docs are not started.

## Goal

The user's request: "viết ADR, docs và làm những gì làm được khi tôi jailbreak kindle". Build everything that can be done before the user's Kindle PW3 is jailbroken:
- the Rust host panel surface;
- the macOS "Thêm Kindle" UI;
- a KOReader plugin (`apps/kindle/pocketdesk.koplugin/`) that shows the Focus clock and widgets and sends Low-tier commands;
- the ADR and the docs.

Do not commit or open a PR unless the user asks. Report to the user in Vietnamese.

## Current State

**Working (verified):**
- **Host panel:** `core/crates/host/src/panel.rs` and the integration test `core/crates/host/tests/panel.rs` pass, covering 401, long-poll wake, command dedup, deleteTask → `denied`, and forget → 401.
  - HTTPS on port 47731 with the host's self-signed cert.
  - Bearer token per panel; Principal `Device("panel:<id>")` with Read + Low grants.
  - Routes: `GET /v1/focus?after=<rev>&tzMs=<ms>`, which long-polls up to 50 s and returns `{rev, hostNow, state, today}`; and `POST /v1/cmd {id, module, action, args}`, which returns `{cmdId, ok, error?}`.
- **Focus module:** `focus::today()` query plus the test in `core/crates/focus/tests/history.rs`.
- **Session TLS:** `session::tls::accept_open` does server-only TLS for the panel.
- **FFI:** `add_panel`, `panels`, `forget_panel`, `PanelRecord`. Swift bindings were regenerated.
- **macOS UI** (`HostModel.swift`, `PhoneView.swift`): toolbar "Thêm Kindle" saves `pocketdesk.json`, a `KindleList` sits at the bottom, and "Quên Kindle" asks for confirmation. It builds, but has **not** been checked visually (the screenshot came out black because Screen Recording permission is missing).
- **hostd:** `--kindle` writes `DIR/pocketdesk.json`. OpenSSL with `-CAfile host.pem -verify_return_error` verified OK against it and got HTTP 200. LuaSec uses OpenSSL, so `cafile` pinning works.
- **Plugin logic:** `apps/kindle/pocketdesk.koplugin/logic.lua` passes `luajit apps/kindle/test_logic.lua` ("logic ok").

**Not done:** `_meta.lua`, `client.lua` and `main.lua` of the plugin; `apps/kindle/README.md`; the ADR; the docs; i18n sync; the full core CI gate.

## Files in Play

| File | Why It Matters |
|------|---------------|
| `core/crates/host/src/panel.rs` | Panel server: constants, `Panel`, `serve`, `route`, `focus`, `command`, `setup_json`, `lan_ip` |
| `core/crates/host/src/lib.rs` | `HostConfig.panel_port`; Inner fields `state_rev`, `panels`, `panel_*`; engine methods `add_panel`, `panels`, `forget_panel`, `panel_addr`; `new_key` clears panels |
| `core/crates/host/tests/panel.rs` | End-to-end panel test over loopback TLS |
| `core/crates/session/src/tls.rs` | `accept_open` (no client auth) |
| `core/crates/focus/src/{history,state,lib}.rs` | `today()` and the `"today"` query arm |
| `core/crates/host-ffi/src/lib.rs` | FFI panel API; `panel_port: Some(DEFAULT_PORT)` |
| `core/crates/host/examples/hostd.rs` | `--kindle` flag |
| `apps/macos/Sources/FocusDesk/Host/{HostModel,PhoneView}.swift` | Kindle add, list and forget UI (new Vietnamese strings) |
| `apps/kindle/pocketdesk.koplugin/logic.lua` | Pure view logic ported from Android `Model.kt`: clock, mode label, sprint, timeline, actions |
| `apps/kindle/test_logic.lua` | LuaJIT test for logic.lua |
| `apps/kindle/mock/panel.html` | Final layout mock, both orientations; the reference for `main.lua` |
| `~/.claude/plans/brainstorming-about-using-wiht-snuggly-nautilus.md` | Approved plan, in Vietnamese |
| `apps/android/app/src/main/kotlin/dev/pocketdesk/{FocusScreen,Model}.kt`, `res/values/strings.xml` | Source of truth for the clock logic and Vietnamese strings |

## What Has Been Tried (and Why It Failed)

### Artifact publish
- **What:** publishing the mock as a claude.ai Artifact.
- **Why it failed:** gateway credential, no claude.ai login. The mock is a local HTML file instead; don't retry.

### Long-poll from KOReader
- **What:** having the Kindle use the 50 s long-poll.
- **Why it failed:** never tried. It was ruled out because KOReader is single-threaded and a blocking HTTP call freezes the UI. Short-poll about every 15 s with socketutil timeouts, and poll immediately after a command. The server supports both modes.

### Plan said `hyper` / a new `core/crates/panel` crate
- **What:** the approved plan's layout.
- **Why it changed:** the implementation went with `httparse` and a hand-rolled one-request-per-connection loop inside the `host` crate, which is smaller and already tested. Don't refactor it.

### logic test failure
- **What:** the paused-resume test fixture.
- **Why it failed:** the fixture lacked `isFocusing = true`. Fixed.

## Current Best Theory

Finish the plugin with three thin files on top of `logic.lua`:

- **`client.lua`:**
  - Read `/mnt/us/pocketdesk.json` (`{name, url, cert, token}`).
  - Write `cert` to `DataStorage:getSettingsDir()/pocketdesk.pem`.
  - Make requests with `ssl.https` using `cafile`, `verify = "peer"`, `Authorization: Bearer`, and socketutil timeouts.
  - Generate a random cmd `id` per tap, reuse it on retry, and do no optimistic update.
- **`main.lua`:**
  - A WidgetContainer plugin with a menu entry "PocketDesk", opening a full-screen widget laid out like the mock.
  - Layout, top to bottom: clock, round dots, current task, action pills; then Hôm nay, Agent | Lịch, Sprint and Task còn lại.
  - `UIManager:scheduleIn` for the clock tick and poll.
  - Partial refresh (`"fast"`/`"ui"`) for the clock; `"full"` on phase change.
  - `os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver 1")` while open, set back to 0 on close.
  - On disconnect, keep the last frame, show "mất kết nối từ HH:mm" and disable the buttons.
- **`_meta.lua`:** `{ name = "pocketdesk", fullname = _("PocketDesk"), description = ... }`.

## Nếu Kindle chưa (hoặc không) jailbreak được — phương án B

Chưa làm gì cho phương án này; chỉ là hướng đi, cần người dùng chốt trước khi code.

- **Kiểm tra trước:** firmware PW3 (Settings → Device Options → Device Info) có jailbreak được không, theo wizard trên kindlemodding.org. Nếu có, ưu tiên jailbreak; phương án B kém hơn rõ rệt.
- **Còn lại gì khi không jailbreak:** chỉ có **Experimental Browser** của Kindle (WebKit cũ). Không chạy được plugin, không gọi `lipc`, không cài cert.
- **Vướng 1 — TLS:** panel chỉ nhận TLS 1.3, trình duyệt Kindle nhiều khả năng chỉ hỗ trợ TLS 1.2, và cert tự ký sẽ bị cảnh báo hoặc chặn, không ghim được. Thực tế phải phục vụ **HTTP thường trên LAN**.
- **Vướng 2 — màn hình ngủ:** screensaver bật sau vài phút. Mẹo `~ds` gõ vào ô tìm kiếm có thể đã bị bỏ ở firmware 5.x, cần thử trên máy. Nếu không tắt được thì panel chỉ dùng được khi chạm đánh thức.
- **Vướng 3 — refresh:** trình duyệt flash toàn màn hình mỗi lần tải lại. Đồng hồ chỉ nên cập nhật theo phút (meta refresh 60 s), không có giây.
- **Hình dạng đề xuất:** route `GET /kindle?t=<token>` trả **một trang HTML tĩnh, chỉ đọc**, render sẵn ở host (CSS đơn giản, không JS hiện đại), `<meta http-equiv="refresh" content="60">`. Không có nút lệnh, vì HTTP thường cộng token trong URL thì ai trên LAN cũng đọc lén được.
- **Bảo mật:** đây là nới lỏng so với ADR (HTTP thường, token trong URL, bị lộ trong lịch sử trình duyệt). Giới hạn bằng: chỉ đọc, token riêng bật/tắt được ở Mac, mặc định tắt. Phải ghi rõ trong ADR 0017 như một biến thể, hoặc làm ADR riêng.
- **Đã nghiên cứu (cộng đồng):** người dùng Kindle chưa jailbreak thường mở trang web đơn giản trong trình duyệt và chấp nhận màn ngủ. Còn bản jailbreak thì dùng `eips` vẽ PNG do server render (kiểu TRMNL).
- **Hỏi người dùng trước khi làm:** chấp nhận HTTP chỉ đọc không? Có cần nút không (nếu có thì phải tìm cách khác như TLS 1.2 kèm chấp nhận cảnh báo cert)?

## Next Steps

1. Write `apps/kindle/pocketdesk.koplugin/{_meta.lua,client.lua,main.lua}` as above. Use KOReader's `gettext` as `t` for `logic.mode_label` and `logic.actions`. The command for "Bắt đầu" is `start` with `{mode}`. Check the real focus action names in `core/crates/focus/src/state.rs` before hard-coding them (the logic uses `start`, `pause`, `resume`, `taskDone`, `stopFocus`). Verify each name exists, and fix `logic.lua` and its test if not.
2. `luac -p`/`luajit -bl` syntax-check the new Lua files (KOReader modules can't be loaded off-device). Optionally run them in the KOReader desktop emulator if the user has it.
3. Write `apps/kindle/README.md`:
   - jailbreak pointer to kindlemodding.org (block OTA first, then KUAL + KOReader);
   - copy the `.koplugin` to `/mnt/us/koreader/plugins/`;
   - "Thêm Kindle" on the Mac, then copy `pocketdesk.json` to the Kindle root;
   - keep it charging.
4. **Write the ADR as `docs/adr/0017-kindle-panel.md`.** 0016 is already taken by `0016-pomodoro-overtime.md`. In Vietnamese, following the existing ADR format. It is a bounded exception to ADR 0003/0004:
   - HTTPS with the pinned host cert;
   - revocable per-panel token;
   - Read + Low only;
   - port 47731, bound only once a panel exists;
   - a new key drops all panels;
   - does not take the phone's single session slot.
5. Update the docs:
   - `docs/protocol.md`: a panel section with the routes, the `{rev, hostNow, state, today}` response, the ack shape, limits (8 connections, 64 KiB, 10 s read timeout, 50 s poll, 32-id dedup), and the 401 `badToken`.
   - `docs/flows.md`: the "Thêm Kindle" flow.
   - `docs/roadmap.md` progress, `README.md`, and `docs/README.md` (ADR index), plus `docs/architecture.md` if it lists surfaces.
6. Run `scripts/i18n-sync.sh` for the new Swift strings.
7. Run `cd apps/macos && FOCUS_DEMO=1 FOCUS_PAGE=devices swift run` and look at the Kindle list. If screenshots stay black, ask the user to look.
8. Core gate: `cd core && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings && cargo test --workspace`. `panel.rs` has a `cfg(unix)` `OpenOptionsExt` and no macOS-only cfg, so `cargo ndk` clippy is optional.
9. Report to the user in Vietnamese: what's done, and what only the real Kindle can verify (LuaSec TLS on device, ghosting/refresh, screensaver, battery, touch sizes).

## Key Constraints

- **Language:** prose, plans and docs in Vietnamese. Code, comments and identifiers in English.
- **Comments:** one line, why not what.
- **Commits:** Conventional Commits with **no agent attribution**. Commit or push only when asked.
- **i18n:** Swift user text goes through `Text` literals or `String(localized:)`. The plugin uses gettext and reuses the Android `strings.xml` wording.
- **UI:** use the DESIGN.md tokens and SF Symbols, never Unicode glyphs as icons.
- **Business-behavior changes** update README, roadmap, protocol, flows and the ADR in the same change.
- **Layout decisions the user settled:**
  - paper-white background;
  - JetBrains Mono, from the Android app's font;
  - widget order: Hôm nay → Agent | Lịch → Sprint (full width) → Task còn lại (full width, **stacked below Sprint**, not side by side);
  - machine tiles (CPU, RAM, battery and so on) are optional and **off by default**.
- **Ponytail mode is active:** minimal code, mark deliberate shortcuts with `ponytail:`.
- **Already stopped:** the background `hostd` (PID 49564). Its setup files remain in `/tmp/pd-kindle/` (`pocketdesk.json`, `host.pem`) for manual curl tests.

## Memory Pointers

- Observations:
  - #9691: decision to use a separate HTTPS panel surface, not the session protocol.
  - #9710: panel surface design.
  - #9725, #9726: Android clock semantics ported to Lua.
  - #9728, #9729: hostd `--kindle` and the OpenSSL pinning check.
  - #9690: final widget layout.
- Searches worth re-running: `search "kindle panel"`, `search "KOReader plugin"`.
