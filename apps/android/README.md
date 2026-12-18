UI native: Jetpack Compose (client), minSdk 31. Bước 6.

- `app/`: UI Compose.
- `core-ffi/`: `.so` của lõi Rust và binding BoltFFI (`dev.pocketdesk.ffi`, gọi qua JNI); chạy `scripts/android-core.sh` để dựng lại.

## Chạy debug và dựng lại lõi Rust

- **Nguồn lõi:** `app` luôn dùng `:core-ffi` build từ nguồn, nên khớp code Rust trong cây; cần Rust + NDK.
- **Cần cài một lần:**
  - Rust toolchain (`rustup`), rồi `rustup target add aarch64-linux-android x86_64-linux-android`.
  - NDK: Android Studio → SDK Manager → SDK Tools → NDK; script đọc `$ANDROID_HOME/ndk` (mặc định `~/Library/Android/sdk`).
  - `cargo install boltffi_cli@0.32.1 --locked` (cùng version với crate `boltffi`).
- **Khi nào phải dựng lại:** lần đầu clone (`jniLibs/` bị gitignore), và mỗi lần đổi code dưới `core/` mà `ffi` dùng (`ffi`, `app`, `focus`, `client`, `session`, `protocol`, ...). Chỉ đổi UI Kotlin thì không cần.
- **Lệnh:** `scripts/android-core.sh` (build `.so` bản release cho `arm64-v8a`, `x86_64` vào `core-ffi/src/main/jniLibs`, sinh lại binding `dev/pocketdesk/ffi/PocketdeskFfi.kt`), rồi `cd apps/android && ./gradlew installDebug`.
- **Binding là file commit:** đổi API công khai của `ffi` thì commit cả file `.kt` sinh ra; CI báo lỗi nếu nó lệch.
- **Không copy `.so` vào `app/src/main/jniLibs`:** AGP đã merge `jniLibs` của `core-ffi`, bản copy cũ ở đó sẽ được đóng gói thay và gây `UnsatisfiedLinkError` ngay khi mở app.
- **Máy ảo x86 hay thiết bị arm64:** chỉ hai ABI trên được dựng; máy 32-bit không chạy được.

