# Pocketdesk

App quản trị desktop điều khiển từ điện thoại. Module đầu tiên là Focus (task sprint ADO + Pomodoro/Timer). Tổng quan ở `README.md`, kiến trúc và ADR ở `docs/README.md`, hệ thống giao diện ở `DESIGN.md`.

## Cấu trúc

- `core/` — lõi Rust dùng chung (workspace `core/crates/*`: protocol, session, app, focus, ado, vault, ...).
- `Sources/FocusDesk/` — app SwiftUI cho macOS 26 (SwiftPM, thư mục vẫn tên cũ `FocusDesk`).
- `apps/<platform>/` — app native từng nền tảng, hiện mới có README.
- `docs/` — tài liệu thiết kế và ADR; đổi quyết định kiến trúc thì thêm ADR mới.

## Lệnh

- `swift run` / `swift test` — app Swift; `FOCUS_DEMO=1 swift run` dùng dữ liệu mẫu, không gọi ADO.
- `cd core && cargo test` — lõi Rust.

## Quy ước

- UI dùng token trong `DESIGN.md`, không hard-code màu mới.
- PAT của ADO nằm trong Keychain, không bao giờ log hay ghi vào file.
- Thay đổi UI: chạy `FOCUS_DEMO=1 swift run` để xem thật trước khi báo xong.
- Commit theo Conventional Commits; không thêm attribution của agent.
