# Pocketdesk

<img src="docs/brand/icon-3d.svg" width="128" alt="Pocketdesk icon">

**Pocketdesk** là app quản trị desktop điều khiển từ điện thoại (xem [docs/README.md](docs/README.md)). Module đầu tiên, **Focus** (trước đây ADO Focus Desk), là todo list + Pomodoro/Timer. App điện thoại dùng được một mình như app todo + focus; ghép với Mac (SwiftUI, macOS 26) thì Mac thành thêm một nguồn dữ liệu, chọn trong Cài đặt ([ADR 0009](docs/adr/0009-phone-standalone-sources.md)).

| Mac · Tasks + inspector | Mac · cửa sổ Focus |
|---|---|
| <img src="docs/screenshots/mac-tasks-inspector.png" width="560"> | <img src="docs/screenshots/mac-focus.png" width="400"> |

| Mac · Tasks dạng kanban theo ngày |
|---|
| <img src="docs/screenshots/mac-tasks-kanban.png" width="700"> |

| Mac · Nguồn | Mac · Thiết bị (ghép cặp) | Mac · Hoạt động |
|---|---|---|
| <img src="docs/screenshots/mac-sources.png" width="300"> | <img src="docs/screenshots/mac-devices-pair.png" width="300"> | <img src="docs/screenshots/mac-activity.png" width="300"> |

- **Tasks trên điện thoại:** danh sách task 2 cấp, nhấn giữ để chọn task cần focus (lúc đó mới hiện nút bắt đầu), chạm để sửa, vuốt để xong/xoá, chọn mode Pomodoro / Timer.
- **App Mac = quản trị + Focus** ([ADR 0011](docs/adr/0011-macos-admin-window.md)): một cửa sổ có sidebar — Tasks, Thống kê, Nguồn, Thiết bị, Hoạt động; chỉ Focus là cửa sổ rời.
- **Thống kê:** focus hôm nay và 14 ngày, khung giờ hiệu quả, tỷ lệ hoàn thành vòng Pomodoro, thời gian thật so với ước lượng. Điện thoại và Mac đều ghi, chỉ Mac hiển thị; số liệu không rời khỏi máy ([ADR 0013](docs/adr/0013-local-analytics.md), [PRIVACY.md](PRIVACY.md)).
- **Tasks trên Mac:** cây task 2 cấp, tick để chọn vào phiên, inspector bên phải để sửa (tên, ghi chú, ước lượng, ưu tiên, parent), ⌘N thêm, ⌘⌫ xoá rồi ⌘Z hoàn tác. Cùng danh sách với điện thoại đã ghép. Xem được dạng danh sách hoặc bảng kanban theo ngày trong tuần (ngày = ưu tiên P1–P4), lọc `Trong tuần` / `Cả tuần`.
- **Màn đang focus:** nền đen AMOLED, đồng hồ cỡ lớn, cây task đang focus. Tự xoay ngang/dọc; cỡ chữ theo cạnh ngắn nhưng bị chặn để đồng hồ vừa cột ở màn 4:3.
- **Vòng Pomodoro:** vòng đã xong lấp đầy, vòng hiện tại vẽ dần viền amber theo thời gian đã focus.
- **Báo hết pha:** điện thoại nhận thông báo của hệ điều hành khi hết phiên focus hoặc giờ nghỉ, kể cả khi app ở nền; lõi chỉ thức theo deadline nên đứng yên gần như không tốn pin.
- **Agent điều khiển được:** agent trên chính máy đó (Claude Code, Codex) đọc task và nhật ký qua MCP, ra lệnh thì cần bạn bật cho phép theo giờ trong Settings › Agent ([agent.md](docs/agent.md)).
- **Design:** bảng màu Lumen, font duy nhất JetBrains Mono (OFL, kèm trong `apps/macos/Sources/FocusDesk/Resources`), Liquid Glass có sẵn của macOS.

## Trạng thái

- **Android:** chạy độc lập với danh sách trên máy, hoặc nối Mac qua USB/Wi-Fi; mỗi nguồn giữ task, lựa chọn và đồng hồ riêng.
- **Mac:** chạy lõi Rust (`HostEngine`); Tasks và Focus đọc/ghi qua `HostEngine`, cùng dữ liệu với điện thoại; hỏi xác nhận trước khi ghép cặp và trước lệnh tầng cao; trang Hoạt động đọc nhật ký kiểm toán; menu bar báo kết nối và đồng hồ focus; trang Cài đặt (sidebar, ⌘,) chọn hiện app ở Dock và thanh menu hoặc chỉ thanh menu.
- **iOS:** UI có rồi nhưng chưa nối lõi Rust.
- **ADO sync tạm bỏ** ([ADR 0008](docs/adr/0008-local-todo-instead-of-ado-sync.md)); tiến độ chi tiết ở [roadmap](docs/roadmap.md).

