# Roadmap

## Thứ tự làm

0. **Bản thử mỏng (spike), trước khi viết lõi thật:** một crate Rust nhỏ có một hàm async, một callback (foreign trait) và một kiểu lỗi; gọi từ Swift, Kotlin và C#; thử luôn `keyring` và một cửa sổ GTK4. Mục đích: xác nhận các mục "Chưa kiểm chứng" của [ADR 0001](adr/0001-rust-core-uniffi-native-ui.md). Làm Windows (C#) trước vì rủi ro cao nhất.
1. **`protocol`:** framing, message, phiên bản, có test vector dùng chung (file dữ liệu để mọi ngôn ngữ đối chiếu).
2. **`app`:** Command bus, `Principal`, quyền, kiểm toán; từ đầu mọi lệnh đi qua đây ([ADR 0006](adr/0006-agent-control-surface.md)).
3. **`focus`:** port state machine Pomodoro/Timer, nhóm/sắp xếp từ Swift; `SyncTests` làm đặc tả. **`ado`:** port client ADO (kèm ghi ngược `Completed Work`/`State` và hàng đợi offline).
4. **`session` + `transport-lan`:** mutual TLS, ghép cặp, handshake, keepalive, reconnect; chạy giữa host macOS và một client.
5. **`ffi` + tích hợp Swift:** app macOS và app iOS dùng lõi (cần tạo app target Xcode để cài lên iPhone).
6. **Client Android** (Compose) qua LAN.
7. **USB:** iOS (usbmuxd), rồi Android (`adb forward`, cân nhắc AOA).
8. **Module `vault`** với `SecretStore` native và luồng `reveal`.
8b. **Module `control`:** `SystemControl` native cho macOS trước (âm lượng, media), phân tầng rủi ro, màn điều khiển trên client; lệnh tầng cao (khoá, ngủ) sau khi có luồng xác nhận trên host.
9. **Host Windows** (WinUI 3 + C#), rồi **host Linux** (GTK4).
10. **Agent:** `mcp` + `cli`, quyền theo agent, phê duyệt, lease, job.

## Tiến độ

- **Xong:** khung `core/`; `protocol`; `session` (handshake, keepalive, resync, lệnh idempotent, TLS 1.3 ghim vân tay, ghép cặp); `app` (Command bus, `Principal`, `Grants`, phê duyệt, kiểm toán); `focus` (task, nhóm, Pomodoro/Timer, todo list cục bộ, lưu bền); `transport-lan` (TCP + mDNS); `client` và `host` (engine hai phía, test end-to-end qua TLS thật).
- **Tạm bỏ:** `ado` ([ADR 0008](adr/0008-local-todo-instead-of-ado-sync.md)); Focus có todo list cục bộ.
- **Kế tiếp:** `ffi` (UniFFI) và app thử trên điện thoại, USB Android (`adb forward`); sau đó `transport-lan`, `ffi`, USB, `vault`, `control`, `mcp`/`cli`.

## Quy tắc xuyên suốt

- **Mọi tác dụng phụ đi qua `app`** từ bước 2, dù lúc đó mới có người dùng cục bộ và điện thoại.
- **Bí mật chỉ ở host** từ bước đầu; điện thoại không bao giờ có giá trị thật ngoài `reveal` có hạn.
- **Giữ Swift package hiện tại** cho tới bước 5; chuyển `Sources/FocusDesk` sang `apps/macos` bằng một commit riêng.
- **YAGNI:** mỗi crate chỉ tạo khi tới bước dùng nó.

## Câu hỏi mở

- **AOA hay `adb forward`** cho Android USB: chốt sau khi thử trên Pixel 6a ([ADR 0003](adr/0003-connection-roles-and-transports.md)).
- **Thiết kế ghép cặp và `proof`:** cần review bảo mật, gồm thời hạn token và chống phát lại ([ADR 0004](adr/0004-security-pairing-and-secrets.md)).
- **Nhận diện client agent** trên Windows/Linux, và IPC cục bộ có xác thực người gọi ([ADR 0006](adr/0006-agent-control-surface.md)).
- **Danh sách `features`/module** và quy ước đặt tên.
- **Module `sync`:** đồng bộ cái gì với cái gì (ADO, dữ liệu giữa các host, bí mật giữa các host)? Chưa có phạm vi; chưa thiết kế.
- **"Các controller cơ bản":** danh sách lệnh `control` đủ dùng (âm lượng, media, độ sáng, khoá, ngủ, ...) và tầng rủi ro của từng lệnh.
- **"Điều khiển agent" từ điện thoại:** chỉ xem và duyệt/từ chối yêu cầu, hay cả khởi động/dừng phiên agent? Chưa chốt.
- **API hệ thống** để đặt âm lượng, media, khoá màn hình trên từng host (macOS, Windows, Linux) và quyền hệ điều hành cần cấp: chưa kiểm chứng.
- **Điện thoại offline lâu:** có cần hàng đợi lệnh phía điện thoại không (hiện: không).
- **Nhiều điện thoại cùng lúc:** protocol cho phép, chưa thiết kế UI và xung đột lệnh.
- **Chung repo hay tách repo:** hiện giữ chung repo này, coi ADO Focus Desk là module đầu tiên của app quản trị. Đổi nếu hướng sản phẩm tách khỏi ADO.
- **Mã hoá nhị phân thay JSON** và `delta` thay `snapshot`: chỉ khi có số đo.
