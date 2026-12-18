# Tham khảo

Trạng thái: **đã đọc** (nội dung được lấy từ chính trang), **tìm kiếm** (chỉ thấy qua kết quả tìm kiếm, chưa đọc mã nguồn), **kiến thức nền** (chưa có nguồn).

## Thiết kế gốc

- [peetzweg/opendisplay](https://github.com/peetzweg/opendisplay) — đã đọc README. GPL-3.0; chỉ học thiết kế, không copy code.
- [OpenDisplay PROTOCOL.md](https://github.com/peetzweg/opendisplay/blob/main/PROTOCOL.md) — đã đọc: framing, handshake, keepalive, reconnect.
- **OSMates** (cục bộ: `/Users/quannh2871/Development/PERSONAL/osmates`, MIT) — đã đọc ADR 0012 (MCP server), 0031 (job), 0036 (bề mặt tool), 0077 (quyền, phê duyệt, lease). Nguồn cho [ADR 0006](adr/0006-agent-control-surface.md).
- [ersinkoc/phonebox](https://github.com/ersinkoc/phonebox) — đã đọc README, `docs/GUIDE.md` (Security & privacy, AI agent permission prompts, Power standby), `ApprovalStore.cs`, `BrowserGuard.cs`. MIT. Nguồn cho bước 10–12 của [roadmap](roadmap.md).

## Chọn lõi và FFI

- [BoltFFI](https://github.com/boltffi/boltffi) và [docs](https://boltffi.dev/docs/overview) — đã đọc: classes, callbacks, async (không có executor), errors; đã thử bằng crate mẫu trước khi đổi ([ADR 0026](adr/0026-boltffi-replaces-uniffi.md)).
- [UniFFI manual](https://mozilla.github.io/uniffi-rs/latest/) — đã đọc: Kotlin, Swift, Python chính thức; proc-macro, async, callback có trang riêng (chưa đọc chi tiết).
- [uniffi-bindgen-cs](https://github.com/NordSecurity/uniffi-bindgen-cs) — tìm kiếm: .NET Core 6+, async; chậm phiên bản UniFFI; không nhắc WinUI.
- [Tauri v2: Start](https://v2.tauri.app/start/), [Architecture](https://v2.tauri.app/concept/architecture/), [IPC](https://v2.tauri.app/concept/inter-process-communication/), [Mobile plugins](https://v2.tauri.app/develop/plugins/develop-mobile/) — đã đọc: UI webview; Swift/Kotlin chỉ cho plugin.
- [KMP overview](https://kotlinlang.org/docs/multiplatform/kmp-overview.html), [C interop](https://kotlinlang.org/docs/native-c-interop.html), [target tiers](https://kotlinlang.org/docs/native-target-support.html), [native binaries](https://kotlinlang.org/docs/multiplatform/multiplatform-build-native-binaries.html) — đã đọc.
- [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile) — tìm kiếm: bind cho Android và Apple.
- [Swift SDK for Android](https://forums.swift.org/t/announcing-the-swift-sdk-for-android/82845) — tìm kiếm: Swift 6.3, 2026-03-24.
- [Crux](https://github.com/redbadger/crux), [crux_core](https://docs.rs/crux_core/latest/crux_core/), [crux_time](https://docs.rs/crux_time/latest/crux_time/), [issue #680](https://github.com/redbadger/crux/issues/680), [PR #628](https://github.com/redbadger/crux/pull/628) — đã đọc/tìm kiếm.
- Ví dụ lõi Rust + UI native: [Tuist: Native edges](https://tuist.dev/blog/2026/11/02/native-edges), [bayaan-native](https://github.com/thebayaan/bayaan-native), [ai-assisted-rust-winui-swiftui-starter](https://github.com/DevPlus31/ai-assisted-rust-winui-swiftui-starter), [Suisui #405](https://github.com/albert-einshutoin/Suisui/issues/405) — tìm kiếm.

## Điện màn hình

- [Dash & Hu, "How much battery does dark mode save?" (MobiSys '21)](https://dl.acm.org/doi/pdf/10.1145/3458864.3467682), [Mobile Enerlytics](https://mobileenerlytics.com/dark-mode/) — đã đọc tóm tắt: độ sáng là đòn bẩy chính, nền tối chỉ thắng lớn ở độ sáng cao. Nguồn cho [điện màn hình OLED](oled-screen-power.md).

## Transport

- [rsms/peertalk](https://github.com/rsms/peertalk), [crate `peertalk`](https://docs.rs/peertalk/latest/peertalk/) — tìm kiếm; độ chín của crate Rust chưa kiểm tra.
- [chrisballinger/Tether-iOS](https://github.com/chrisballinger/Tether-iOS) — tìm kiếm: usbmuxd, app iOS foreground.
- Stream màn hình (không dùng): [ScreenMirrorApp](https://github.com/VigaNik/ScreenMirrorApp), [telemachus](https://github.com/VariableThe/telemachus), [iframe](https://github.com/sciamop/iframe).

## Phiên bản hệ điều hành

- [Compose setup](https://developer.android.com/develop/ui/compose/setup) — đã đọc: `minSdk` 21 trở lên.
- Liquid Glass cần iOS/macOS 26 — **kiến thức nền**: trang Apple đọc được chỉ trả về tiêu đề.

## Chưa kiểm chứng

- WinUI gọi được binding C# của UniFFI; GTK4 đủ cho UI quản trị; `keyring` phủ cả ba kho bí mật; `peertalk` (Rust) đủ chín; iPhone 11 lên được iOS 26.
- Các điều này xử lý ở bước 0 của [roadmap](roadmap.md).
