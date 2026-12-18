# ADR 0026 — Generator FFI đổi từ UniFFI sang BoltFFI (thay 0025, sửa phần FFI của 0001)

**Trạng thái:** Proposed. **Ngày:** 2026-12-18.

## Bối cảnh

[ADR 0001](0001-rust-core-uniffi-native-ui.md) chốt UniFFI làm generator FFI cho lõi Rust, sinh binding Swift (`host-ffi` cho Mac) và Kotlin (`ffi` cho Android). [ADR 0025](0025-coded-errors-across-ffi.md) (Proposed, implement ở PR #74 chưa merge) đổi lỗi FFI từ chuỗi sang enum có mã (`AckCode`, `AdoErrorKind`, `HostErrorKind`, `ClientErrorKind`) để UI tự dịch theo `kind`, vì UniFFI không tự chuyển `Result::Err` thành exception bản ngữ có cấu trúc — phải tự tay đặt `#[derive(uniffi::Error)]` rồi map tay ở Swift/Kotlin.

BoltFFI (so sánh ở phiên trước) tự sinh exception bản ngữ từ enum lỗi Rust cho mọi target ("Errors become native exceptions in the managed targets") — cùng việc ADR 0025 làm tay, nhưng là tính năng có sẵn của generator. Quyết định ở đây: đổi generator, không chỉ vá lỗi.

## Quyết định

- **Thay UniFFI bằng BoltFFI** làm generator FFI cho hai crate `core/crates/host-ffi` (Mac/Swift) và `core/crates/ffi` (Android/Kotlin).
- **ADR này thay thế ADR 0025 hoàn toàn.** Thiết kế mã lỗi (`AckCode`, `AdoErrorKind`, `HostErrorKind`, `ClientErrorKind`, `Error { kind, detail }`) vẫn đúng hướng và giữ nguyên là **kiểu dữ liệu Rust** (enum trong crate FFI, không phụ thuộc BoltFFI) — chỉ đổi cách nó sang native: BoltFFI tự sinh exception Swift/Kotlin từ enum, không cần tự viết mapping tay như 0025 dự định. PR #74 (implement theo UniFFI) cần làm lại trên BoltFFI.
- **`#[data]`/`#[export]` thay cho `uniffi::Record`/`uniffi::Enum`/`uniffi::export`.** `boltffi::scaffolding!()` thay cho `uniffi::setup_scaffolding!()`.
- **Giữ nguyên quyết định khác của ADR 0001:** Rust lõi dùng chung, UI native từng nền tảng. ADR này chỉ sửa mục "FFI" của 0001.

## Phương án đã loại

- **Giữ UniFFI, chỉ làm ADR 0025 (chuỗi lỗi → enum, map tay ở Swift/Kotlin):** hoạt động, đã implement ở PR #74, nhưng là việc generator khác (BoltFFI) làm tự động; chọn BoltFFI gộp luôn phần này.
- **Diplomat:** tập trung C/C++, không nhắm thẳng Swift/Kotlin như UniFFI/BoltFFI.
- **cxx:** chỉ C++/Rust, không giúp Swift/Kotlin.

## Chưa kiểm chứng

Đây là phần rủi ro nhất của quyết định này — phải xác nhận trước khi migrate thật, không coi là xong vì ADR đã Proposed:

- **Callback interface hai chiều (`with_foreign`).** `HostListener`/`ClientListener` (`host-ffi/src/lib.rs:110`, `ffi/src/lib.rs:107`) là trait UniFFI `#[uniffi::export(with_foreign)]`: Rust gọi ngược vào Swift/Kotlin cho mỗi event. README BoltFFI chỉ nhắc "Streaming" chung chung, không xác nhận callback interface tương đương. Nếu BoltFFI không có, cần đổi kiến trúc event (polling, hoặc channel phía native) thay vì port thẳng.
- **`uniffi::Object` (handle có state, nhiều method, `Arc` nội bộ)** dùng cho engine handle (`host-ffi/src/lib.rs:189`, `ffi/src/lib.rs:147`) — BoltFFI tài liệu mẫu chỉ có free function (`#[export] fn distance(...)`); chưa xác nhận object/instance có method y hệt.
- **Async runtime.** UniFFI dùng `async_runtime = "tokio"` qua `async-compat`; BoltFFI quảng cáo async/await, coroutine, `CompletableFuture`, Task, Promise theo từng ngôn ngữ nhưng chưa đọc code để biết cách cấu hình runtime dùng chung (liên quan vấn đề runtime một luồng đang mở ở `.unslop-anything/visits/2026-12-18-0905-core-ui-bridge.md`).
- **Độ trưởng thành CLI/generator.** BoltFFI chưa 1.0, không có track record production; repo không liệt kê version ổn định lâu dài. Rủi ro lớn nhất của ADR này.
- **Drift check CI.** CI hiện diff binding Kotlin đã sinh (không diff Swift — mục mở ở báo cáo bridge); chưa biết BoltFFI xuất ra cấu trúc file nào để viết lại bước diff này.
- **KMP/C#/Python không cần ở đây** (Pocketdesk chỉ Swift + Kotlin) nên phần hỗ trợ "Experimental"/"Planned" của BoltFFI cho các ngôn ngữ đó không chặn quyết định.

## Hệ quả

- **PR #74 (ADR 0025 trên UniFFI) không merge theo hướng cũ** — làm lại phần implement khi migrate, dùng cùng thiết kế mã lỗi nhưng sinh bằng BoltFFI.
- **`scripts/macos-core.sh` và `scripts/android-core.sh`** cần viết lại để gọi `boltffi pack` thay vì `cargo run --bin uniffi-bindgen`.
- **Binding Swift/Kotlin đã commit từ trước (UniFFI) bị thay toàn bộ**, không incremental — API shape khác (free function thay method trên object sinh ra, nếu mục "Object" ở trên không có tương đương).
- **Điều kiện xem lại:** nếu callback interface hai chiều hoặc `Object`/handle-with-state không có trong BoltFFI, ADR này không khả thi như viết — quay lại ADR 0025 trên UniFFI hoặc đổi kiến trúc event trước khi tiếp tục migrate.
- **Thứ tự làm:** xác nhận hai mục rủi ro nhất (`with_foreign`, `Object`) bằng một crate Rust mẫu nhỏ trước khi đụng `host-ffi`/`ffi` thật — cùng tinh thần "bản thử mỏng" bước 0 của roadmap, áp cho lần đổi generator này.
