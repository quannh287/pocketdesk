# CI/CD

## Nguyên tắc

- **PR chỉ kiểm tra,** không publish gì.
- **Push `main`** chỉ publish thứ không cần secret (AAR của `core-ffi`).
- **Tag `v*`** là điều kiện duy nhất để dùng secret và ký.
- **Path filter** để tránh tốn runner macOS: đổi `core/**` thì chạy mọi job; đổi `apps/android/**` thì chỉ chạy Android.

## Đang chạy (`.github/workflows/ci.yml`)

- **Trigger:** `pull_request` vào `main`, `push` lên `main`, `workflow_dispatch`; push mới trên cùng ref huỷ run cũ.
- **`rust-core`:** `cargo fmt --check`, `clippy -D warnings`, `cargo test --workspace` trong `core/`.
- **`android-apk`:** `scripts/android-core.sh` (build `.so`, sinh binding Kotlin), kiểm tra binding đã commit không lệch, `testDebugUnitTest`, `assembleDebug`; APK debug là artifact 7 ngày.
- **macOS app, iOS simulator:** TBD (comment trong workflow) cho tới khi hai app xong.

## Cache

- **Rust:** `Swatinem/rust-cache` (registry và `core/target`). **Gradle:** `setup-gradle`. **`cargo-ndk`:** `actions/cache` cho binary, bỏ qua `cargo install` khi trúng cache.
- **Chỉ `main` ghi cache Gradle,** PR chỉ đọc. Cache tạo trên nhánh PR không dùng được cho nhánh khác, nên lần chạy đầu sau khi merge vào `main` sẽ nguội; từ lần sau mới nhanh.
- **Lần chạy đầu luôn nguội:** `android-apk` mất khoảng 6 phút khi chưa có cache.

## Publish AAR `core-ffi` (`publish-core-ffi.yml`)

- **Trigger:** push `main` có đổi `core/**`, `apps/android/core-ffi/**` hoặc `scripts/android-core.sh`; hoặc chạy tay (`workflow_dispatch`).
- **Kết quả:** GitHub Release `core-ffi-v<major.minor>.<run_number>` kèm `core-ffi-<version>.aar`; version không ghi đè được nên mỗi lần là bản mới.
- **App lấy AAR:** qua repo Ivy trỏ vào Release (repo public nên không cần token); `app` tự khai JNA và coroutines vì Release không có POM.
- **Cờ `useLocalCore`** (`apps/android/gradle.properties`): `true` build `:core-ffi` từ nguồn, `false` lấy AAR theo `coreFfiVersion`. CI Android luôn truyền `true`.
- **Mặc định `false`:** `coreFfiVersion=0.1.1` (Release đầu tiên). Đổi code Rust thì dùng `-PuseLocalCore=true`, sau khi merge và có Release mới thì nâng `coreFfiVersion`.
- **Vì sao Release thay vì GitHub Packages:** Packages bắt buộc token để đọc, kể cả repo public.

## Desktop

| Host | Nối Rust | CI | Đóng gói |
|---|---|---|---|
| macOS | `host-ffi` + binding Swift | `macos-26`: `macos-core.sh`, `swift build`, `swift test` | `.app` / `.dmg`, Developer ID, notarize |
| Windows | DLL + binding C# | `windows-latest`: `cargo build`, `dotnet build`, `dotnet test` | MSIX hoặc installer, chứng chỉ ký code |
| Linux | gọi thẳng crate Rust | `ubuntu-latest`: `cargo build`, `cargo test` (cần GTK4, libadwaita) | AppImage, Flatpak hoặc `.deb` |

- **Mỗi host** có job "binding không lệch" như Android.
- **Cache:** các host dùng chung workspace Rust nên dùng chung cache `core/`.

## Chưa làm

- **Release có ký:** keystore Android, Developer ID, cert iOS, chứng chỉ Windows; chạy khi push tag `v*`.
- **Cổng bảo mật:** không phát hành bản nào nhận lệnh từ điện thoại trước khi roadmap bước 11 xong.
- **E2E:** `e2e-android.sh`, `ios-screenshots.sh` chạy tay hoặc theo lịch.
- **Branch protection:** bắt buộc check, kèm một job gộp kết quả để job bị path filter bỏ qua không chặn merge.
- **Dependabot, `cargo audit`.**
