# Agent điều khiển PocketDesk

Bề mặt cho agent chạy **trên chính cái Mac đang chạy host** — Claude Code, Codex, Antigravity, Gemini CLI, OpenCode hay bất cứ client MCP nào ([ADR 0006](adr/0006-agent-control-surface.md)). Agent không đi qua mạng: nó nói chuyện với host bằng một Unix socket trong thư mục dữ liệu.

```
agent ──stdio (MCP/JSON-RPC)──▶ deskctl ──agent.sock (JSON/dòng)──▶ HostEngine ──▶ App::dispatch
```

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

Ba tool, mô tả là văn bản cố định (không nhét tiêu đề, ghi chú hay dữ liệu task vào mô tả). Kết quả luôn là một khối text chứa JSON; lỗi trả `isError: true` kèm lý do.

### `focus_state`

Không tham số. Trả `{rev, state}` — `rev` của module (tăng mỗi lệnh đổi state), `state` là snapshot Focus:

| Nhóm | Trường |
| --- | --- |
| Task | `tasks[]`: `id`, `title`, `type`, `state`, `priority`, `plannedOn` (`yyyy-MM-dd`, ngày dự kiến làm), `parentId`, `notes`, `estimate` (giờ), `completedWork` (giờ), `iteration`, `area`, `rev` |
| Dự án | `areas[]` (kèm `habit`, `log`), `officeHours`, `taskAreas` (id task → id dự án hiệu lực), `currentHabit` |
| Phiên | `selected[]` (task đã chọn cho phiên), `currentId`, `done[]`, `pomodoros` |
| Đồng hồ | `mode`, `phase`, `isFocusing`, `isRunning`, `startedAt`, `endsAt`, `remainingMs`, `elapsedMs`, `totalMs`, `round`, `overtime` |
| Khác | `syncedAt`, `error` |

Mọi `taskId` ở lệnh sau lấy từ `tasks[].id`. Task chỉ lồng tối đa hai tầng (cha → con).

### `focus_command`

`{action, args}`. Mọi lệnh cần lease; `deleteTask` còn hỏi lại trên Mac từng lệnh, trừ khi người ở Mac bật **Cho xoá task không hỏi lại**.

| Action | `args` |
| --- | --- |
| `addTask` | `{title, parentId?, priority? 1-4, notes?, estimate? giờ, plannedOn? "yyyy-MM-dd", area?}` |
| `editTask` | `{taskId, title?, parentId?, priority?, notes?, estimate?, plannedOn?, area?, state?}` — ít nhất một trường; `null` để xoá `parentId`/`estimate`/`plannedOn`, hoặc đưa `area` về tự động (`0` là không thuộc dự án nào); `state` là chuỗi tự do để soi gương state của ADO/Jira |
| `completeTask` | `{taskId, on: true\|false}` — đặt `state` thành `Done`/`New` |
| `deleteTask` | `{taskId}` — xoá cả task con; hiện hộp xác nhận trừ khi Settings đã tắt hỏi |
| `batch` | `{ops: [{action, args}]}` — tối đa 50 op `addTask`/`editTask`/`completeTask`/`deleteTask` |
| `addArea` · `editArea` | `{name, place: "office"\|"home", match?, habit?}` · `{areaId, …, paused?}` |
| `setOfficeHours` | `{days: [1-7], from: "HH:mm", to: "HH:mm"}` |
| `startHabit` · `logHabit` | `{areaId, day}` · `{areaId, day, add?, done?, skip?}` |
| `selectTask` · `toggleSelected` · `taskDone` | `{taskId}` |
| `toggleGroup` | `{groupId}` |
| `selectMode` | `{mode: "pomodoro" \| "timer"}` |
| `startFocus` · `stopFocus` · `pause` · `resume` | `{}` |

