SwiftUI app (macOS 26) trong `Sources/FocusDesk`; `apps/ios` build UI điện thoại từ cùng nguồn.

```
swift run                 # app macOS
FOCUS_DEMO=1 swift run    # dữ liệu mẫu, không gọi ADO
swift test
```

Lõi Rust (host) được link vào app:

```
scripts/macos-core.sh     # build core/crates/host-ffi và sinh binding Swift; chạy trước swift build
scripts/macos-app.sh      # đóng gói PocketDesk.app (lõi link tĩnh, .icns, ký ad-hoc) rồi cài vào /Applications
```
