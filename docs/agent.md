# Agent điều khiển PocketDesk

Bề mặt cho agent chạy **trên chính cái Mac đang chạy host** — Claude Code, Codex, Antigravity, Gemini CLI, OpenCode hay bất cứ client MCP nào ([ADR 0006](adr/0006-agent-control-surface.md)). Agent không đi qua mạng: nó nói chuyện với host bằng một Unix socket trong thư mục dữ liệu.

```
agent ──stdio (MCP/JSON-RPC)──▶ deskctl ──agent.sock (JSON/dòng)──▶ HostEngine
                                                    focus, sound ──▶ module trong App
                                                    ado, jira, devices ──▶ agent_ops
                                                    app ──▶ agent_ops ──▶ app Swift
```

**Dùng lần đầu:** cài cho agent (mục dưới), khởi động lại agent, bật **Cho phép 1 giờ** trong Cài đặt › Agent, rồi nói việc cần làm bằng lời thường. Ví dụ theo việc ở [Kịch bản](#kịch-bản).

## Cài

Cách thường dùng: **PocketDesk › Cài đặt › Agent** (cần bản cài trong `/Applications`, dựng bằng `scripts/macos-app.sh`). `deskctl` nằm sẵn trong app bundle, mỗi agent một dòng với nút **Cài** / **Gỡ**; agent chưa có trên máy hiện "Chưa dùng trên máy này". Cài xong phải khởi động lại agent đó thì nó mới đọc config mới.

Bằng dòng lệnh — `deskctl` nằm trong app, thêm vào PATH nếu muốn gõ tay:

```sh
ln -sf /Applications/PocketDesk.app/Contents/MacOS/deskctl /usr/local/bin/deskctl
```


```sh
deskctl status                 # agent nào trên máy đang trỏ về đây
deskctl install                # cài cho mọi agent đã có config
deskctl install codex          # chỉ một agent: claude | codex | antigravity | gemini | opencode
deskctl install ~/.config/foo/mcp.json   # agent khác: truyền thẳng đường dẫn config
deskctl uninstall              # gỡ, chỉ xoá entry của mình
```

Mỗi agent có một chỗ và một cách khai báo riêng, `deskctl` biết cả ba dạng:

| Agent | File | Khai báo |
| --- | --- | --- |
| Claude Code | `~/.claude.json` | `mcpServers.pocketdesk = {command, args}` |
| Codex | `~/.codex/config.toml` | `[mcp_servers.pocketdesk]` (TOML, sửa bằng `toml_edit` nên phần còn lại giữ nguyên từng byte) |
| Antigravity | `~/.gemini/antigravity/mcp_config.json` | như Claude Code |
| Gemini CLI | `~/.gemini/settings.json` | như Claude Code |
| OpenCode | `~/.config/opencode/opencode.json` | `mcp.pocketdesk = {type:"local", command:[exe,"mcp"], enabled:true}` |

Quy tắc khi ghi: giữ nguyên mọi server khác, để bản sao `*.pocketdesk-backup` quyền `600` cạnh file, ghi atomically, và **từ chối nếu đường dẫn là symlink** (stow, home-manager) để không sửa xuyên qua dotfile gốc. File JSON bị pretty-print lại (khoá sắp xếp); file TOML thì không đổi gì ngoài phần của mình.

## Tool

Năm tool, mô tả là văn bản cố định (không nhét tiêu đề, ghi chú hay dữ liệu task vào mô tả). Kết quả luôn là một khối text chứa JSON; lỗi trả `isError: true` kèm lý do.

### `focus_state`

Không tham số. Trả `{rev, state}` — `rev` của module (tăng mỗi lệnh đổi state), `state` là snapshot Focus:

| Nhóm | Trường |
| --- | --- |
| Task | `tasks[]`: `id`, `title`, `type`, `state`, `priority`, `plannedOn` (`yyyy-MM-dd`, ngày dự kiến làm), `parentId`, `notes`, `estimate` (giờ), `completedWork` (giờ), `iteration`, `area`, `rev` |
| Dự án | `areas[]` (kèm `habit`, `log`), `officeHours`, `taskAreas` (id task → id dự án hiệu lực), `currentHabit`, `currentArea` |
| Phiên | `selected[]` (task đã chọn cho phiên), `currentId`, `done[]`, `pomodoros` |
| Đồng hồ | `mode`, `phase`, `isFocusing`, `isRunning`, `startedAt`, `endsAt`, `remainingMs`, `elapsedMs`, `totalMs`, `round`, `overtime` |
| Khác | `syncedAt`, `error` |

Mọi `taskId` ở lệnh sau lấy từ `tasks[].id`. Task chỉ lồng tối đa hai tầng (cha → con).

### `focus_command`

`{action, args}`. Mọi lệnh cần lease, và có lease thì chạy ngay, kể cả xoá. Lệnh tạo ra task hoặc dự án trả `{created: [id]}` theo thứ tự.

| Action | `args` |
| --- | --- |
| `addTask` | `{title, parentId?, priority? 1-4, notes?, estimate? giờ, plannedOn? "yyyy-MM-dd", area?}` |
| `editTask` | `{taskId, title?, parentId?, priority?, notes?, estimate?, plannedOn?, area?, state?}` — ít nhất một trường; `null` để xoá `parentId`/`estimate`/`plannedOn`, hoặc đưa `area` về tự động (`0` là không thuộc dự án nào); `state` là chuỗi tự do để soi gương state của ADO/Jira |
| `completeTask` | `{taskId, on: true\|false}` — đặt `state` thành `Done`/`New` |
| `deleteTask` | `{taskId}` — xoá cả task con, chỉ trong PocketDesk; task ADO còn trong sprint sẽ về lại ở lần đồng bộ sau |
| `setCompletedWork` | `{taskId, hours}` — sửa số giờ đo được |
| `setSprint` · `setTimer` | `{name}` · `{overtimeMinutes?, autoNext?}` |
| `batch` | `{ops: [{action, args}]}` — tối đa 50 op `addTask`/`editTask`/`completeTask`/`deleteTask` |
| `addArea` · `editArea` | `{name, place: "office"\|"home", match?, habit?}` · `{areaId, …, paused?}` |
| `setOfficeHours` | `{days: [1-7], from: "HH:mm", to: "HH:mm"}` |
| `startArea` · `assignTime` | `{areaId, day, taskId?}` focus cả dự án, không cần chọn task · `{areaId, day, taskId, ms?}` ghi giờ trong `log[day].looseMs` vào một task; `taskId: null` là không ghi ([ADR 0034](adr/0034-focus-by-project.md)) |
| `startHabit` · `logHabit` | `{areaId, day}` · `{areaId, day, add?, ms?, bestMs?, done?, skip?}` — `add` chỉ tính cho thói quen đếm số (với bài tập chú ý là số lần lơ đãng); thói quen theo phút tính giờ bằng `startHabit` hoặc cộng `ms`, hoặc đánh dấu bằng `done` |
| `selectTask` · `toggleSelected` · `taskDone` | `{taskId}` |
| `toggleGroup` | `{groupId}` |
| `selectMode` | `{mode: "pomodoro" \| "timer"}` |
| `startFocus` · `stopFocus` · `pause` · `resume` | `{}` |

- **`plannedOn` là cột trên lưới tuần** (xem [flows](flows.md)): một ngày lịch như `"2026-12-11"`, mọi thứ trong tuần đều xếp được. `null` đưa task về cột `Chưa xếp`. `priority` chỉ còn là ưu tiên (1 cao nhất). Sức chứa một ngày là tổng `estimate` của task trong ngày, task cha lấy tổng của con ([ADR 0019](adr/0019-planned-day-on-task.md)).
- **Thói quen** là dự án có `habit`: `{days: [1-7, 1 là thứ Hai], unit: "time"|"count", target, noun?}`; `target` tính bằng phút khi `unit` là `time`. `habit: null` biến nó lại thành dự án thường. Dự án không xoá được, chỉ `paused` ([ADR 0031](adr/0031-habits.md)).
- **`batch` là nguyên tử:** một op hỏng thì không op nào được áp dụng, trả về đúng lỗi của op đó. Chỉ một dòng audit và một `StateChanged`, nên board nhảy một phát — dùng để xếp lịch cả tuần hay dọn cột cuối ngày. Action ngoài bốn cái trên và `batch` lồng nhau bị từ chối `BadArgs`.
- **`rev`:** thêm `rev` (lấy từ task trong `focus_state`) vào `editTask`, `completeTask`, `deleteTask` để host từ chối bằng `Conflict` khi task đã đổi, thay vì ghi đè.

```json
{"action": "batch", "args": {"ops": [
  {"action": "editTask", "args": {"taskId": 12, "plannedOn": "2026-12-11", "rev": 3}},
  {"action": "completeTask", "args": {"taskId": 15, "on": true}}
]}}
```

### `pocketdesk_read`

`{what, args?}`. Luôn đọc được, không gọi mạng, không đổi gì.

| `what` | Trả về |
| --- | --- |
| `agent.status` · `agent.job` `{id}` | lease còn tới khi nào · kết quả một lệnh chạy lâu |
| `focus.view` `{now, filter?}` | trang Hôm nay và Tuần; `now` là giờ địa phương `yyyy-MM-ddTHH:mm` |
| `focus.stats` · `focus.today` `{tzMs?}` | lịch sử focus |
| `ado.config` · `ado.pending` | kết nối (không có PAT) · task đang lệch với ADO |
| `jira.config` · `jira.rules` · `jira.defaultRules` · `jira.progress` · `jira.runs` · `jira.run` `{id}` | kết nối, mapping, tiến độ, lịch sử nhập |
| `devices.list` · `sound.state` | điện thoại và Kindle đã ghép · trình phát |
| `app.state` | trang đang mở, mọi cài đặt, mix nhạc, ghim cửa sổ |

### `pocketdesk_command`

`{module, action, args?}`. Cần lease; **[hỏi]** là người ở Mac duyệt từng lần ([ADR 0033](adr/0033-agent-controls-the-whole-app.md)).

| Module | Lệnh |
| --- | --- |
| `ado` | `sync` · `push {rows: [{id, targetWork?, targetState?, targetPriority?}]}` **[hỏi]** · `setConfig {org?, project?, team?}` **[hỏi]** · `clearConfig` **[hỏi]** |
| `jira` | `preview` · `apply {keys, dryRun?}` **[hỏi, trừ dryRun]** · `retryFailed {runId}` **[hỏi]** · `cancel` · `check` · `catalog {refresh?}` · `itemHistory {id}` · `setRules {types?, taskStates?, states?, priorities?}` **[hỏi]** · `setConfig {email?, extraJql?, keyField?, areaPath?, sprintRoot?, anchorSprint?, anchorDate?, syncComments?}` **[hỏi]** · `clearConfig` **[hỏi]** |
| `devices` | `forget {fp}` **[hỏi]** · `forgetPanel {id}` **[hỏi]** · `newKey` **[hỏi]** |
| `sound` | `play {preset}` · `stop` · `shuffle` · `setMaster {level}` · `setTick {on}` · `setHush {on}` |
| `app` | `open {page}` · `showPairing` · `dismissError` · `set {<khoá trong app.state.settings>}` · `addKindle` **[hỏi]** |
| `app` (âm thanh) | `sound {name, on?, volume?}` · `applyPreset` · `savePreset` · `deletePreset {name}` · `renamePreset {from, to}` · `shuffle` · `stopSounds` |
| `app` (ghim) | `windows` · `pin {windowId}` · `unpin {windowId}` · `peek` |

- **`push`:** trường bỏ trống lấy giá trị đề xuất trong `ado.pending`; `null` là không ghi trường đó.
- **`set`:** kiểm mọi giá trị trước, sai một khoá thì không khoá nào được áp dụng.
- **Quá 20 giây:** trả `{job, running: true}`, đọc tiếp bằng `agent.job`.

Khoá của `app.set` (giá trị hiện tại nằm trong `app.state` › `settings`):

| Khoá | Giá trị |
| --- | --- |
| `theme` · `appIcon` · `appPresence` | `lumen`, `midnight`, `everforest`, `paper` · `clay`, `flat`, `pocket`, `dial`, `desk` · `dock`, `menuBar` |
| `openAtLogin` | bật/tắt; chỉ với bản trong `/Applications` |
| `liveWallpaper` | bật/tắt hình nền động trên mọi màn hình |
| `wallpaperScene` | cảnh của hình nền động: `followFocus`, `solarSystem`, `blackHole` |
| `attentionScene` | cảnh của màn Tập chú ý: `solarSystem`, `blackHole` |
| `place` · `boardWeekend` | `auto`, `all`, `office`, `home` · hiện T7 và CN trên lưới tuần |
| `pinOnFocus` · `pinWholeDisplay` · `pinFullScreen` | bật/tắt |
| `pinMode` · `pinIntensity` · `pinNudgeSeconds` | `dim`, `blur` · 0.2–1 · 0–600, 0 là tắt |
| `soundOnFocus` | tên preset, `_last` là mix gần nhất, `""` là không |
| `soundHushOnBreak` · `soundStopOnEnd` · `soundMaster` | bật/tắt · bật/tắt · 0–1 |
| `soundAutoEveryMinutes` · `soundMuteAfterMinutes` | 1–1440, `null` là tắt |
| `tick` · `tickFocusOnly` · `tickRush` | bật/tắt |
| `tickKind` · `tickVolume` | `wall`, `desk`, `alarm` · 0–1 |

### `audit_tail`

`{limit?}` — mặc định 20, tối đa 200. Trả mảng bản ghi mới nhất trước: ai (`local`, `device:<id>`, `agent:<nhãn>`), lệnh gì, kết quả ra sao, kể cả lệnh bị từ chối.

## Quyền

- **Đọc luôn được:** `focus_state`, `pocketdesk_read`, `audit_tail`.
- **Ra lệnh cần lease:** người ở Mac bật trong Settings › Agent (**Cho phép 1 giờ**), hết giờ tự khoá. Không lease thì lệnh trả `Denied`.
- **Có lease thì xoá không hỏi,** vì chỉ xoá bản trong PocketDesk, không đụng ADO hay Jira.
- **Vẫn hỏi từng lần:** các lệnh đánh dấu **[hỏi]**. Hộp thoại ghi rõ đối tượng, Return là "Từ chối", tự hết hạn sau 30 giây.
- **Chỉ làm được ở Mac:** PAT và token, địa chỉ máy chủ ADO/Jira, cấp lease, duyệt ghép điện thoại, thoát app.
- Nhật ký ghi `agent:<nhãn>` cho cả lệnh bị từ chối. Nhãn lấy từ `POCKETDESK_AGENT` (mặc định `deskctl`).

Xác thực người gọi là **quyền đọc file**: `agent-token` và `agent.sock` đều `0600` trong thư mục host, nên chỉ tiến trình chạy dưới user đó mới vào được. Không có cổng TCP nào mở ra.

## Kịch bản

| Bạn nói | Agent gọi |
| --- | --- |
| "Xếp việc tuần này" | `focus.view` → `focus_command batch` gồm các `editTask {taskId, plannedOn}` |
| "Tạo thói quen đọc sách T2-T4-T6, 10 trang" | `addArea {name, place: "home", habit: {days: [1,3,5], unit: "count", target: 10, noun: "trang"}}` |
| "Bắt đầu focus task X, bật nhạc" | `toggleSelected {taskId}` → `startFocus` → `sound.play {preset}` |
| "Chốt giờ hôm nay lên ADO" | `ado.pending` → `ado.push {rows}` → bạn duyệt hộp thoại |
| "Nhập ticket Jira mới" | `jira.preview` → `jira.apply {keys, dryRun: true}` → `jira.apply {keys}` → bạn duyệt → `jira.progress` |
| "Dọn task cục bộ đã xong" | `focus_state` → `batch` gồm các `deleteTask` |

Agent nên đọc `agent.status` trước khi làm việc dài, dùng `rev` khi sửa task, và **không tự thử lại** lệnh vừa bị từ chối.

## Giao thức socket

Mỗi dòng một request JSON, mỗi dòng một reply `{"ok": …}`:

| Op | Request | Reply |
| --- | --- | --- |
| `hello` | `{token, op}` | `{host, leaseUntil, modules}` |
| `state` | `{token, op, module}` | `{rev, state}` |
| `cmd` | `{token, op, module, action, args}` | kết quả của lệnh, hoặc `{"ok":false,"error":"Denied"}` |
| `read` | `{token, op, what, args}` | tuỳ `what` |
| `audit` | `{token, op, limit}` | mảng bản ghi, mới nhất trước |

Lỗi hay gặp: `badToken` (token sai), `Denied` (chưa có lease, hoặc người ở Mac từ chối), `onlyOnTheMac` (khoá chỉ người sửa được), `appNotAnswering` (app không trả lời), `BadArgs` (sai tên tham số — xem bảng trên), `Conflict` (`rev` cũ), `Unknown` (không có action hoặc task đó).

## Chẩn lỗi

- **Agent không thấy tool:** khởi động lại agent; kiểm bằng `deskctl status`.
- **`không nối được PocketDesk`:** app Mac chưa chạy, hoặc chạy bản cũ chưa có socket — mở lại PocketDesk.
- **Lệnh trả `Denied`:** xem `deskctl read agent.status`; lease hết hạn thì bật lại trong Settings › Agent.
- **Thử tay không cần agent:** `deskctl state`, `deskctl do focus completeTask '{"taskId":5,"on":true}'`, `deskctl audit 20`.

## Thêm lệnh mới cho agent

1. **Chọn chỗ:** việc của module `focus`/`sound` thêm vào module đó; việc gọi mạng hoặc của host thêm vào `core/crates/host/src/agent_ops.rs`; việc chỉ app làm được thêm vào `AgentControl.swift`.
2. **Chọn tầng** trong `tier`: Low nếu hoàn tác được trên Mac này. Nếu rời khỏi Mac hoặc không hoàn tác được thì là Top, thêm vào `TOP`, và cho `prepare` trả về đúng những dòng sẽ hiện trong hộp thoại.
3. **Không mở đường tới bí mật:** không trả token, không cho đổi nơi token được gửi tới.
4. **Ghi mô tả** trong `core/crates/mcp/src/lib.rs` và bảng ở tài liệu này; thêm lệnh Top thì thêm câu cho `HostModel.describe`.
5. **Kiểm:** test ở `core/crates/host/tests/agent_ops.rs`, rồi lái bản demo:

```sh
cd apps/macos && FOCUS_DEMO=1 FOCUS_AGENT=1 swift run
POCKETDESK_DIR=$(ls -td $TMPDIR/pd-demo-* | head -1) deskctl read app.state
```

## Chưa làm

- **Quyền theo từng agent:** lease là một công tắc chung, chưa phân biệt Claude Code với Codex.
- **Windows/Linux:** socket là Unix; named pipe và cách nhận diện người gọi còn để ngỏ.
- **`vault` và `control`:** thêm lệnh khi crate đó có thật.
