# Agent điều khiển PocketDesk

Bề mặt cho agent chạy **trên chính cái Mac đang chạy host** ([ADR 0006](adr/0006-agent-control-surface.md)). Agent không nói chuyện qua mạng: nó đi qua một Unix socket trong thư mục dữ liệu của host.

## Thành phần

- **`agent.sock` + `agent-token`** trong thư mục host (`~/Library/Application Support/PocketDesk`). Cả hai đều `0600`; đọc được token nghĩa là đã là chính user đó. Mỗi dòng là một request JSON, mỗi dòng trả về một reply JSON.
- **`deskctl`** (`core/crates/cli`): client của socket, kiêm MCP server qua stdio.
- **`pocketdesk-mcp`**: JSON-RPC 2.0 (`initialize`, `tools/list`, `tools/call`, `ping`) và client socket.

## Quyền

- **Đọc luôn được:** `focus_state`, `audit_tail`.
- **Ra lệnh cần lease:** người ở Mac bật trong Settings › Agent (**Cho phép 1 giờ**), hết giờ tự khoá lại. Không lease thì mọi lệnh bị `denied`.
- **Lệnh High vẫn hỏi từng lần** (`deleteTask`): hộp xác nhận native, lease không thay được người.
- **Top không cấp cho agent** — `reveal` bí mật sẽ là quyền riêng khi có module `vault`.
- Mọi lệnh đi qua `App::dispatch`, nên nhật ký kiểm toán ghi `agent:<nhãn>` cho từng lệnh, kể cả lệnh bị từ chối.

## Dùng

```sh
cargo install --path core/crates/cli   # có lệnh deskctl
deskctl install                        # thêm vào ~/.claude.json (truyền path khác nếu cần)
deskctl state                          # state của focus
deskctl do focus addTask '{"title":"Viết báo cáo"}'
deskctl audit 20
deskctl uninstall                      # xoá đúng entry của mình
```

`install` giữ nguyên server khác trong file, để bản sao `*.pocketdesk-backup` cạnh file, đặt quyền `600`, và từ chối nếu đường dẫn là symlink (stow, home-manager) để không ghi xuyên qua dotfile gốc.

## Chưa làm

- **Job cho việc dài:** mọi lệnh Focus hiện trả về ngay; thêm khi có lệnh chạy lâu (ADR 0006).
- **Quyền theo từng agent:** lease là một công tắc chung, chưa phân biệt Claude Code với Codex.
- **Windows/Linux:** socket là Unix; named pipe và cách nhận diện người gọi còn để ngỏ.
- **Module khác:** mới có `focus`; `vault` và `control` thêm tool khi crate đó có thật.
