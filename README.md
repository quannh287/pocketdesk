# Pocketdesk

<img src="docs/brand/icon-3d.svg" width="128" alt="Pocketdesk icon">

**Pocketdesk** là app quản trị desktop điều khiển từ điện thoại; thiết kế ở [docs/README.md](docs/README.md). Module đầu tiên là **Focus**: todo list + Pomodoro/Timer. Điện thoại dùng được một mình; ghép với Mac (SwiftUI, macOS 26) thì Mac thành thêm một nguồn dữ liệu ([ADR 0009](docs/adr/0009-phone-standalone-sources.md)).

**Giai đoạn:** chưa có bản ổn định. Chỉ phát hành bản `-beta` (mới nhất `v0.1.1-beta`) cho tới khi xong bước 11 của [roadmap](docs/roadmap.md).

| Mac · Tasks + inspector | Mac · cửa sổ Focus |
|---|---|
| <img src="docs/screenshots/mac-tasks-inspector.png" width="560"> | <img src="docs/screenshots/mac-focus.png" width="400"> |

| Mac · Hôm nay | Mac · Tuần | Mac · Thống kê | Mac · Cài đặt |
|---|---|---|---|
| <img src="docs/screenshots/mac-today.png" width="320"> | <img src="docs/screenshots/mac-week.png" width="320"> | <img src="docs/screenshots/mac-stats.png" width="320"> | <img src="docs/screenshots/mac-settings.png" width="320"> |

| Điện thoại · danh sách | Điện thoại · đang focus |
|---|---|
| <img src="docs/screenshots/ios-todo.png" width="150"> | <img src="docs/screenshots/ios-focus.png" width="330"> |

Ảnh điện thoại ở trên chụp từ iOS Simulator với dữ liệu mẫu; ảnh Android chụp trên máy thật (Samsung SM-A266B) nằm ở [docs/screenshots](docs/screenshots) (`android-*.png`).

## Đã có

- **Điện thoại (Android):** chạy độc lập hoặc nối Mac qua USB/Wi-Fi; mỗi nguồn giữ task, lựa chọn và đồng hồ riêng. Hai mục **Hôm nay** (việc đang làm, mỗi dự án một dòng và focus được cả dự án, thói quen) và **Tuần** (theo ngày dự định, `Tất cả` là cây 2 cấp); chạm vòng tròn để đưa việc vào phiên, chạm tên để sửa, vuốt phải là xong, vuốt trái là dời sang ngày sau, có Hoàn tác ([ADR 0032](docs/adr/0032-today-on-the-phone.md)); chạm nút nổi để chạy Pomodoro, giữ để chạy Timer ([ADR 0015](docs/adr/0015-focus-mode-chosen-at-start.md)). Khi focus task của Mac, pill Âm thanh cạnh đồng hồ đổi preset, âm lượng, tích tắc của Mac ([ADR 0029](docs/adr/0029-sound-module-in-core.md)). Ô tìm task khớp chuỗi con, bỏ dấu.
- **Màn focus:** nền đen AMOLED, đồng hồ cỡ lớn, tự xoay ngang/dọc, vòng Pomodoro lấp dần theo thời gian đã focus. Dưới đồng hồ có một dòng sprint: giờ còn lại và thanh tiến độ tính theo estimate (task local không có iteration thì cả danh sách tính là sprint, như panel Kindle; tên gõ ở ô “Tên sprint” trên trang Tasks của Mac). Vào Focus thì hạ sáng và ghim 60 Hz.
- **Tự chuyển pha:** mặc định hết 25 phút vào nghỉ ngay, hết nghỉ tự chạy vòng kế. Cài đặt > Pomodoro trên Mac cho bật quá giờ (đồng hồ đếm lên, bấm `Nghỉ` để chốt, thời gian thật cộng vào task) và tắt tự chạy vòng kế ([ADR 0016](docs/adr/0016-pomodoro-overtime.md), [ADR 0020](docs/adr/0020-auto-advance-by-default.md)).
- **Báo hết pha:** thông báo của hệ điều hành, kể cả khi app ở nền; lõi chỉ thức theo deadline nên đứng yên gần như không tốn pin. Chưa kiểm trên máy thật.
- **Mac:** một cửa sổ quản trị có sidebar theo chủ đề màu ([ADR 0011](docs/adr/0011-macos-admin-window.md), [ADR 0037](docs/adr/0037-themed-main-window.md)): Hôm nay (thẻ phiên focus với đồng hồ và nút bắt đầu, việc đang làm, mỗi dự án một dòng và focus được cả dự án mà không cần chọn việc — [ADR 0034](docs/adr/0034-focus-by-project.md)), Tuần (lưới dự án × ngày, kéo thả), Danh sách (ô tìm khớp chuỗi con, bỏ dấu, inspector, ⌘N, ⌘⌫ rồi ⌘Z), Dự án & thói quen (theo phút hoặc số lượng, giờ văn phòng — [ADR 0030](docs/adr/0030-areas-today-and-office-hours.md), [ADR 0031](docs/adr/0031-habits.md)), Thống kê, Âm thanh (mixer Background Sounds, preset, tiếng tích tắc, tự bật/tắt nhạc theo phiên focus, `pocketdesk://sound/...`), Nguồn, Thiết bị, Hoạt động, Cài đặt (⌘,; có mục Ghim cửa sổ: làm tối mọi thứ trừ cửa sổ đã chọn khi focus, theo pha Pomodoro) — gộp từ SoundBar ([ADR 0022](docs/adr/0022-soundbar-merged.md)). Focus là cửa sổ rời, có pill Âm thanh cạnh đồng hồ để đổi preset, âm lượng, tích tắc; menu bar báo kết nối và đồng hồ; chọn hiện ở Dock hoặc chỉ thanh menu; tự mở khi đăng nhập.
- **Thống kê:** focus hôm nay và 14 ngày, khung giờ hiệu quả, tỷ lệ hoàn thành vòng, thời gian thật so với ước lượng. Số liệu không rời khỏi máy ([ADR 0013](docs/adr/0013-local-analytics.md)).
- **Agent chạy cùng máy:** MCP server qua `deskctl` cho Claude Code, Codex, Antigravity, Gemini CLI, OpenCode — cài/gỡ ngay trong Cài đặt › Agent; agent đọc dữ liệu trong app tự do; khi bạn bật lease có hạn, nó điều khiển được mọi trang và xoá task cục bộ, còn ghi lên ADO, nhập Jira, đổi kết nối hay gỡ thiết bị vẫn hỏi bạn từng lần ([agent.md](docs/agent.md), [ADR 0033](docs/adr/0033-agent-controls-the-whole-app.md)).
- **Design:** bảng màu Lumen, font JetBrains Mono, Liquid Glass của macOS ([DESIGN.md](DESIGN.md)); chữ hiển thị đi qua i18n, hiện có tiếng Việt ([ADR 0014](docs/adr/0014-localization.md)).

