# Quyết định: lõi dùng chung cho đa nền tảng

**Trạng thái:** chốt hướng, chưa triển khai. Ngày: 2026-12-07.

## Bối cảnh

- Hiện chỉ có app macOS SwiftUI (`Sources/FocusDesk`), một layout cho iOS/màn phụ.
- Mục tiêu: UI **native** cho macOS, tablet và WinUI, dùng chung logic.

## Quyết định

- **Lõi Rust + UniFFI**, UI native từng nền tảng (SwiftUI, Compose, WinUI/C#).
- **Không dùng Tauri:** webview, mất Liquid Glass/SwiftUI/WinUI, trái mục tiêu native UI.
- **Không dùng KMP:** xem mục "Vì sao loại KMP" bên dưới.
- **Chốt: Rust.** Tauri và KMP đều đã được cân nhắc và loại.

## Binding theo nền tảng

- **Swift** (macOS/iPad/iPhone): UniFFI chính thức.
- **Kotlin** (Android, tablet, màn phụ): UniFFI chính thức.
- **C#** (WinUI): `uniffi-bindgen-cs` (bên thứ ba).

## Phạm vi lõi

- **Vào lõi:** `ADOClient` (WIQL, patch, retry transient), `WorkItem` + nhóm/sắp xếp, state machine Pomodoro/Timer, offline queue.
- **Ở lại native:** UI, Keychain, lưu cache, và (tuỳ chọn) HTTP client của hệ điều hành.

## Đánh đổi

- **Chi phí:** toolchain Rust, đóng gói XCFramework/AAR/DLL, debug qua FFI.
- **KMP nhẹ hơn** nếu chỉ có Apple + Android; không áp dụng vì có WinUI.

## Thời điểm làm (YAGNI)

- Logic dùng chung hiện ~370 dòng Swift: chưa extract.
- Làm xong ghi ngược `Completed Work`/`State` và offline queue bằng Swift trước.
- Khi bắt đầu nền tảng thứ hai (WinUI hoặc Android), port lõi sang Rust.
- `Tests/FocusDeskTests/SyncTests.swift` là đặc tả hành vi để so khớp khi port.

---

# Màn phụ: điện thoại là thin client

**Trạng thái:** chốt hướng, chưa triển khai. Ngày: 2026-12-07.

## Hướng đi

- **Thin client, không stream video.** Mac giữ state (task, timer, phase); điện thoại nhận state và tự vẽ UI native (SwiftUI/Compose), gửi lệnh ngược lại.
- **Lý do:** không cần API private (`CGVirtualDisplay`), chữ sắc nét, AMOLED đen, tính năng mới chỉ là thêm message.
- **Màn hình mở rộng thật** (kéo cửa sổ sang) không làm: cài [OpenDisplay](https://github.com/peetzweg/opendisplay) chạy song song (~6.8k sao, GPL-3.0). Chỉ dùng repo gốc `peetzweg`, không dùng fork.
- **Không copy code OpenDisplay:** GPL-3.0 sẽ kéo app này sang GPL. Chỉ học thiết kế.

## Vai trò kết nối

- **Điện thoại mở listener, Mac chủ động kết nối.** Một đường code cho mọi transport; hợp với usbmuxd vốn chỉ cho Mac → iPhone.
- **Mọi transport = một luồng byte hai chiều.** Protocol đặt trên luồng đó, không biết transport bên dưới.
- **Một phiên tại một thời điểm.** Kết nối mới chỉ thay phiên cũ sau khi gửi byte đầu tiên; kết nối im lặng bị bỏ.

## Transport

- **LAN:** Bonjour/mDNS (TXT: `id`, `pv`), TCP, `TCP_NODELAY`.
- **USB iOS:** usbmuxd tới cổng listener trên iPhone (PeerTalk / `iproxy`). App iOS phải ở foreground.
- **USB Android:** OpenDisplay dùng AOA (Android Open Accessory, bulk endpoints), không phải `adb`. Cần chọn: AOA (không cần bật USB debugging, phức tạp hơn) hay `adb forward` (đơn giản, cần debugging). Mặc định thử `adb forward` trước.
- **Cáp:** phải là cáp có data; USB 2.0 là đủ. Hub không ảnh hưởng giao thức.

## Protocol (học từ OpenDisplay PROTOCOL.md pv 3)

- **Framing:** `[4 byte big-endian độ dài][payload]`, độ dài không gồm header; giới hạn 1..2^20−1 byte; người nhận phải ghép lại qua nhiều lần đọc. Payload là JSON có `type` (đủ cho state nhỏ; đổi sang binary khi đo thấy cần).
- **Handshake:** thiết bị gửi `hello` trước (`id`, `pv`, `device`, kích thước/scale panel, năng lực); Mac trả `welcome` (`pv`, `min`). `hello` gửi lại khi có đổi (xoay, resize). `pv < min` ⇒ `updateRequired`.
- **Version:** chỉ tăng `pv` khi phá wire; thêm field/type thì không tăng. **Bỏ qua type và field lạ**, log tối đa một lần mỗi type; payload không parse được thì bỏ qua, không đóng kết nối.
- **Keepalive:** mỗi bên gửi gì đó ít nhất mỗi ~5s; `ping` mỗi 2s, bên kia trả `pong`; im lặng >5s thì ngắt. Không sao chép phần đồng bộ đồng hồ NTP: đồng hồ timer là của Mac, điện thoại chỉ nhận `endsAt` tuyệt đối + `now`.
- **Resync:** điện thoại gửi `sync` khi vừa vào hoặc vừa quay lại từ nền; Mac luôn gửi snapshot đầy đủ khi (re)connect. Tương đương `kf` của OpenDisplay.
- **Reconnect:** Mac redial sau ~1s, timeout 5s mỗi lần; giữ giao diện lần cuối 10s trước khi báo mất kết nối.

## Khác với OpenDisplay (cố ý)

- **Có ghép cặp.** OpenDisplay không có TLS/auth (tin mạng nội bộ). App này chở thông tin công việc, nên LAN cần ghép cặp bằng mã PIN/QR và mã hoá trước khi phát hành; USB có thể bỏ qua.
- **Không có kênh UDP, không có demux video/JSON:** không có video nên không có head-of-line blocking cần tránh. Mỗi message có `type`.
- **Message lệnh thay vì `touch`:** điện thoại gửi sự kiện cấp ứng dụng (`taskDone`, `pause`, `selectMode`), không gửi toạ độ.

## Thứ tự làm

1. Crate `core`: state timer + protocol (encode/decode, framing) có test.
2. Transport LAN (Bonjour + TCP) giữa Mac host và một client.
3. Binding UniFFI cho Swift (app macOS + iOS), rồi Kotlin.
4. Thêm USB iOS (usbmuxd), rồi USB Android, rồi ghép cặp/mã hoá.

---

# Thiết kế chi tiết (ĐỀ XUẤT, chưa duyệt)

Mọi thứ dưới đây là đề xuất thiết kế, không phải thông tin đã tra cứu. Phần nào chưa chắc nằm ở mục "Câu hỏi mở".

## Vai trò và ranh giới

- **Host = Mac:** giữ toàn bộ state, nói chuyện với ADO, chạy timer. **Điện thoại là client thuần hiển thị**, không giữ PAT, không gọi ADO.
- **Nguồn sự thật duy nhất là Mac.** Điện thoại chỉ gửi lệnh; state đổi khi Mac xác nhận.
- **Một điện thoại một phiên** ở bản đầu. Protocol không cấm nhiều client, nhưng chưa làm.

## Cấu trúc Rust workspace

- `core` — model (`WorkItem`, state timer), kiểu message, framing codec. Không I/O (sans-io) nên test được bằng byte thuần.
- `session` — logic host/client trên một luồng byte bất kỳ (`AsyncRead + AsyncWrite`): handshake, keepalive, resync, reconnect.
- `transport-lan`, `transport-usb-ios`, `transport-usb-android` — mỗi crate chỉ làm một việc: phát hiện thiết bị và trả về luồng byte.
- `ffi` — UniFFI, phơi `session` + `core` cho Swift/Kotlin/C#.
- **Phụ thuộc một chiều:** `ffi` → `session` → `core`; `transport-*` → `session`. `core` không biết transport.

## Mô hình timer

- **Mac giữ mốc tuyệt đối**, không gửi từng giây: Pomodoro có `endsAt` (ms, đồng hồ Mac); Timer có `startedAt`; khi pause thì giữ `remainingMs`/`elapsedMs`.
- **Điện thoại tự đếm** bằng `endsAt − (now + offset)`, trong đó `offset = hostNow − phoneNow` lấy từ `snapshot` và `pong`. Sai số cỡ nửa RTT, đủ cho hiển thị theo giây.
- **Mất kết nối:** điện thoại tiếp tục đếm theo mốc cuối, đánh dấu "mất kết nối" (làm mờ). Mac kết thúc pomodoro khi hết giờ dù điện thoại offline.

## Schema message (JSON, trường `type`)

- **Điện thoại → Mac:**
  - `hello` {`pv`, `id`, `name`, `panel` {`w`, `h`, `scale`}, `features`[]}
  - `ping` {`t`}
  - `sync` {} — xin snapshot đầy đủ
  - `cmd` {`id`, `action`, ...} với `action` ∈ `selectMode` {`mode`}, `startFocus`, `stopFocus`, `pause`, `resume`, `selectTask` {`taskId`}, `taskDone` {`taskId`}
  - `closing`
- **Mac → điện thoại:**
  - `welcome` {`pv`, `min`, `hostId`, `name`}
  - `pong` {`t`, `mt`}
  - `snapshot` {`rev`, `hostNow`, `state`}
  - `ack` {`cmdId`, `ok`, `error`?}
  - `updateRequired` {`message`}
- **`state`:** `tasks`[] (`id`, `title`, `type`, `state`, `priority`, `completedWork`, `parentId`), `selected`[], `currentId`, `done`[], `mode`, `phase`, `isRunning`, `endsAt`/`startedAt`/`remainingMs`, `round`, `syncedAt`, `error`?.
- **`rev`:** số tăng dần, mỗi thay đổi state +1. Điện thoại bỏ snapshot có `rev` cũ hơn bản đang giữ.
- **Bản đầu chỉ có `snapshot`, không có `delta`.** State của một sprint chỉ vài KB; thêm `delta` khi đo thấy băng thông hoặc pin là vấn đề (comment `ponytail:` ở chỗ phát snapshot).
- **Lệnh idempotent theo `id`:** gửi lại cùng `id` sau reconnect thì Mac không áp dụng hai lần.

## Flow: kết nối thường (đã ghép cặp)

```
Điện thoại                            Mac
  | mở listener, quảng bá (LAN)         |
  |<------------- phát hiện / dial -----|
  |---- hello {pv,id,panel,features} -->|
  |<---- welcome {pv,min,hostId} -------|
  |<---- snapshot {rev,hostNow,state} --|   // luôn gửi đầy đủ khi (re)connect
  | (hiển thị, tự đếm timer)            |
  |---- cmd {id,taskDone,taskId} ------>|
  |<---- ack {cmdId,ok} ----------------|
  |<---- snapshot {rev+1,...} ----------|
  |---- ping {t} (mỗi 2s) ------------->|
  |<---- pong {t,mt} -------------------|
```

- **Hello đổi** (xoay màn hình, resize) → điện thoại gửi lại `hello`.
- **Điện thoại quay lại từ nền** → gửi `sync`.
- **`pv < min`** → Mac gửi `updateRequired`, điện thoại hiện thông báo cập nhật.

## Flow: mất kết nối

- **Phát hiện:** im lặng quá 5s ở một trong hai phía thì đóng luồng.
- **Điện thoại:** giữ giao diện cuối, mờ đi, timer vẫn đếm theo mốc cuối; không thử dial (điện thoại là listener).
- **Mac:** thử lại sau ~1s, timeout 5s mỗi lần; sau 10s không được thì báo "mất kết nối" và dừng thử dày (vẫn quét theo Bonjour/USB).
- **Kết nối lại:** chạy lại từ `hello`; lệnh chưa có `ack` được gửi lại cùng `id`.

## Flow: ghép cặp (LAN)

- **USB:** bỏ qua ghép cặp, tin cáp vật lý.
- **LAN, lần đầu:**
  1. Điện thoại hiện QR gồm `id`, địa chỉ, vân tay chứng chỉ TLS tự ký của điện thoại, và token dùng một lần.
  2. Mac quét QR (hoặc nhập mã PIN rút gọn từ token), kết nối TLS và kiểm tra vân tay.
  3. Mac gửi token cùng vân tay chứng chỉ của Mac; điện thoại lưu vân tay Mac và huỷ token.
- **Các lần sau:** hai bên ghim vân tay của nhau (mutual pinning); không hiện QR nữa.
- **Thu hồi:** xoá thiết bị ở Settings của Mac và ở điện thoại.
- **Mã hoá chỉ áp dụng cho LAN;** USB để luồng thuần.

## Flow từng transport

- **LAN:** điện thoại quảng bá Bonjour `_focusdesk._tcp` (TXT: `id`, `pv`) trên cổng listener; Mac browse, lọc theo `id` đã ghép, dial.
- **USB iOS:** Mac lắng nghe sự kiện attach/detach của usbmuxd; khi thấy iPhone đã ghép thì mở kết nối tới cổng listener trên iPhone, nhận về một `TcpStream`. App iOS phải ở foreground và giữ màn sáng.
- **USB Android (mặc định `adb forward`):** Mac theo dõi `adb track-devices`; khi có thiết bị thì chạy `adb -s <serial> forward tcp:<local> tcp:<port>` rồi dial `127.0.0.1:<local>`. AOA là phương án thay thế nếu không muốn yêu cầu bật USB debugging.
- **Ưu tiên khi nhiều đường:** USB trước LAN; khi cáp rút thì tự quay về LAN nếu đã ghép.

## Câu hỏi mở

- **Mã hoá:** TLS tự ký (`rustls`) với ghim vân tay, hay Noise protocol? Cần chốt trước khi phát hành LAN.
- **AOA hay `adb forward`** cho Android: chốt sau khi thử thực tế trên thiết bị.
- **Phạm vi `features`:** dùng để bật tính năng mới trên điện thoại mà không tăng `pv`; chưa định nghĩa danh sách.
- **Điện thoại offline lâu:** có cần queue lệnh phía điện thoại không (hiện: không, chỉ gửi lệnh khi đang kết nối).
- **Nhiều điện thoại một lúc:** protocol cho phép, chưa thiết kế UI/xung đột lệnh.

---

# Vì sao loại KMP

Đối chiếu với tài liệu Kotlin (đọc ngày 2026-12-07):

- **Không có đường WinUI/.NET.** Tổng quan KMP và trang C interop không nhắc tới .NET, C# hay WinUI. UI Windows của KMP là Compose Multiplatform trên JVM, không phải WinUI.
- **Windows native yếu:** target `mingwX64` ở Tier 3, tức không đảm bảo kiểm thử trên CI, không cam kết tương thích giữa các bản, và không được phát triển tích cực.
- **Muốn WinUI với lõi KMP thì phải tự bọc:** build `sharedLib` từ Kotlin/Native (có cho mọi target) rồi gọi bằng P/Invoke từ C#. Tài liệu không nói về header C hay file `.dll`; cinterop chỉ mô tả chiều Kotlin gọi C (Beta), không phải chiều ngược lại.
- **Điểm mạnh của KMP nằm ngoài nhu cầu:** Apple (Tier 1) + Android rất tốt, nhưng Rust + UniFFI cũng phủ hai nền tảng này.
- **Điều kiện đổi ý:** nếu bỏ hẳn WinUI thì KMP nhẹ hơn (không cần toolchain Rust). Quyết định này đảo ngược được nếu kế hoạch Windows bị huỷ trước khi bắt đầu viết `session`.

---

# Rust dùng ở khâu nào, native UI dùng cho gì

## Rust (lõi dùng chung)

Luồng dữ liệu: `ADO → Rust core → session/transport → điện thoại`, và lệnh đi ngược lại.

- **Gọi ADO:** HTTP, WIQL, batch, patch `Completed Work`/`State`, retry lỗi tạm thời, nhật ký có ngữ cảnh.
- **Model và logic nghiệp vụ:** `WorkItem`, nhóm PBI → Task, sắp xếp, trạng thái `isActive`.
- **State machine focus:** Pomodoro/Timer, phase, round, mốc `endsAt`, danh sách đã xong.
- **Hàng đợi offline:** ghi `Completed Work`/`State` khi mất mạng, gửi lại sau.
- **Protocol:** framing, message, version, `hello`/`welcome`, keepalive, resync, reconnect.
- **Transport:** LAN (Bonjour + TCP), usbmuxd (iOS), `adb forward`/AOA (Android).
- **Ghép cặp và mã hoá LAN:** ghim vân tay, TLS.
- **Giao tiếp với native qua UniFFI:** native gọi vào Rust để gửi lệnh (chọn task, pause, xong); Rust gọi ngược native bằng callback khi state đổi hoặc kết nối đổi.

## Native (không đưa vào Rust)

- **UI và animation.**
- **Lưu bí mật:** PAT trong Keychain/Credential Manager. Rust nhận giá trị qua tham số hoặc callback, không tự lưu.
- **Cửa sổ, menu, quyền hệ điều hành** (Local Network, notification), giữ màn sáng khi focus, vòng đời app (foreground/background).
- **Cache nhẹ cục bộ** nếu Rust không cần đọc lại.

## Native UI theo nền tảng

| Nền tảng | UI | Vai trò | Dùng để |
|---|---|---|---|
| macOS | SwiftUI (Liquid Glass) | **Host** | Danh sách task, chọn mode, Settings (ADO, PAT), quản lý và ghép cặp thiết bị, hiển thị trạng thái kết nối |
| iPhone | SwiftUI | **Client** (màn phụ) | Hiển thị focus, nhận chạm: xong task, pause |
| iPad | SwiftUI (layout tablet) | **Client** | Như iPhone, thêm chỗ cho danh sách task cạnh đồng hồ |
| Android điện thoại/tablet | Jetpack Compose | **Client** | Như iPhone/iPad |
| Windows | WinUI 3 (C#) | **Host** (làm sau) | Cùng vai trò như macOS; vì ADO và state đều ở lõi Rust nên Windows chạy được độc lập |

- **Host** giữ state và nói chuyện với ADO. **Client** chỉ hiển thị và gửi lệnh (xem "Vai trò và ranh giới").
- Mac vẫn là host duy nhất trong bản đầu; Windows host chỉ bắt đầu khi macOS + iOS/Android chạy ổn.

## UI khi "mirror" lên điện thoại

- **Không phải video.** Điện thoại không nhận hình ảnh màn hình Mac. Nó nhận `state` và tự vẽ bằng UI native, nên chữ sắc nét và phản hồi chạm ngay.
- **Màn Focus (mặc định):**
  - Nền đen AMOLED, đồng hồ cỡ lớn, phase hiện tại (focus/nghỉ), cây task đang focus, task hiện tại nổi bật.
  - Thao tác chạm: xong task, chọn task khác, pause/resume.
  - Mất kết nối: giữ hiển thị cuối, làm mờ, timer vẫn đếm theo mốc cuối.
- **Thích ứng kích thước:** điện thoại dọc/ngang dùng một cột; tablet cho danh sách task và đồng hồ đặt cạnh nhau (chọn theo size class, không cần protocol mới).
- **Tính năng mới sau này** = thêm màn native mới trên client, bật bằng `features` trong `hello`.
- **Mirror video thật** (kéo cửa sổ sang điện thoại) nằm ngoài phạm vi: dùng OpenDisplay chạy riêng, hai app không phụ thuộc nhau.

---

# Phiên bản hệ điều hành hỗ trợ

**Đã chốt (2026-12-07):** macOS 26.0, iOS 18.0, Android `minSdk` 31. Đổi con số nào thì sửa tại đây.

Máy thật dùng làm màn phụ: **iPhone 11 chạy iOS 18**, **Pixel 6a chạy Android 15** (API 35).

- **macOS (host):** giữ `.macOS("26.0")` như hiện tại; host chỉ chạy trên máy của chủ dự án nên không cần nhánh dự phòng.
- **iOS (client):** deployment target **18.0**. API Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`, `.glassProminent`) gói trong `if #available(iOS 26, *)`, nhánh else dùng `.ultraThinMaterial`/style thường. Máy iOS 18 chạy nhánh else; nhánh `#available` chỉ có tác dụng khi lên iOS 26.
- **Android (client):** `minSdk` **31** (Android 12, bản Pixel 6a ra mắt), target/compile theo bản mới nhất ổn định; máy thật chạy API 35. Compose cần tối thiểu API 21, đặt 31 để khỏi viết nhánh tương thích cũ.
- **Chưa xác nhận từ nguồn:** iOS 26 là bản tối thiểu của Liquid Glass (mới là kiến thức nền, cần đối chiếu mục Availability của `glassEffect`); iPhone 11 có lên được iOS 26 hay không.
- **Kích hoạt:** nhánh `#available` chỉ cần khi có target iOS; hiện `Package.swift` chỉ có macOS nên chưa thêm.

---

# Tham khảo

- [peetzweg/opendisplay](https://github.com/peetzweg/opendisplay) — dự án gốc (GPL-3.0). Chỉ học thiết kế, không copy code.
- [OpenDisplay PROTOCOL.md](https://github.com/peetzweg/opendisplay/blob/main/PROTOCOL.md) — wire protocol pv 3: framing, handshake, keepalive, reconnect.
- [rsms/peertalk](https://github.com/rsms/peertalk) và [crate `peertalk`](https://docs.rs/peertalk/latest/peertalk/) — kết nối Mac → iPhone qua usbmuxd (chưa kiểm tra độ chín của crate Rust).
- [chrisballinger/Tether-iOS](https://github.com/chrisballinger/Tether-iOS) — ví dụ dùng usbmuxd; app iOS phải ở foreground.
- [VigaNik/ScreenMirrorApp](https://github.com/VigaNik/ScreenMirrorApp), [VariableThe/telemachus](https://github.com/VariableThe/telemachus), [sciamop/iframe](https://github.com/sciamop/iframe) — các dự án stream màn hình (hướng A, không dùng cho app này).
