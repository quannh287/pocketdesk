# Quyết định: lõi dùng chung cho đa nền tảng

**Trạng thái:** chốt hướng, chưa triển khai. Ngày: 2026-12-07.

## Bối cảnh

- Hiện chỉ có app macOS SwiftUI (`Sources/FocusDesk`), một layout cho iOS/màn phụ.
- Mục tiêu: UI **native** cho macOS, tablet và WinUI, dùng chung logic.

## Quyết định

- **Lõi Rust + UniFFI**, UI native từng nền tảng (SwiftUI, Compose, WinUI/C#).
- **Không dùng Tauri:** webview, mất Liquid Glass/SwiftUI/WinUI, trái mục tiêu native UI.
- **Không dùng KMP:** không nhắm .NET, nối sang WinUI chỉ qua C interop.

## Binding theo nền tảng

- **Swift** (macOS/iPad/iPhone): UniFFI chính thức.
- **Kotlin** (Android, tablet, màn phụ): UniFFI chính thức.
- **C#** (WinUI): `uniffi-bindgen-cs` (bên thứ ba).

## Phạm vi lõi

- **Vào lõi:** `ADOClient` (WIQL, patch, retry transient), `WorkItem` + nhóm/sắp xếp, state machine Pomodoro/Timer, offline queue.
- **Ở lại native:** UI, Keychain, lưu cache, và (tuỳ chọn) HTTP client của hệ điều hành.

## Đánh đổi

- **Chi phí:** toolchain Rust, đóng gói XCFramework/AAR/DLL, debug qua FFI.
- **KMP nhẹ hơn** nếu chỉ có Apple + Android; không áp dụng vì có WinUI.

## Thời điểm làm (YAGNI)

- Logic dùng chung hiện ~370 dòng Swift: chưa extract.
- Làm xong ghi ngược `Completed Work`/`State` và offline queue bằng Swift trước.
- Khi bắt đầu nền tảng thứ hai (WinUI hoặc Android), port lõi sang Rust.
- `Tests/FocusDeskTests/SyncTests.swift` là đặc tả hành vi để so khớp khi port.

---

# Màn phụ: điện thoại là thin client

**Trạng thái:** chốt hướng, chưa triển khai. Ngày: 2026-12-07.

## Hướng đi

- **Thin client, không stream video.** Mac giữ state (task, timer, phase); điện thoại nhận state và tự vẽ UI native (SwiftUI/Compose), gửi lệnh ngược lại.
- **Lý do:** không cần API private (`CGVirtualDisplay`), chữ sắc nét, AMOLED đen, tính năng mới chỉ là thêm message.
- **Màn hình mở rộng thật** (kéo cửa sổ sang) không làm: cài [OpenDisplay](https://github.com/peetzweg/opendisplay) chạy song song (~6.8k sao, GPL-3.0). Chỉ dùng repo gốc `peetzweg`, không dùng fork.
- **Không copy code OpenDisplay:** GPL-3.0 sẽ kéo app này sang GPL. Chỉ học thiết kế.

## Vai trò kết nối

- **Điện thoại mở listener, Mac chủ động kết nối.** Một đường code cho mọi transport; hợp với usbmuxd vốn chỉ cho Mac → iPhone.
- **Mọi transport = một luồng byte hai chiều.** Protocol đặt trên luồng đó, không biết transport bên dưới.
- **Một phiên tại một thời điểm.** Kết nối mới chỉ thay phiên cũ sau khi gửi byte đầu tiên; kết nối im lặng bị bỏ.

## Transport

- **LAN:** Bonjour/mDNS (TXT: `id`, `pv`), TCP, `TCP_NODELAY`.
- **USB iOS:** usbmuxd tới cổng listener trên iPhone (PeerTalk / `iproxy`). App iOS phải ở foreground.
- **USB Android:** OpenDisplay dùng AOA (Android Open Accessory, bulk endpoints), không phải `adb`. Cần chọn: AOA (không cần bật USB debugging, phức tạp hơn) hay `adb forward` (đơn giản, cần debugging). Mặc định thử `adb forward` trước.
- **Cáp:** phải là cáp có data; USB 2.0 là đủ. Hub không ảnh hưởng giao thức.

## Protocol (học từ OpenDisplay PROTOCOL.md pv 3)

- **Framing:** `[4 byte big-endian độ dài][payload]`, độ dài không gồm header; giới hạn 1..2^20−1 byte; người nhận phải ghép lại qua nhiều lần đọc. Payload là JSON có `type` (đủ cho state nhỏ; đổi sang binary khi đo thấy cần).
- **Handshake:** thiết bị gửi `hello` trước (`id`, `pv`, `device`, kích thước/scale panel, năng lực); Mac trả `welcome` (`pv`, `min`). `hello` gửi lại khi có đổi (xoay, resize). `pv < min` ⇒ `updateRequired`.
- **Version:** chỉ tăng `pv` khi phá wire; thêm field/type thì không tăng. **Bỏ qua type và field lạ**, log tối đa một lần mỗi type; payload không parse được thì bỏ qua, không đóng kết nối.
- **Keepalive:** mỗi bên gửi gì đó ít nhất mỗi ~5s; `ping` mỗi 2s, bên kia trả `pong`; im lặng >5s thì ngắt. Không sao chép phần đồng bộ đồng hồ NTP: đồng hồ timer là của Mac, điện thoại chỉ nhận `endsAt` tuyệt đối + `now`.
- **Resync:** điện thoại gửi `snapshot?` khi vừa vào hoặc vừa quay lại từ nền; Mac luôn gửi snapshot đầy đủ khi (re)connect, sau đó mới gửi delta. Tương đương `kf` của OpenDisplay.
- **Reconnect:** Mac redial sau ~1s, timeout 5s mỗi lần; giữ giao diện lần cuối 10s trước khi báo mất kết nối.

## Khác với OpenDisplay (cố ý)

- **Có ghép cặp.** OpenDisplay không có TLS/auth (tin mạng nội bộ). App này chở thông tin công việc, nên LAN cần ghép cặp bằng mã PIN/QR và mã hoá trước khi phát hành; USB có thể bỏ qua.
- **Không có kênh UDP, không có demux video/JSON:** không có video nên không có head-of-line blocking cần tránh. Mỗi message có `type`.
- **Message lệnh thay vì `touch`:** điện thoại gửi sự kiện cấp ứng dụng (`taskDone`, `pause`, `selectMode`), không gửi toạ độ.

## Thứ tự làm

1. Crate `core`: state timer + protocol (encode/decode, framing) có test.
2. Transport LAN (Bonjour + TCP) giữa Mac host và một client.
3. Binding UniFFI cho Swift (app macOS + iOS), rồi Kotlin.
4. Thêm USB iOS (usbmuxd), rồi USB Android, rồi ghép cặp/mã hoá.
