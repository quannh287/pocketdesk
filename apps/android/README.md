UI native: Jetpack Compose (client), minSdk 31. Bước 6.

- `app/`: UI Compose.
- `core-ffi/`: `.so` của lõi Rust và binding UniFFI; chạy `scripts/android-core.sh` để dựng lại.

## Chạy debug và dựng lại lõi Rust

- **Nguồn lõi:** mặc định `useLocalCore=false`, app lấy AAR từ GitHub Release `core-ffi-v<coreFfiVersion>` (ghim trong `gradle.properties`), không cần Rust hay NDK. Thêm `-PuseLocalCore=true` để build `:core-ffi` từ nguồn khi đang đổi code Rust.
- **Cần cài một lần** (chỉ khi dùng `-PuseLocalCore=true`):
  - Rust toolchain (`rustup`), rồi `rustup target add aarch64-linux-android x86_64-linux-android`.
  - NDK: Android Studio → SDK Manager → SDK Tools → NDK; script đọc `$ANDROID_HOME/ndk` (mặc định `~/Library/Android/sdk`).
  - `cargo install cargo-ndk`.
- **Khi nào phải dựng lại:** lần đầu clone (`jniLibs/` bị gitignore), và mỗi lần đổi code dưới `core/` mà `ffi` dùng (`ffi`, `app`, `focus`, `client`, `session`, `protocol`, ...). Chỉ đổi UI Kotlin thì không cần.
- **Lệnh:** `scripts/android-core.sh` (build `.so` bản release cho `arm64-v8a`, `x86_64` vào `core-ffi/src/main/jniLibs`, sinh lại binding `uniffi/pocketdesk_ffi.kt`), rồi `cd apps/android && ./gradlew -PuseLocalCore=true installDebug`.
- **Binding là file commit:** đổi API công khai của `ffi` thì commit cả file `.kt` sinh ra; CI báo lỗi nếu nó lệch.
- **Máy ảo x86 hay thiết bị arm64:** chỉ hai ABI trên được dựng; máy 32-bit không chạy được.
- **Sau khi merge:** workflow `Publish core-ffi` tạo Release mới; nâng `coreFfiVersion` lên bản mới nhất để người khác khỏi dựng lại. Khi FFI vừa có hàm mới, build mặc định (`useLocalCore=false`) **không compile được** cho tới lúc nâng — dùng `-PuseLocalCore=true` trong lúc chờ.

