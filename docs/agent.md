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

| Tool | Làm gì |
| --- | --- |
| `focus_state` | Toàn bộ state Focus: cây task, task đang chọn, đồng hồ, pha, `rev` |
| `focus_command` | Chạy một lệnh Focus (xem bảng tham số dưới) |
| `audit_tail` | Nhật ký kiểm toán mới nhất: ai làm gì, kết quả ra sao |

Tham số `focus_command` (mọi id là `id` số lấy từ `focus_state`):

| Action | Tham số |
| --- | --- |
| `addTask` | `{title, parentId?, priority? 1-4, notes?, estimate?}` |
| `editTask` | `{taskId, title?, parentId?, priority?, notes?, estimate?}` |
| `completeTask` | `{taskId, on: true\|false}` |
| `deleteTask` | `{taskId}` — luôn hiện hộp xác nhận trên Mac |
| `selectTask` · `toggleSelected` · `taskDone` | `{taskId}` |
| `toggleGroup` | `{groupId}` |
| `selectMode` | `{mode: "pomodoro" \| "timer"}` |
| `startFocus` · `stopFocus` · `pause` · `resume` | `{}` |

Thêm `rev` (lấy từ `focus_state`) vào lệnh sửa task để host từ chối khi task đã đổi trong lúc đó — trả `Conflict` thay vì ghi đè.

## Quyền

- **Đọc luôn được:** `focus_state`, `audit_tail`.
- **Ra lệnh cần lease:** người ở Mac bật trong Settings › Agent (**Cho phép 1 giờ**), hết giờ tự khoá. Không lease thì lệnh trả `Denied`.
- **Lệnh High vẫn hỏi từng lần** (`deleteTask`): hộp xác nhận native. Lease là cho phép ra lệnh, không thay được người.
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
