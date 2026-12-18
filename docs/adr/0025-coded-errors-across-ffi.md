# ADR 0025 — Lỗi qua FFI là mã, câu chữ do UI native dịch

**Trạng thái:** Superseded bởi [ADR 0026](0026-boltffi-replaces-uniffi.md) (đổi generator FFI sang BoltFFI; thiết kế mã lỗi ở ADR này vẫn giữ, chỉ đổi cách sinh exception bản ngữ). Sửa phần "Chưa làm" của [ADR 0014](0014-localization.md). **Ngày:** 2026-12-18.

## Bối cảnh

Review bridge core ↔ UI ([báo cáo](../../.unslop-anything/visits/2026-12-18-0905-core-ui-bridge.md)) cho thấy mọi lỗi đi qua FFI đều là chuỗi:

- **`HostFfiError` / `FfiError` chỉ có `Failed { reason: String }`**, `reason` là `format!("{e:?}")`. Swift do UniFFI sinh đặt `errorDescription = String(reflecting:)`, nên Mac hiện `PocketHostFFI.HostFfiError.Failed(reason: "Conflict")`, kể cả ô lỗi ADO trong Cài đặt.
- **Mã ack lệch nhau:** `ack_name` viết thường tên `Debug` (`badargs`), trên dây là tên serde (`badArgs`), `LocalEngine` trả cả hai. Android chỉ biết `denied`/`conflict`, nên hết giờ duyệt hiện `Lỗi: expired`.
- **`HostEvent::Error` / `ClientEvent::Error` mang câu tiếng Việt viết trong Rust** (khoảng 14 chỗ ở `host`, 5 ở `client`, `Display` của `ado`). Mac chọn lỗi nào hiện banner bằng cách so tiền tố tiếng Việt; sửa chữ bên Rust là banner tắt im lặng. Android toast mọi lỗi, kể cả "Phiên kết nối kết thúc" mỗi lần rớt mạng.

ADR 0014 hoãn chữ do Rust phát ra "tới khi thêm ngôn ngữ thứ hai". Lý do để làm bây giờ không phải dịch thuật: UI cần biết **loại** lỗi để quyết định hiện hay không, và hiện câu gì.

## Quyết định

- **Lỗi trả về của hàm FFI là enum có biến thể**, không phải chuỗi:
  - `Ack { code: AckCode }`: `AckCode` là `uniffi::Enum` nằm trong crate FFI, có `From<AckError>`. Crate `protocol` không phụ thuộc uniffi.
  - `Ado { kind: AdoErrorKind, detail }`: `NotConfigured`, `Unauthorized`, `Network`, `Http`; thêm `Missing`, `Removed`, `Changed` cho từng dòng của bảng cuối ngày (`AdoResult.error`). Mã HTTP nằm trong `detail`.
  - `Io { detail }` và `BadInput { detail }` cho phần còn lại.
- **Event lỗi là `Error { kind, detail }`.** `kind` là enum riêng của host (`SaveFailed`, `UsbFailed`, `LanFailed`, `InviteExpired`, `PairRejected`, `PairFailed`, `PairRetrying`, `SessionEnded`, `AgentFailed`, `PanelFailed`) và của điện thoại (`InviteExpired`, `LanFailed`, `AcceptFailed`, `PairFailed`, `SessionEnded`, `SaveFailed`). Thêm `kind` khi có chỗ phát lỗi mới, không gom vào một biến thể chung.
- **`detail` là chi tiết kỹ thuật bằng tiếng Anh**, cho audit log và cho người cần đào sâu. Rust không viết câu cho người dùng nữa.
- **UI dịch theo mã:** Swift dùng String Catalog qua `switch` (`Host/HostErrors.swift`), Android dùng `strings.xml` qua `when`. UI cũng quyết định theo `kind`: Mac không hiện banner cho `UsbFailed`, `LanFailed`, `PairRetrying`, `SessionEnded`; Android không toast `AcceptFailed`, `SessionEnded`.
- **Ack là `AckCode`, không còn chuỗi:** `ClientEvent::Ack.error` và `LocalEngine.send` trả `AckCode`; `ack_name` bị xoá.

## Phương án đã loại

- **Giữ chuỗi, chỉ sửa hiển thị** (Swift đọc `reason` thay `localizedDescription`, Android map đủ mã): sửa được chuỗi reflection, nhưng việc lọc lỗi theo tiền tố và chữ tiếng Việt trong Rust vẫn còn. Dùng làm bước tạm trước ADR này.
- **`#[uniffi(flat_error)]` + `Display`:** bên native nhận biến thể kèm một chuỗi. Gọn, nhưng chuỗi đó vẫn do Rust viết.
- **Truyền key dịch từ Rust** (`"error.pair_failed"`): vẫn là chuỗi, trình biên dịch không bắt được key sai, và `when`/`switch` không biết đã phủ hết chưa.

## Hệ quả

- **Đổi bề mặt FFI:** sinh lại và commit binding Swift (`scripts/macos-core.sh`) và Kotlin (`scripts/android-core.sh`) trong cùng thay đổi; binding cũ đi với thư viện mới là chết lúc nạp vì lệch checksum API.
- **Audit log đổi ngôn ngữ:** dòng lỗi mới ghi `"{kind}: {detail}"` bằng tiếng Anh; dòng cũ giữ nguyên. Các dòng tóm tắt sync/push của audit vẫn tiếng Việt, ngoài phạm vi ADR này.
- **Trường `error` của snapshot `focus`** giờ là chi tiết tiếng Anh. Không UI nào hiện nó nên không cần mã riêng; thêm `errorCode` khi có UI cần.
- **Binding C# sau này** nhận enum thay chuỗi, cùng lợi ích.
- **Chi phí:** mỗi chỗ phát lỗi mới phải thêm một `kind` và một câu ở cả hai catalog. Đó là mục đích: quên một chỗ thì `switch` trên Swift và `when` trên Kotlin báo lỗi biên dịch.

## Liên quan, ngoài phạm vi ADR này

- `on_event` trả `Result<(), ListenerError>` với `From<UnexpectedUniFFICallbackError>` thay cho `catch_unwind`; làm chung một lần đổi binding nếu được.
- Engine chạy trên runtime một thread của `async-compat` là chuyện cấu hình build, không cần ADR; xem báo cáo.