## Roadmap

| Bước | Phần | Trạng thái |
|---|---|---|
| 1–6 | Lõi Rust (`protocol`, `app`, `focus`, `session`, LAN), FFI, app Mac, app Android | Xong |
| 7 | USB | Android (`adb forward`) xong; iOS chưa |
| 10 | Agent: MCP, `deskctl`, socket, lease | Điều khiển toàn app xong; còn quyền theo agent, Windows |
| 10b | Tiết kiệm pin | Code xong; chưa đo trên máy thật |
| 11 | Cứng hoá bảo mật | **Đang làm**, là cổng phát hành |
| 12 | Phát hành: tag `v*` dựng APK + `PocketDesk.app` | Một phần; chưa có script cài kiểm SHA-256, chế độ chờ điện thoại |
| 5 | iOS nối lõi Rust | Chưa; UI có rồi nhưng chạy lệnh giả |
| 8, 8b | `vault`, `control` (âm lượng, media, khoá) | Chưa; crate còn rỗng |
| 9 | Host Windows, Linux | Chưa; mới có README |
| 13 | Màn phụ e-ink: Kindle jailbreak chạy plugin KOReader ([ADR 0017](docs/adr/0017-kindle-panel.md)) | Host, Mac và plugin xong; đã chạy trên Paperwhite 3 thật; đang đánh giá hiệu năng e-ink, dự phòng là monitor chỉ đọc |
| — | Đồng bộ ADO | Kéo sprint hiện tại về; ghi ngược giờ, state và priority chỉ khi bạn xác nhận ([ADR 0021](docs/adr/0021-ado-sync-with-a-pat.md), [ADR 0023](docs/adr/0023-ado-priority-pushback.md)) |
| — | Nhập từ Jira | Xem bản xem trước (tạo/cập nhật work item ADO từ issue Jira của bạn) rồi ghi khi xác nhận; không ghi gì ngược Jira ([ADR 0024](docs/adr/0024-jira-to-ado-ingest.md)) |
| — | Jira: lịch sử, Dry Run, comment, Mappings, Item History | Trang riêng xem lại mọi lần nhập (log từng lời gọi HTTP, Retry N Failed, Export JSON), chạy thử không ghi, đồng bộ comment, mapping issue type/status/priority bằng catalog thật (ở trang Nguồn, dưới kết nối Jira), soi revision nào do host này ghi ([ADR 0027](docs/adr/0027-jira-sync-depth.md)) |
| — | Nhập Jira cho đủ | Không ghi đè item đã Done trên ADO, ngày/ước lượng/mô tả HTML, sprint theo Jira lúc tạo (cập nhật giữ sprint trên ADO, [ADR 0036](docs/adr/0036-ado-owns-the-sprint.md)), gắn cha/con, kiểm area/iteration trước khi ghi, Kiểm tra kết nối, Cancel + tiến độ, lỗi tách Jira/ADO ([ADR 0028](docs/adr/0028-jira-import-parity.md)) |
| — | Theo dõi lần nhập Jira | Lần đang chạy hiện từng issue, bước và thời gian, dừng được bất cứ lúc nào; Dry Run chỉ quét một lần; lịch sử work item chọn từ danh sách ([ADR 0035](docs/adr/0035-jira-live-run.md)) |

