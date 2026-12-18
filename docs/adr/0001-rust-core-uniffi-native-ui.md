# ADR 0001 — Lõi Rust + UniFFI + UI native cho từng nền tảng

**Trạng thái:** Accepted; mục "FFI" được sửa bởi [ADR 0026](0026-boltffi-replaces-uniffi.md) (BoltFFI thay UniFFI). **Ngày:** 2026-12-07.

## Bối cảnh

- **Sản phẩm:** app quản trị bí mật (token, keystore, ...) cho desktop macOS/Windows/Linux, kèm app mirror trên iPhone/Android.
- **Yêu cầu:** UI **native** trên mọi nền tảng; phần kết nối, protocol và logic nghiệp vụ viết **một lần**.
- **Hiện trạng:** chỉ có app macOS SwiftUI (~970 dòng) và client ADO bằng Swift.
- **Ràng buộc:** ba host desktop và hai client mobile, nên lõi dùng chung đáng làm.

## Quyết định

- **Lõi:** Rust (Cargo workspace `core/`).
- **FFI:** UniFFI, sinh binding Swift và Kotlin (hỗ trợ chính thức) và C# (qua `uniffi-bindgen-cs`, bên thứ ba).
- **UI:** native từng nền tảng: SwiftUI (macOS, iOS), Jetpack Compose (Android), WinUI 3 + C# (Windows), GTK4 + libadwaita bằng Rust (Linux, gọi thẳng các crate, không qua FFI).

## Phương án đã loại

- **Tauri v2:** UI là HTML/JS/CSS trong webview; Swift/Kotlin chỉ dùng cho plugin backend. Trái yêu cầu native UI.
- **Kotlin Multiplatform:**
  - Tài liệu không nhắc .NET/C#/WinUI; UI Windows/desktop của KMP là Compose Multiplatform trên JVM.
  - Windows native `mingwX64` ở Tier 3 (không đảm bảo kiểm thử CI, không cam kết tương thích).
  - Gọi từ C# phải tự bọc `sharedLib` + P/Invoke; tài liệu không xác nhận header C hay `.dll`.
- **Go (gomobile):** chỉ nhắm Android và Apple; không có Windows, Linux hay C#. Có nguồn nói callback và `any` khó bind (chưa kiểm chứng).
- **Swift làm lõi chung:** Swift SDK cho Android ra cùng Swift 6.3 (2026-03-24), độ chín còn tranh cãi; `swift-java` chưa 1.0; Windows workgroup mới lập 2026-01-26; không có đường sang C#.
- **Crux (Red Badger):** hay về kiến trúc lõi thuần kiểu Elm, nhưng pre-1.0 (`crux_core` 0.20.0), lõi không có I/O nên transport/socket phải viết lại ở từng shell (Swift, Kotlin, C#), dùng BoltFFI thay UniFFI, Windows không được liệt kê rõ. Chỉ **học ý tưởng**: các crate nghiệp vụ viết sans-io, mô tả effect bằng dữ liệu.

## Hệ quả

- **Tốt:** một nguồn logic và protocol; Linux dùng thẳng crate; test lõi bằng byte thuần không cần UI.
- **Chi phí:** toolchain Rust, đóng gói XCFramework/AAR/DLL, debug qua FFI, ghim phiên bản UniFFI.
- **Rủi ro lớn nhất:** `uniffi-bindgen-cs` chậm phiên bản UniFFI (một đánh giá ghi nó đứng sau 0.32; lần phát hành cuối 2026-06-23). Dự phòng: C ABI tay (`csbindgen`) cho một bề mặt hẹp.
- **Điều kiện xem lại:** huỷ cả Windows lẫn Linux trước khi `session` có code thì KMP hoặc Swift nhẹ hơn; quyết định đảo ngược được tới lúc đó.

## Chưa kiểm chứng

- WinUI gọi được binding C# của UniFFI.
- GTK4 (`gtk4-rs`) đủ cho UI quản trị; crate `keyring` phủ Keychain, Credential Manager và Secret Service.
- Async và callback của UniFFI chạy ổn xuyên Swift, Kotlin và C# (manual có trang tương ứng, chưa đọc chi tiết). Xem bản thử ở [roadmap](../roadmap.md).
