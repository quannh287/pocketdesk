# ADR 0026 — Generator FFI đổi từ UniFFI sang BoltFFI (thay 0025, sửa phần FFI của 0001)

**Trạng thái:** Accepted. **Ngày:** 2026-12-18.

## Bối cảnh

[ADR 0001](0001-rust-core-uniffi-native-ui.md) chốt UniFFI làm generator FFI cho lõi Rust, sinh binding Swift (`host-ffi` cho Mac) và Kotlin (`ffi` cho Android). [ADR 0025](0025-coded-errors-across-ffi.md) đổi lỗi FFI từ chuỗi sang enum có mã (`AckCode`, `AdoErrorKind`, `HostErrorKind`, `ClientErrorKind`) để UI tự dịch theo `kind`.

BoltFFI sinh exception bản ngữ từ enum lỗi Rust (Swift `Error` enum, Kotlin sealed class kế thừa `Exception`), gọi qua C ABI/JNI trực tiếp thay vì serialize mọi giá trị như UniFFI, và không cần JNA trên Android. Quyết định ở đây: đổi generator, giữ thiết kế mã lỗi.

## Quyết định

- **BoltFFI `0.32.1` thay UniFFI** cho `core/crates/host-ffi` (Swift) và `core/crates/ffi` (Kotlin). Ghim cùng một version cho crate `boltffi` và CLI `boltffi_cli`.
- **Thiết kế mã lỗi của ADR 0025 giữ nguyên**, là enum Rust trong crate FFI; chỉ đổi macro: `#[error]` cho `HostFfiError`/`FfiError`, `#[data]` cho record/enum, `#[export]` cho class, trait callback và hàm. Bảng dịch mã → câu chữ vẫn ở UI (`HostErrors.swift`, `PocketCore.kt`), vì đó là việc i18n, không phải việc của generator.
- **Runtime tokio riêng trong mỗi crate FFI.** BoltFFI không có executor: Swift/Kotlin poll future. Mọi export async chạy qua `on_rt`, vào `RT` (multi-thread) mỗi lần poll để `tokio::spawn`, timer và socket tìm thấy runtime. Việc này cũng gỡ vấn đề "cả engine chạy trên một thread" mà `async-compat` của UniFFI gây ra.
- **Class trả về theo giá trị** (`Result<PocketHost, _>`), không `Arc<Self>`: BoltFFI từ chối `Arc` của class.
- **Sinh binding:** `scripts/macos-core.sh` gọi `boltffi generate swift`; `scripts/android-core.sh` gọi `boltffi pack android` (build `.so`, biên dịch JNI glue bằng clang của NDK, sinh Kotlin). Cấu hình ở `boltffi.toml` cạnh mỗi crate. CI diff binding đã commit của cả Swift lẫn Kotlin.

## Phương án đã loại

- **Giữ UniFFI, chỉ làm ADR 0025:** hoạt động (PR #74), nhưng giữ JNA, giữ runtime một thread của `async-compat`, và cái panic khi callback Kotlin ném lỗi.
- **Diplomat:** tập trung C/C++, không nhắm thẳng Swift/Kotlin.
- **cxx:** chỉ C++/Rust.

## Đã kiểm chứng

Bằng crate mẫu dựng theo đúng hình `host-ffi`/`ffi`, rồi trên crate thật:

- **Callback trait** (`HostListener`/`ClientListener`, `Arc<dyn _ + Send + Sync>`) được gọi từ thread worker tokio, cả Swift lẫn Kotlin (JVM).
- **Class có state** với method sync và async, hàm async trả về class, `Drop` chạy khi phía native thả handle.
- **Lỗi có payload** bắt được theo kiểu: Swift `catch HostFfiError.ack(let code)`, Kotlin `catch (e: FfiError.BadInput)`.
- **Callback Kotlin ném exception:** JNI glue in log rồi bỏ qua, Rust chạy tiếp. Vì thế bỏ `catch_unwind` ở `ffi`.
- **Crate thật:** gate core, clippy Android, `swift test`, app Mac demo chạy (task, snapshot, event), binding Kotlin chạy trên JVM với `.so`/JNI glue thật (identity, `LocalEngine`, `start_client` mở cổng, event từ thread Rust); `compileDebugKotlin` qua. Sinh lại binding cho ra kết quả giống hệt.

## Hệ quả

- **Mọi export async ở Swift là `async throws`**, kể cả hàm không lỗi (`FfiError` của BoltFFI khi tầng FFI hỏng); gọi bằng `try?` ở chỗ không có lỗi nghiệp vụ.
- **Class Swift không được đánh dấu `Sendable`**; app khai `extension PocketHost: @unchecked Sendable` vì phía Rust là `Send + Sync`. Binding vẫn ở target Swift 5.
- **Class Kotlin là `AutoCloseable`, không có `Cleaner`:** handle không `close()` thì rò phía Rust. `PocketCore` giữ client/local suốt đời app nên chưa ảnh hưởng.
- **Kotlin đổi package** `uniffi.pocketdesk_ffi` → `dev.pocketdesk.ffi`; bỏ JNA và rule ProGuard của nó.
- **BoltFFI chưa 1.0**, chưa có track record production. Đường lùi: PR #74 (UniFFI + ADR 0025) vẫn còn trong lịch sử.

## Chưa kiểm chứng

- **Chạy trên máy Android thật/emulator:** chưa có thiết bị; mới chạy binding Kotlin với JNI glue trên JVM desktop.
- **Cancel:** huỷ Task Swift/Job Kotlin chỉ đánh dấu future Rust, không chặn giữa chừng; chưa có chỗ nào trong app dựa vào cancel.