**Kế tiếp:** iOS chạy độc lập, sửa quyền theo thiết bị trong trang Thiết bị, rồi `vault` và `control`. Chi tiết và câu hỏi mở ở [roadmap](docs/roadmap.md).

## Bảo mật

Thiết kế ở [ADR 0004](docs/adr/0004-security-pairing-and-secrets.md). Lõi đã cài phần lớn, **chưa có ai review độc lập** nên đừng dùng cho dữ liệu nhạy cảm thật.

- **Kênh:** TLS 1.3 mutual trên mọi transport, chứng chỉ tự ký ghim vân tay; khoá của Mac nằm trong Keychain.
- **Ghép cặp:** host hiện QR, điện thoại quét trong app; token dùng một lần có hạn, cửa ghép tự đóng khi hết hạn; host hỏi xác nhận trước khi ghim thiết bị.
- **Quyền:** lệnh chia tầng đọc/thấp/cao/tối cao, cấp theo thiết bị và mặc định tắt; tầng cao hỏi lại mỗi lần; mọi lệnh vào nhật ký kiểm toán.
- **Thu hồi:** quên từng thiết bị, hoặc **Khoá mới** đổi chứng chỉ và quên tất cả cùng lúc.
- **Agent:** socket Unix `0600`, mặc định chỉ đọc ([ADR 0006](docs/adr/0006-agent-control-surface.md)).
- **Chưa làm:** chiếm phiên khi có máy thứ hai, chống CSRF/DNS rebinding cho IPC cục bộ.

**Không có kết nối ra ngoài** — không analytics, không crash reporter, không relay ([PRIVACY.md](PRIVACY.md)). Báo lỗi bảo mật qua private vulnerability reporting ([SECURITY.md](SECURITY.md)), đừng mở issue công khai.

## Chạy

```sh
scripts/macos-app.sh       # dựng PocketDesk.app rồi chép vào /Applications; --no-install chỉ dựng
cd apps/android && ./gradlew installDebug   # điện thoại Android, cắm cáp
cargo install --path core/crates/cli && deskctl install   # cho agent trên máy này
```

- **Không muốn build:** đẩy tag `v*` (hoặc chạy workflow `Release`) để CI dựng APK và `PocketDesk.app`, rồi tạo GitHub Release. App Mac ký ad-hoc nên máy khác phải gỡ quarantine: `xattr -dr com.apple.quarantine /Applications/PocketDesk.app`.
- **Phát triển:** `cd apps/macos && FOCUS_DEMO=1 swift run` (dữ liệu mẫu trong thư mục tạm), `swift test`; lõi Rust ở `cd core && cargo test` ([apps/android](apps/android/README.md), [apps/macos](apps/macos/README.md)).

## Tài liệu

- **Thiết kế:** [architecture](docs/architecture.md), [protocol](docs/protocol.md), [flows](docs/flows.md), [ADR](docs/README.md).
- **Vận hành:** [roadmap](docs/roadmap.md), [cicd](docs/cicd.md), [agent](docs/agent.md).

## Cảm ơn

Cảm ơn [OpenDisplay](https://github.com/peetzweg/opendisplay) của Philip Poloczek và các contributor: wire protocol công khai ([PROTOCOL.md](https://github.com/peetzweg/opendisplay/blob/main/PROTOCOL.md)) và cách chia vai "điện thoại listen, Mac dial" là nguồn cảm hứng chính cho thiết kế màn phụ của dự án này. Không có dòng code nào được sao chép; xem [docs/README.md](docs/README.md).
