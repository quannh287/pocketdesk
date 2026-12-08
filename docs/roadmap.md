# Roadmap

## Thứ tự làm

0. **Bản thử mỏng (spike), trước khi viết lõi thật:** một crate Rust nhỏ có một hàm async, một callback (foreign trait) và một kiểu lỗi; gọi từ Swift, Kotlin và C#; thử luôn `keyring` và một cửa sổ GTK4. Mục đích: xác nhận các mục "Chưa kiểm chứng" của [ADR 0001](adr/0001-rust-core-uniffi-native-ui.md). Làm Windows (C#) trước vì rủi ro cao nhất.
1. **`protocol`:** framing, message, phiên bản, có test vector dùng chung (file dữ liệu để mọi ngôn ngữ đối chiếu).
2. **`app`:** Command bus, `Principal`, quyền, kiểm toán; từ đầu mọi lệnh đi qua đây ([ADR 0006](adr/0006-agent-control-surface.md)).
3. **`focus`:** port state machine Pomodoro/Timer, nhóm/sắp xếp từ Swift; `SyncTests` làm đặc tả. **`ado`:** port client ADO (kèm ghi ngược `Completed Work`/`State` và hàng đợi offline).
4. **`session` + `transport-lan`:** mutual TLS, ghép cặp, handshake, keepalive, reconnect; chạy giữa host macOS và một client.
5. **`ffi` + tích hợp Swift:** app macOS và app iOS dùng lõi (cần tạo app target Xcode để cài lên iPhone).
6. **Client Android** (Compose) qua LAN.
7. **USB:** iOS (usbmuxd), rồi Android (`adb forward`, cân nhắc AOA).
8. **Module `vault`** với `SecretStore` native và luồng `reveal`.
8b. **Module `control`:** `SystemControl` native cho macOS trước (âm lượng, media), phân tầng rủi ro, màn điều khiển trên client; lệnh tầng cao (khoá, ngủ) sau khi có luồng xác nhận trên host.
9. **Host Windows** (WinUI 3 + C#), rồi **host Linux** (GTK4).
10. **Agent:** `mcp` + `cli`, quyền theo agent, phê duyệt, lease, job.
    - **Cài hook vào config của tool khác** (vd. `~/.claude/settings.json`): giữ nguyên hook khác, để backup cạnh file; gỡ chỉ xoá entry của mình, file không có hook của mình thì để nguyên; không đi theo symlink (stow, home-manager) mà báo người dùng; đặt lại quyền `600` sau khi ghi.
10b. **Tiết kiệm pin:** giảm số lần đánh thức CPU và radio; pin hao vì thức dậy thường xuyên, không phải vì ngôn ngữ. Làm theo thứ tự:
    - **Ticker ngủ tới deadline (đã làm):** `Module::next_tick` + `App::next_wake`; `LocalEngine` chờ trên `Condvar`, host gộp tick và persist vào `timekeeper` thức theo deadline hoặc khi state đổi. Chờ tối đa `MAX_NAP` = 30 s vì đồng hồ đơn điệu dừng khi máy ngủ.
    - **Keepalive thưa hơn (đã làm):** ping 2 s → 10 s, im lặng 5 s → 30 s; handshake vẫn 5 s. Còn lại: chỉ ping khi app ở foreground.
    - **Hết giờ do OS báo (đã làm):** Android `AlarmManager.setExactAndAllowWhileIdle` (`USE_EXACT_ALARM`), iOS `UNNotificationRequest` time-sensitive, đặt tại `endsAt` mỗi lần snapshot đổi. Chưa kiểm trên máy thật.
    - **Backoff discovery (đã làm):** 1 s trong 10 s đầu, 5 s tới một phút, sau đó 30 s; mDNS `Found::Up` và USB đánh thức vòng lặp nên nghỉ dài không làm chậm lúc thiết bị xuất hiện.
    - **Màn hình (đã làm trên Android):** vào Focus thì `screenBrightness` 0.35 và `preferredRefreshRate` 60 Hz ở mức window, nên thoát Focus là hệ thống tự lấy lại. iOS bỏ qua: `UIScreen.brightness` là cài đặt toàn máy, app chết giữa chừng là người dùng ở lại màn tối ([điện màn hình OLED](oled-screen-power.md)).
    - **QoS thread trên Apple (đã làm):** thread ticker của `LocalEngine` (tick timer + ghi file) đặt `QOS_CLASS_UTILITY`. Runtime tokio của host do uniffi dựng nên không đặt được QoS ở đó, mà Mac thường cắm điện. Android không điều khiển core/governor đáng tin, bỏ qua.
    - **Kiểm chứng (chưa làm, cần máy thật):** `adb shell dumpsys batterystats --reset`, chạy một pomodoro, rồi `adb shell dumpsys batterystats --charged dev.pocketdesk` trước/sau; iOS dùng Xcode Energy Log. Hẹn giờ do OS báo cũng chờ cùng lượt kiểm này.
11. **Cứng hoá bảo mật (cổng trước khi phát hành):** chỉ bản gắn `-beta` (README ghi rõ chưa review, vd. `v0.1.1-beta`) được phát hành khi phase này chưa xong; không phát hành bản ổn định nào nhận lệnh từ điện thoại ngoài máy dev trước đó. Nguồn: so sánh với Sanad, Remote Terminal, Oripane, PhoneBox ([references](references.md)).
    - **Ghép cặp:** host hiện hộp xác nhận native (tên thiết bị + vài ký tự đầu vân tay) trước khi ghim `phoneFp`; hạn token, chống phát lại và quy tắc thu hồi đã ghi ở [ADR 0004](adr/0004-security-pairing-and-secrets.md). Còn lại: nhờ người ngoài review `proof`. **Ghép cặp không cần camera đã bỏ** — thay bằng quét QR trong app (xem Tiến độ); phương án link + mã kiểm tra chỉ quay lại nếu có host không hiện được QR.
    - **Phiên (đã làm phần quyết định được):** hạn phiên, chính sách nhiều điện thoại và lập luận hạn token/chống phát lại đã chốt trong [ADR 0004](adr/0004-security-pairing-and-secrets.md). Nút **Khoá mới** trên trang Thiết bị đổi chứng chỉ Mac và quên mọi điện thoại cùng lúc; thu hồi từng thiết bị đã có từ trước. Còn lại: chiếm phiên khi có máy thứ hai (hiện máy đầu tiên dial được thắng, máy kia chờ vòng sau).
    - **Chương trình cùng user:** khoá TLS của host **đã chuyển vào Keychain** (2026-12-08), `identity.json` chỉ còn `hostId`. Còn lại: threat model cho IPC cục bộ và MCP; xác thực người gọi, kiểm `Origin`/`Host` (chống CSRF, WebSocket hijacking, DNS rebinding) ([ADR 0006](adr/0006-agent-control-surface.md)). Nếu có endpoint HTTP cục bộ thì kiểm cả `Sec-Fetch-Site`: trình duyệt bỏ `Origin` với GET khác trang, nên chỉ kiểm `Origin` là chưa đủ.
    - **Host kiểm lại mọi ràng buộc:** nút chặn trên UI điện thoại (đếm ngược trước "Always allow", bấm hai lần cho lệnh rủi ro cao) chỉ là tiện ích; kiểm tra thật nằm ở host.
    - **Ghi từ điện thoại thật hẹp:** mỗi lần sửa một phần nhỏ (một mục todo), kèm phiên bản và đúng mục điện thoại đã thấy; host từ chối nếu dữ liệu đã đổi. **Đã làm:** `rev` theo từng task, host trả `conflict` ([protocol](protocol.md)).
    - **Lệnh `control`:** danh sách từ chối cứng ở host (không phụ thuộc quyền đã cấp); mỗi lệnh mới phải có tầng trước khi thêm; clipboard (nếu có) bật riêng từng chiều, mặc định tắt.
    - **Truy cập từ xa:** transport qua Tailscale cùng mutual TLS; không relay đám mây ([ADR 0003](adr/0003-connection-roles-and-transports.md)).
    - **Kiểm chứng:** test cho từ chối lệnh vượt tầng, token hết hạn/phát lại, thiết bị bị thu hồi; thư viện TLS/QR trên mobile đã thử ghim chứng chỉ tự ký.
    - **Công khai (đã làm):** `SECURITY.md`, private vulnerability reporting đã bật trên GitHub, README ghi rõ thiết kế ghép cặp chưa ai review. **`PRIVACY.md` đã có** (2026-12-08): hiện không có kết nối ra ngoài nào; cập nhật khi ADO sync quay lại.
12. **Phát hành và vận hành:**
    - **Script cài** kiểm SHA-256 bản tải về; chạy lại là cập nhật mà vẫn giữ pairing và cài đặt.
    - **Chế độ chờ của điện thoại:** có thời gian ân hạn (mặc định 30 giây) trước khi thôi giữ màn hình, không xin `WAKE_LOCK`; cài đặt hệ thống nào app đổi thì lưu giá trị cũ và trả lại khi tắt chế độ.

13. **Màn phụ e-ink (Kindle) — đã chốt hướng (a):** dùng Kindle làm màn hiển thị thứ hai cho Focus, đặt cạnh máy Mac. Kindle **không chạy Android** (Linux + framework riêng), nên không có đường "cài APK"; host tự chạy một site nhỏ trong LAN cho trình duyệt Kindle mở. Ba hướng đã cân, **chốt (a)**:
    - **(a) Trình duyệt thử nghiệm của Kindle (làm trước):** host mở một endpoint HTTP trong LAN trả về một trang HTML đơn sắc, không JS, `<meta http-equiv="refresh" content="15">`. Không cần jailbreak, không cần client mới. Rào: WebKit rất cũ, không nhận chứng chỉ tự ký nên phải là HTTP thuần, không có mDNS nên phải gõ tay `http://<ip>:<port>/<token>`. Trước khi viết gì: mở thử một trang tĩnh trên chính cái Kindle đang có.
    - **(b) Host render sẵn ảnh (chưa làm):** host vẽ panel thành PNG 1-bit đúng kích thước màn; Kindle (đã jailbreak, KUAL + một script `eips`) kéo ảnh mỗi N giây. Bỏ được HTML/CSS trên thiết bị cổ, nhưng đổi lấy jailbreak theo từng bản firmware.
    - **(c) KUAL extension native (chưa làm):** toàn quyền, partial refresh, nhưng phải nuôi theo firmware; chỉ làm nếu (a) và (b) đều không đủ.
    - **Thiết kế cho e-ink, không port UI điện thoại:** làm mới tối đa ~1 lần/15 s, không chuyển động, không bóng đổ, không đồng hồ đếm từng giây (hiện số phút còn lại làm tròn). Nội dung đủ cho một màn liếc: task đang chạy, pha, số phút còn lại, 3 task kế tiếp, trạng thái nối. Ghosting ⇒ bố cục cố định, chỉ đổi chữ.
    - **Vai trò `display` chỉ đọc:** thiết bị loại này không gửi `cmd`, nên không cần tầng quyền mới và không mở rộng bề mặt tấn công. Bấm để ra lệnh (nếu có) là bước sau, phải đi qua đúng luồng quyền như điện thoại.
    - **Bảo mật (gắn với bước 11):** endpoint HTTP thuần phá mô hình mutual TLS, nên mặc định tắt, bind đúng một interface LAN, token một lần trong URL, chỉ đọc, và host hiện rõ là đang bật. Ghi vào [ADR 0004](adr/0004-security-pairing-and-secrets.md) khi chốt.
    - **Không chỉ Kindle:** cùng một endpoint phục vụ được tablet cũ, Boox, reMarkable — Kindle chỉ là máy thử đầu tiên. Đừng viết gì riêng cho Kindle ở phía host.
    - **Mốc dừng:** nếu (a) hiển thị được và đọc được ở khoảng cách tay với, dừng ở đó.

## Tiến độ

- **Quét QR trong app Android (2026-12-08):** màn Ghép có nút **Quét mã QR** dùng Google Code Scanner của Play Services, nên app không xin quyền `CAMERA` và không tự dựng preview; bộ quét tải theo yêu cầu, APK release chỉ tăng 6.4 MB → 6.6 MB. Dán lời mời vẫn giữ làm đường dự phòng khi máy không có Play Services hoặc chưa tải được bộ quét. **Chưa kiểm trên máy thật** (một agent khác đang dùng điện thoại): mới chỉ `assembleDebug`/`assembleRelease` pass và cài được.
- **Khoá host vào Keychain (2026-12-08, bước 11):** `identity.json` chỉ còn `hostId`; chứng chỉ và khoá riêng nằm chung một mục login keychain (`dev.pocketdesk.mac`/`host-identity-key`), nên một bản sao file không còn giả mạo được Mac. `HostConfig.keys` chọn `Keychain` hay `File`; test và CI dùng `File` vì runner Linux không có keychain, demo cũng dùng `File` để ảnh chụp không đụng danh tính thật. Bản cài cũ tự migrate lúc khởi động. Đã kiểm: test round-trip Keychain thật (`--ignored keychain`); trên máy thật, bản cài migrate xong `identity.json` chỉ còn `hostId`, điện thoại đã ghép vẫn nối bình thường.
- **Khoá mới và cửa sổ ghép cặp tự đóng (2026-12-08, bước 11):** `HostEngine::new_key` sinh chứng chỉ host mới, quên mọi thiết bị, bỏ quyền và cắt phiên đang chạy; nút **Khoá mới** nằm ở toolbar trang Thiết bị. Điện thoại tự hẹn giờ theo `expiresAt` của lời mời: hết hạn thì xoá lời mời, thôi quảng bá `pair=1` và báo quét lại — trước đó một QR đã quét mà không ai dùng để máy mở cửa ghép cặp vô hạn. Lập luận hạn token, chống phát lại, hạn phiên và thu hồi ghi ở [ADR 0004](adr/0004-security-pairing-and-secrets.md). Đã kiểm: `cargo test --workspace` 90 pass (thêm 2 test e2e host+client thật qua TLS); trên Mac + SM-A266B thật — ghép qua USB, bấm Khoá mới thì Mac trống danh sách, điện thoại chuyển "Mất kết nối" và không tự nối lại, nhật ký ghi `Ghép thiết bị` → `Tạo khoá mới` → `Ngắt kết nối`; lời mời hết hạn trên máy thật báo đúng.
- **Thống kê Focus (2026-12-08):** `focus.json` giữ lịch sử theo từng đoạn focus (tối đa 2000 bản ghi thô, cũ hơn gộp thành tổng theo ngày); điện thoại gửi phần chưa đồng bộ bằng `importHistory`, host tự gán nguồn. Trang Thống kê trên Mac đọc `FocusModule::query("stats")` (hôm nay/tuần, chuỗi ngày, tỉ lệ hoàn thành vòng, theo giờ, theo task); không gửi dữ liệu ra ngoài máy. `FileAudit` chuyển từ `host` sang `app` để `LocalEngine` trên điện thoại cũng ghi nhật ký dùng. Đã kiểm: `cargo test --workspace` 87 pass, trang Thống kê trên app Mac.
- **App Mac cài được (2026-12-08):** `scripts/macos-app.sh` đóng gói `PocketDesk.app` (lõi Rust link tĩnh, `.icns`, ký ad-hoc) vào `/Applications`; lần chạy đầu tự đăng ký login item qua `SMAppService`, bật/tắt trong Settings. Đã kiểm: app chạy từ `/Applications`, `sfltool dumpbtm` báo `enabled, allowed`; chưa kiểm qua một lần đăng nhập lại thật.
- **Chỉ hiện trên thanh menu (2026-12-08):** Settings › Hiển thị chọn `Dock và thanh menu` (mặc định) hoặc `Chỉ thanh menu` (activation policy `.accessory`, không mở cửa sổ chính lúc khởi động). Đã kiểm trên `swift run`: đổi giá trị lúc đang chạy chuyển `Foreground` ↔ `UIElement`, khởi động với `menuBar` không có Dock và không có cửa sổ; chưa kiểm bản cài từ login item.
- **Tiết kiệm pin (2026-12-08):** ticker theo deadline thay vì mỗi giây, keepalive 10 s/30 s, hết pha do OS báo trên Android/iOS, backoff dò thiết bị tới 30 s, Focus trên Android hạ sáng + ghim 60 Hz, ticker của `LocalEngine` chạy `QOS_CLASS_UTILITY` trên Apple (bước 10b). Chưa đo pin trước/sau vì chưa có máy thật.
- **APK release 30MB → 6.4MB (2026-12-08):** build release chỉ còn abiFilter `arm64-v8a`, bật R8 minify và `shrinkResources`; `-dontwarn java.awt.**` vì JNA tham chiếu lớp AWT không có trên Android. Đã kiểm: bản shrink cài và chạy trên SM-A266B, logcat không có crash.
- **Chrome của danh sách task (2026-12-08):** nút nổi không che dòng cuối nữa (`navigationBarsPadding` cho LazyColumn), bỏ mũi tên disclosure không bấm được, thêm thanh cuộn vẽ tay. Cây task trong `FocusState` đổi sang cache lười và item gắn `contentType` để LazyColumn tái dùng view; jank còn 0.35% sau khi warm-up (12% ở lần cuộn nguội của bản debug là do JIT).
- **Release tự động cho app (2026-12-08):** tag `v*` chạy `release.yml`, dựng APK release (ký bằng khoá dev `apps/android/app/dev.keystore`, `versionName`/`versionCode` truyền từ tag và số run) cùng `PocketDesk.app` zip trên `macos-26`, rồi tạo GitHub Release kèm cả hai. Release `core-ffi-v*` vẫn chỉ là nguồn AAR lúc build, không phải bản cho người dùng.
- **Android tách module `core-ffi` (2026-12-07):** `.so` và binding UniFFI nằm riêng khỏi `app`, workflow `publish-core-ffi.yml` đưa AAR lên GitHub Release, app chọn nguồn lõi bằng `useLocalCore`; mặc định lấy AAR `0.1.4`, `-PuseLocalCore=true` để build từ nguồn.
- **Xong:** khung `core/`; `host-ffi` + app macOS dùng `HostEngine` (hộp xác nhận ghép cặp và lệnh High, QR lời mời có logo, danh sách thiết bị); foreground service cho listener Android; `deleteTask` đi qua hộp xác nhận; `protocol`; `session`; `app`; `focus` (todo cục bộ, lưu bền); `transport-lan` (TCP + mDNS); `transport-usb-android` (`adb forward`); `client`/`host`; `ffi` (UniFFI, binding Kotlin); app Android (Compose + Material 3, chuyển động, test id, icon adaptive); UI iOS 2 màn (lệnh giả, chưa nối lõi); chuyển động cho app macOS; app icon từ `docs/brand/icon-3d.svg` (clay 3D; bản flat giữ ở `icon.svg`, app macOS chọn được icon Dock trong Settings) trên iOS/Android/macOS; đổi tên hiển thị thành PocketDesk; `rev` theo từng task và ack `conflict`; event host vào Swift giữ đúng thứ tự (menu bar); `LocalEngine` + chọn nguồn trên Android (ADR 0009); đổi chủ đề màu và Settings native; ghi chú, ước lượng, cộng thời gian focus vào task, nút Thêm nổi, vuốt để xong/xoá, nhấn giữ để chọn task focus, đổi parent ([ADR 0010](adr/0010-todo-item-fields.md); Android, iOS và inspector macOS); app Mac một cửa sổ có sidebar (Tasks, Nguồn, Thiết bị, Hoạt động) đọc/ghi qua `HostEngine`, event `StateChanged`, `audit()` ([ADR 0011](adr/0011-macos-admin-window.md)).
- **Đã kiểm chứng trên Pixel 6a + Mac (2026-12-07):** ghép cặp qua USB, thêm task/chọn/start/pause/kết thúc từ điện thoại (host ghi kiểm toán), host lưu `focus.json`, tự nối lại sau `adb kill-server`, sau khi tắt/bật Wi-Fi, và sau khi khởi động lại app qua mDNS.
- **Đã kiểm chứng e2e qua Wi-Fi/mDNS (2026-12-07, `scripts/e2e-android.sh`):** ghép cặp từ đầu không USB; host khởi động lại khi phone tắt màn hình và app ở nền; tắt/bật Wi-Fi; giết cứng tiến trình phone (service dựng lại listener). Hộp xác nhận ghép cặp hiện đúng trên app Mac với phone thật.
- **Điện thoại chạy độc lập (2026-12-07, Pixel 6a, Android):** chưa ghép vẫn vào thẳng danh sách `Điện thoại`, thêm/chọn task, chạy Pomodoro, tắt hẳn app rồi mở lại vẫn còn task (`files/local/focus.json`). Mục "Nguồn dữ liệu" trong Settings chuyển qua lại Điện thoại/Mac, mỗi nguồn giữ task, lựa chọn và chế độ riêng.
- **App Mac mới với Pixel 6a (2026-12-07):** ghép qua USB (hộp xác nhận hiện một lần, sau khi proof đúng) → "Đang nối"; thêm task trên phone → Tasks trên Mac tự cập nhật; vuốt xoá trên phone → hộp "muốn xoá một task" → Cho phép → dòng `Xoá task` của thiết bị trong Hoạt động.
- **Chưa kiểm chứng:** nối lõi Rust vào app iOS, USB iOS.
- **Tạm bỏ:** `ado` ([ADR 0008](adr/0008-local-todo-instead-of-ado-sync.md)); Focus có todo list cục bộ.
- **Chưa làm về giao diện:** icon đơn sắc Android; chưa xem lại icon trên launcher/Dock thật.
- **Kế tiếp:** chế độ độc lập cho iOS ([ADR 0009](adr/0009-phone-standalone-sources.md), cần nối lõi Rust vào app iOS; iOS làm giống Android); sửa quyền theo thiết bị trong trang Thiết bị; sau đó `vault`, `control`, `mcp`/`cli`; bước 11 trước khi phát hành.

## Quy tắc xuyên suốt

- **Mọi tác dụng phụ đi qua `app`** từ bước 2, dù lúc đó mới có người dùng cục bộ và điện thoại.
- **Bí mật chỉ ở host** từ bước đầu; điện thoại không bao giờ có giá trị thật ngoài `reveal` có hạn.
- **Swift package ở `apps/macos`** (đã chuyển khỏi gốc repo bằng một commit riêng).
- **YAGNI:** mỗi crate chỉ tạo khi tới bước dùng nó.
- **Trạng thái kết nối có một nguồn duy nhất:** badge, menu bar, danh sách thiết bị đều đọc từ đó (PhoneBox #1161: menu báo "đang chờ điện thoại" khi panel vẫn chạy qua Wi-Fi). Đã kiểm trên Pixel 6a (2026-12-07): menu bar và cửa sổ Thiết bị khớp nhau qua ngắt/nối; event từ lõi vào Swift đi qua một `AsyncStream` để giữ thứ tự.

## Câu hỏi mở

- **AOA hay `adb forward`** cho Android USB: chốt sau khi thử trên Pixel 6a ([ADR 0003](adr/0003-connection-roles-and-transports.md)).
- **Thiết kế ghép cặp và `proof`:** cần review bảo mật, gồm thời hạn token và chống phát lại ([ADR 0004](adr/0004-security-pairing-and-secrets.md)).
- **Nhận diện client agent** trên Windows/Linux, và IPC cục bộ có xác thực người gọi ([ADR 0006](adr/0006-agent-control-surface.md)).
- **Danh sách `features`/module** và quy ước đặt tên.
- **Module `sync`:** đồng bộ cái gì với cái gì (ADO, dữ liệu giữa các host, bí mật giữa các host)? Chưa có phạm vi; chưa thiết kế.
- **"Các controller cơ bản":** danh sách lệnh `control` đủ dùng (âm lượng, media, độ sáng, khoá, ngủ, ...) và tầng rủi ro của từng lệnh.
- **"Điều khiển agent" từ điện thoại:** chỉ xem và duyệt/từ chối yêu cầu, hay cả khởi động/dừng phiên agent? Chưa chốt.
- **API hệ thống** để đặt âm lượng, media, khoá màn hình trên từng host (macOS, Windows, Linux) và quyền hệ điều hành cần cấp: chưa kiểm chứng.
- **Điện thoại offline lâu:** có cần hàng đợi lệnh phía điện thoại không (hiện: không).
- **Nhiều điện thoại cùng lúc:** protocol cho phép, chưa thiết kế UI và xung đột lệnh.
- **Chung repo hay tách repo:** hiện giữ chung repo này, coi ADO Focus Desk là module đầu tiên của app quản trị. Đổi nếu hướng sản phẩm tách khỏi ADO.
- **Màn "Tuần" trên Mac** (xếp task vào ngày và khung giờ theo nguồn): [ADR 0012](adr/0012-weekly-planner.md), Proposed. Cần quyết định kéo ADO một chiều trước.
- **Mã hoá nhị phân thay JSON** và `delta` thay `snapshot`: chỉ khi có số đo.
