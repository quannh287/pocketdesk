Build the XCFramework, AAR and DLL; generate BoltFFI bindings (needs `cargo install boltffi_cli@0.32.1 --locked`).

- `android-core.sh`: writes the `.so` and the Kotlin binding into `apps/android/core-ffi`.
- `macos-core.sh`: writes the Swift binding into `apps/macos/Sources`.
- `android-apk.sh`: builds a debug APK (`--release`, `--core`) and installs it on every connected adb device.
- `app-icons.sh`: renders `docs/brand/*.svg` into the macOS, iOS and Android app icons (needs `brew install librsvg`).