- **`plannedOn` là cột trên lưới tuần** (xem [flows](flows.md)): một ngày lịch như `"2026-12-11"`, mọi thứ trong tuần đều xếp được. `null` đưa task về cột `Chưa xếp`. `priority` chỉ còn là ưu tiên (1 cao nhất). Sức chứa một ngày là tổng `estimate` của task trong ngày, task cha lấy tổng của con ([ADR 0019](adr/0019-planned-day-on-task.md)).
- **`batch` là nguyên tử:** một op hỏng thì không op nào được áp dụng, trả về đúng lỗi của op đó. Chỉ một dòng audit và một `StateChanged`, nên board nhảy một phát — dùng để xếp lịch cả tuần hay dọn cột cuối ngày. Batch có `deleteTask` thì cả batch lên tier High, nên xoá 15 task chỉ hỏi một lần thay vì 15 lần. Action ngoài bốn cái trên và `batch` lồng nhau bị từ chối `BadArgs`: batch không được dùng để né hộp xác nhận.
- **`rev`:** thêm `rev` (lấy từ task trong `focus_state`) vào `editTask`, `completeTask`, `deleteTask` để host từ chối bằng `Conflict` khi task đã đổi, thay vì ghi đè.

```json
{"action": "batch", "args": {"ops": [
  {"action": "editTask", "args": {"taskId": 12, "plannedOn": "2026-12-11", "rev": 3}},
  {"action": "completeTask", "args": {"taskId": 15, "on": true}}
]}}
```

### `audit_tail`

`{limit?}` — mặc định 20, tối đa 200. Trả mảng bản ghi mới nhất trước: ai (`local-user`, `device:<id>`, `agent:<nhãn>`), lệnh gì, kết quả ra sao, kể cả lệnh bị từ chối.

## Quyền

- **Đọc luôn được:** `focus_state`, `audit_tail`.
- **Ra lệnh cần lease:** người ở Mac bật trong Settings › Agent (**Cho phép 1 giờ**), hết giờ tự khoá. Không lease thì lệnh trả `Denied`.
- **Lệnh High hỏi từng lệnh** (`deleteTask`, `batch` có xoá): hộp xác nhận native. Gộp nhiều lần xoá vào một `batch` để chỉ hỏi một lần.
- **Tắt hỏi khi xoá:** Settings › Agent › **Cho xoá task không hỏi lại**. Chỉ có tác dụng trong thời gian lease và tự tắt khi lease hết; Top thì không bao giờ tắt được.
- **Top không cấp cho agent** — `reveal` bí mật sẽ là quyền riêng khi có module `vault`.
- Mọi lệnh đi qua `App::dispatch`, nên nhật ký ghi `agent:<nhãn>` cho cả lệnh bị từ chối. Nhãn lấy từ `POCKETDESK_AGENT` (mặc định `deskctl`).

Xác thực người gọi là **quyền đọc file**: `agent-token` và `agent.sock` đều `0600` trong thư mục host, nên chỉ tiến trình chạy dưới user đó mới vào được. Không có cổng TCP nào mở ra.

## Giao thức socket

Mỗi dòng một request JSON, mỗi dòng một reply `{"ok": …}`:

| Op | Request | Reply |
| --- | --- | --- |
| `hello` | `{token, op}` | `{host, leaseUntil, modules}` |
| `state` | `{token, op, module}` | `{rev, state}` |
| `cmd` | `{token, op, module, action, args}` | `{}` hoặc `{"ok":false,"error":"Denied"}` |
| `audit` | `{token, op, limit}` | mảng bản ghi, mới nhất trước |

Lỗi hay gặp: `badToken` (token sai), `Denied` (chưa có lease), `BadArgs` (sai tên tham số — xem bảng trên), `Conflict` (`rev` cũ), `Unknown` (không có action hoặc task đó).

## Chẩn lỗi

- **Agent không thấy tool:** khởi động lại agent; kiểm bằng `deskctl status`.
- **`không nối được PocketDesk`:** app Mac chưa chạy, hoặc chạy bản cũ chưa có socket — mở lại PocketDesk.
- **Lệnh trả `Denied`:** lease hết hạn, bật lại trong Settings › Agent.
- **Thử tay không cần agent:** `deskctl state`, `deskctl do focus completeTask '{"taskId":5,"on":true}'`, `deskctl audit 20`.

## Chưa làm

- **Job cho việc dài:** mọi lệnh Focus trả về ngay; thêm khi có lệnh chạy lâu.
- **Quyền theo từng agent:** lease là một công tắc chung, chưa phân biệt Claude Code với Codex.
- **Windows/Linux:** socket là Unix; named pipe và cách nhận diện người gọi còn để ngỏ.
- **Module khác:** mới có `focus`; `vault` và `control` thêm tool khi crate đó có thật.
