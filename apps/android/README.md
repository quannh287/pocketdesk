Native UI: Jetpack Compose (client), minSdk 31. Step 6.

- `app/`: Compose UI.
- `core-ffi/`: the Rust core's `.so` and the BoltFFI binding (`dev.pocketdesk.ffi`, called through JNI); run `scripts/android-core.sh` to rebuild.

## Debug runs and rebuilding the Rust core

- **Core source:** `app` always uses `:core-ffi` built from source, so it matches the Rust code in the tree; needs Rust + NDK.
- **One-time setup:**
  - Rust toolchain (`rustup`), then `rustup target add aarch64-linux-android x86_64-linux-android`.
  - NDK: Android Studio → SDK Manager → SDK Tools → NDK; the script reads `$ANDROID_HOME/ndk` (default `~/Library/Android/sdk`).
  - `cargo install boltffi_cli@0.32.1 --locked` (same version as the `boltffi` crate).
- **When to rebuild:** on first clone (`jniLibs/` is gitignored), and whenever you change code under `core/` that `ffi` uses (`ffi`, `app`, `focus`, `client`, `session`, `protocol`, ...). Kotlin-only UI changes don't need it.
- **Command:** `scripts/android-core.sh` (builds release `.so` for `arm64-v8a` and `x86_64` into `core-ffi/src/main/jniLibs` and regenerates the binding `dev/pocketdesk/ffi/PocketdeskFfi.kt`), then `cd apps/android && ./gradlew installDebug`.
- **The binding is a committed file:** when you change the public API of `ffi`, commit the regenerated `.kt` too; CI fails if it drifts.
- **Don't copy `.so` into `app/src/main/jniLibs`:** AGP already merges `core-ffi`'s `jniLibs`, so a stale copy there gets packaged instead and causes `UnsatisfiedLinkError` as soon as the app opens.
- **x86 emulator or arm64 device:** only those two ABIs are built; 32-bit devices won't run it.
