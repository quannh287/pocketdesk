# Dr. Unslopovich's diagnosis

Verdict: The admin window is a real Mac app; the Focus window it opens writes its task list in 2.7:1 gray and takes the focus ring off the only three buttons on screen.

Stack: SwiftUI (macOS 26) over a Rust core via UniFFI; `apps/macos/Sources/FocusDesk/Host/*` plus shared `Views.swift`.
Reviewed: running app, `/Applications/PocketDesk.app` at `6dda441` in demo mode (`FOCUS_DEMO=1`, `FOCUS_DEMO=focus`), Lumen theme, dark. Pages: Tasks (list + kanban + inspector), Thống kê, Thiết bị, Hoạt động, Cài đặt, and the Focus window. Top tasks: pick tasks and start a focus session; run the session.
Score: 16/24 Outpatient — Task path 3 · Truth 2 · Native fit 3 · States 3 · Access 1 · Specificity 4
Performance: Not profiled. Static leads below.

## Critical

- `Host/FocusWindow.swift:43,48,87,91,189,192,121` — the Focus window paints almost all of its text in `fg3`. Measured against `ink`: Lumen 2.70:1, Paper 2.39:1, Moss 2.92:1, Kanagawa 3.04:1, Midnight 3.07:1 — below 3:1 even as large text in five of seven themes. That covers every non-current task title, every `#id · state · P1` line, the "ĐANG FOCUS · n/n" header, the paused clock, and "Hết task trong phiên này". Done rows go to `fg3.opacity(0.6)`, roughly 1.7:1. → Use `fg2` (6.11:1 in Lumen) for idle rows and the header; keep `fg3` for separators only.
- `Host/FocusWindow.swift:111,208` — `.focusEffectDisabled()` on the Tạm dừng / Xong / Kết thúc group and on every `FocusRow`. With Full Keyboard Access on, those are the only controls in the window and none of them shows where focus is. → Drop the modifier, or draw a visible focus ring in `accent`.
- `Host/FocusWindow.swift:79` — the clock toggles pause through `.onTapGesture` on a `Text`. No pressed state, no keyboard path, and VoiceOver reads it as static text. The ⎵ shortcut lives on the Tạm dừng button, so it works, but the tap target itself is invisible. → Make it a `Button` with an accessibility label, or drop the gesture.

## Noticeable

- `FocusDeskApp.swift:36-41` — the Focus window comes back on launch from macOS saved state despite `.defaultLaunchBehavior(.suppressed)`. Observed twice: a fresh demo with no session opened "Focus" showing 25:00, "Hết task trong phiên này" and live Tiếp tục / Kết thúc buttons that send commands into no session. → Dismiss the window in `onAppear` when `!host.focus.isFocusing`.
- `Host/AgentSettings.swift:13-27` — the Quyền row only re-reads the lease on the `TimelineView` tick. Pressing "Cho phép 1 giờ" leaves the label on "Chỉ đọc" for up to 20 s. `agentLeaseUntil` is a plain call through to the engine, so nothing observable changes. → Mirror the lease into an observed property on `HostModel` and set it in `setAgentLease`.
- `Host/AgentSettings.swift:57-60` — `Agent.run` returns nil when `deskctl` is missing or the command fails, and the row just re-lists. A failed install looks identical to one that did nothing. → Surface the exit status in `host.error`.
- `Host/StatsPage.swift:38` + `core/crates/focus/src/history.rs:117-146` — "Theo giờ trong ngày" folds the whole history, while the chart directly above it is "14 ngày gần nhất". Nothing on screen says the periods differ; the y-axis reaching 600 phút for a one-hour bucket is the only hint. → Put the period in the title.
- `Host/AdminView.swift:721,745` — audit rows for a failure show command "Lỗi" and result "Lỗi" and no cause, which is the native-app form of "Oops! Something went wrong". → Carry the error text into the record and show it in the row's tooltip or a detail pane.
- `Host/AdminView.swift:468`, `Host/FocusWindow.swift:189` — the core's raw state (`New`) is shown as-is in a Vietnamese UI, in the inspector and under every Focus row. → Map it the way `outcome()` already maps audit outcomes.
- `Host/TasksBoard.swift:89` — columns are a fixed 250 pt, so five weekdays need ~1300 pt. At the window's default 1100 pt the Thứ 6 column is off-screen behind a horizontal scroll, and the board leaves roughly two-thirds of the window height empty. → Let columns share the width, or drop the fixed frame below a threshold.
- `Host/AdminView.swift:535-537` — the Sources page calls `FileManager.attributesOfItem` from inside the view body every 2 s. Synchronous disk I/O on the main thread for a timestamp nobody watches. Suspected only; not profiled. → Poll off the main actor, or read it when the page appears.
- `Host/FocusWindow.swift:104-106` — "Kết thúc" ends the session with one click, same size and style, immediately beside "Xong", which is the button pressed many times per session. No confirmation, no undo. → Give it a destructive role and confirm when a round is in progress.

## Minor

- `Host/SettingsPage.swift:4` — no `navigationTitle`, so the window title reads "PocketDesk" while the sidebar row says "Cài đặt". Every other page sets one.
- `Host/StatsPage.swift:43` and `Host/SettingsPage.swift:22` — these two pages paint `Color.ink` behind a native split view; Tasks, Nguồn, Thiết bị and Hoạt động use the system background. The seam shows at the sidebar.
- `Host/StatsPage.swift:115` — tile labels are `fg3` on `raise`: 2.21:1 in Lumen, 2.22:1 in Paper.
- `Host/FocusWindow.swift:119` — the connection dot in the Focus window carries its meaning in color alone, with no label and no text nearby.
- `Host/AdminView.swift:736` — `sparkles` is the catch-all principal icon in the audit log, so an agent and an unknown principal look the same.
- `Host/AgentSettings.swift:25-26` — "Cho phép 1 giờ" and "Khoá lại" are both always enabled, whatever the current lease is.

## Waived

- `tracked-caps-label` in `FocusWindow.swift:43,70` — the tracked monospace caps are the Focus screen's identity (JetBrains Mono, DESIGN.md), not an eyebrow above a web section.
- `status-dot` in `AdminView.swift:85` and `PhoneView.swift:72` — both dots sit beside their own text label.
- `unvirtualized-list` in `FocusWindow.swift:44` — a session holds a handful of tasks.
- `fixed-text-size` in `Views.swift:88` — sized relative to the `Check` shape's own size, not body text.

## Worth keeping

- The Focus window: the clock, the tree-branch sub-tasks and the round dots belong to this product and nothing else.
- Empty states everywhere (`ContentUnavailableView` on Tasks, Thiết bị, Hoạt động, Thống kê), each with a next step.
- ⌘N / ⌘⌫ / ⌘Z with a real `NSUndoManager` action name, and `deleteAction` disabling ⌘⌫ while the add field has focus.
- The kanban's "Chuyển sang" context menu as a keyboard and VoiceOver path around drag and drop.
- The Hoạt động rollup naming the commands nothing has ever called.

## Not checked

- Performance not profiled. No Instruments run, no Hangs trace.
- VoiceOver not run; Full Keyboard Access not switched on. The two keyboard findings come from the code and the screenshots.
- Only Lumen, dark, at 1200×760. Paper and the five other themes not viewed; contrast there is computed, not seen.
- Pocket/ (the iOS views) and the Android app are out of this scope.
- The pairing sheet (`FOCUS_PAIR=1`) and the approval `NSAlert` paths were not exercised.
