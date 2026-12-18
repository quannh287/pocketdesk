Build XCFramework, AAR, DLL; sinh binding BoltFFI (cần `cargo install boltffi_cli@0.32.1 --locked`).

- `android-core.sh`: ghi `.so` và binding Kotlin vào `apps/android/core-ffi`.
- `macos-core.sh`: ghi binding Swift vào `apps/macos/Sources`.
- `android-apk.sh`: dựng APK debug (`--release`, `--core`) rồi cài lên mọi thiết bị adb đang cắm.