## Bảo mật

Thiết kế ở [ADR 0004](docs/adr/0004-security-pairing-and-secrets.md); lõi Rust đã cài phần lớn, **chưa có ai review độc lập** nên đừng dùng cho dữ liệu nhạy cảm thật.

- **Mã hoá và xác thực hai chiều:** TLS 1.3 mutual trên mọi transport (kể cả USB), chứng chỉ tự ký ghim vân tay SHA-256.
- **Ghép cặp một lần:** host hiện QR, điện thoại quét bằng camera ngay trong app (dán lời mời vẫn là đường dự phòng); token dùng một lần có hạn, chứng minh bằng HMAC.
- **Bí mật chỉ ở host:** khoá TLS của Mac nằm trong Keychain, không còn trong file; điện thoại chỉ thấy bản che. Xem giá trị thật cần host xác nhận và chỉ hiện trong thời gian ngắn.
- **Phân tầng lệnh:** đọc, thấp, cao, tối cao; quyền cấp theo thiết bị, mặc định tắt; tầng cao trở lên cần xác nhận trên host mỗi lần.
- **Host có quyền từ chối** mọi lệnh và ghi nhật ký kiểm toán (thiết bị, lệnh, kết quả, thời điểm).
- **Thu hồi:** quên từng thiết bị, hoặc **Khoá mới** đổi chứng chỉ Mac và quên mọi điện thoại cùng lúc; phiên đang chạy bị cắt ngay.
- **Agent chạy cùng máy:** vào bằng socket Unix `0600` trong thư mục dữ liệu; mặc định chỉ đọc, ra lệnh cần lease có hạn, lệnh tầng cao vẫn hỏi, mọi thứ vào nhật ký ([ADR 0006](docs/adr/0006-agent-control-surface.md)).
- **Chưa làm:** chiếm phiên khi có máy thứ hai, chống CSRF/DNS rebinding cho IPC cục bộ; xem bước 11 của [roadmap](docs/roadmap.md).

**Không có kết nối ra ngoài nào** — không analytics, không crash reporter, không relay; chi tiết ở [PRIVACY.md](PRIVACY.md).

Báo lỗi bảo mật: dùng GitHub private vulnerability reporting, đừng mở issue công khai.

## Chạy

Cài app Mac để dùng hằng ngày:

```sh
scripts/macos-app.sh       # build PocketDesk.app, chép vào /Applications; --no-install chỉ build
```

Lần chạy đầu, app tự bật "Mở khi đăng nhập" để điện thoại luôn có host để nối; tắt trong trang Cài đặt (⌘,) hoặc Cài đặt hệ thống › Mục đăng nhập. Bản ký ad-hoc, chỉ chạy trên máy đã build.

Điện thoại Android: cắm cáp rồi `cd apps/android && ./gradlew installDebug` ([apps/android](apps/android/README.md)).

Không muốn build: đẩy tag `v*` (hoặc chạy workflow `Release` bằng tay) để CI dựng APK và `PocketDesk.app` rồi tạo GitHub Release kèm cả hai. APK ký bằng khoá dev trong repo, app Mac ký ad-hoc — máy khác cài được nhưng phải bỏ quarantine: `xattr -dr com.apple.quarantine /Applications/PocketDesk.app`.

Khi phát triển:

```sh
cd apps/macos
swift run                  # app Mac, không có login item
FOCUS_DEMO=1 swift run     # dữ liệu mẫu trong thư mục tạm
swift test
```

## Cảm ơn

Cảm ơn [OpenDisplay](https://github.com/peetzweg/opendisplay) của Philip Poloczek và các contributor: wire protocol công khai ([PROTOCOL.md](https://github.com/peetzweg/opendisplay/blob/main/PROTOCOL.md)) và cách chia vai "điện thoại listen, Mac dial" là nguồn cảm hứng chính cho thiết kế màn phụ của dự án này. Không có dòng code nào được sao chép; xem [docs/README.md](docs/README.md).
