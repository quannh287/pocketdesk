# Kiến trúc

## Phạm vi sản phẩm

App quản trị trên desktop (token, keystore, tasks, syncing, ...), với điện thoại vừa mirror UI vừa điều khiển lại máy host. Mỗi tính năng là một **module**:

| Module | Việc | Trạng thái |
|---|---|---|
| `focus` | Task ADO + Pomodoro/Timer | Đang có bản Swift (macOS) |
| `vault` | Token, keystore; che giá trị, `reveal` có phê duyệt | Thiết kế |
| `sync` | Đồng bộ dữ liệu | Task giữa các Mac nằm trong `host/icloud.rs` ([ADR 0038](adr/0038-icloud-drive-handoff.md)); phần còn lại chưa thiết kế |
| `control` | Điều khiển host từ xa: âm lượng, media, các điều khiển cơ bản, agent | Thiết kế |

## Vai trò

- **Host** (macOS, Windows, Linux): giữ state, bí mật, gọi dịch vụ ngoài (ADO, ...), chạy logic; là nguồn sự thật và là bên có quyền từ chối.
- **Client** (iPhone, Android): với nguồn Mac là thin client, nhận `snapshot` và tự vẽ UI native, gửi lệnh về host (ADR 0002). Với nguồn Điện thoại, chạy module Focus ngay trên máy bằng `LocalEngine` (ADR 0009). Không giữ bí mật, không gọi dịch vụ ngoài. Đồng thời là **bộ điều khiển từ xa** của host (module `control`).
- **Agent:** điều khiển host qua MCP (ADR 0006, 0033).
- **Principal:** mọi lệnh tới host mang một trong `local-user`, `device:<id>`, `agent:<khoá client>`.

## Các lớp

```
UI native (SwiftUI | WinUI | GTK | Compose)        MCP server (stdio)       điện thoại (qua session)
        \                                                  |                       /
         +------------------  adapter  --------------------+----------------------+
                                       |
                              app: Command bus + uỷ quyền + kiểm toán
                                       |
                         module: focus | vault | sync | control | ...  <- sans-io
                                       |
                 hạ tầng: ado | SecretStore (native) | session + transport-*
```

- **`app`:** nhận `Command {module, action, args}` cùng `Principal`, kiểm quyền, ghi kiểm toán, gọi module, trả kết quả và phát sự kiện đổi state.
- **Module** (`focus`, `vault`): logic thuần (sans-io), test bằng dữ liệu thuần; sinh `state` cho client.
- **Hạ tầng:** mọi I/O (HTTP tới ADO, kho bí mật của hệ điều hành, mạng) ở đây, tiêm vào module qua trait.

## Cấu trúc repo (đề xuất)

```
core/                        Cargo workspace (lõi Rust dùng chung)
  crates/
    protocol/                kiểu message, framing, phiên bản (sans-io)
    app/                     Command bus, Principal, quyền, kiểm toán
    focus/                   task ADO (model, nhóm/sắp xếp), state machine Pomodoro/Timer
    vault/                   mô hình bí mật, che giá trị, chính sách reveal
    control/                 lệnh và state điều khiển host (âm lượng, media, ...), phân tầng rủi ro
    sync/                    (phạm vi chưa chốt)
    ado/                     ADO client (WIQL, đọc theo lô, JSON patch, retry); transport tiêm qua trait `Http`
    session/                 TLS hai chiều, ghép cặp, handshake, keepalive, resync, reconnect
    transport-lan/           Bonjour + TCP
    transport-usb-ios/       usbmuxd
    transport-usb-android/   adb forward (AOA nếu cần)
    mcp/                     MCP server qua stdio
    cli/                     binary `deskctl`: `mcp`, đọc và ra lệnh bằng tay, cài vào agent
    client/                  engine phía điện thoại: listener, ghép cặp, phiên, bản sao state, gửi lại lệnh
    host/                    engine phía Mac: định danh, thiết bị đã ghép, App + Focus, giám sát kết nối
    ffi/                     BoltFFI cho Kotlin (`host-ffi` cho Swift); `LocalEngine` (App + Focus chạy trên điện thoại); `today_view`/`plan_day` là hàm thuần dựng Hôm nay và Tuần (ADR 0032); lỗi qua FFI là mã, UI tự dịch (ADR 0025, 0026)
apps/
  macos/  windows/  linux/   host
  ios/    android/           client
scripts/                     build XCFramework, AAR, DLL; sinh binding
docs/
```

- **Thư mục gốc là `core/`;** không đặt tên crate `core` vì trùng crate chuẩn `core::` của Rust.
- **Phụ thuộc một chiều:** `apps/*` → binding của `ffi` → `app` → `session` → `protocol`. Trait `Module` nằm ở `app`; module (`focus`, `vault`, `control`) phụ thuộc `app` để cài trait và được host đăng ký vào `App` lúc khởi tạo. Module không phụ thuộc `session`, `transport-*`, `ffi`, `mcp`, `cli` (có test kiểm trong `crates/app/tests/app.rs`). `ado` và `transport-*` là hạ tầng.
- **Android:** `apps/android/core-ffi` là module thư viện chứa `libpocketdesk_ffi.so` (`jniLibs/`, gitignore) và binding Kotlin `dev.pocketdesk.ffi` (BoltFFI, gọi qua JNI) do `scripts/android-core.sh` sinh; `app` phụ thuộc `:core-ffi`, nên UI không biết lõi được dựng thế nào.
- **Linux** gọi thẳng các crate Rust, không qua FFI.
- **Dựng dần (YAGNI):** bắt đầu `protocol`, `app`, `focus`, `ffi`; còn lại thêm khi tới bước tương ứng ([roadmap](roadmap.md)).

## Rust và native: ranh giới

- **Rust:** protocol, session, TLS, ghép cặp, transport, state machine, logic module, ADO client, Command bus, uỷ quyền, kiểm toán, MCP.
- **Native (UI):** hiển thị, animation, cửa sổ, menu, quyền hệ điều hành, hộp xác nhận, giữ màn sáng, vòng đời app.
- **Native (dịch vụ) qua callback trait của BoltFFI:** `SecretStore` (Keychain, Credential Manager, Secret Service), `ApprovalPrompt` (hộp xác nhận), `SystemControl` (âm lượng, media, khoá màn hình, ... theo API từng hệ điều hành), thông báo. Rust gọi các trait này, không tự lưu bí mật và không tự gọi API hệ thống.
- **Rust gọi ngược native bằng callback** khi state đổi hoặc kết nối đổi; native gọi vào Rust để gửi lệnh.
- **Async qua FFI:** BoltFFI không có executor, Swift/Kotlin poll future; mỗi crate FFI giữ một runtime tokio multi-thread và vào nó mỗi lần poll (`on_rt`, [ADR 0026](adr/0026-boltffi-replaces-uniffi.md)).

## UI theo nền tảng

| Nền tảng | UI | Vai trò | Dùng để |
|---|---|---|---|
| macOS | SwiftUI (Liquid Glass) | Host | Một cửa sổ có sidebar ba mục ([ADR 0043](adr/0043-three-item-sidebar.md)): Hôm nay (kèm Tuần, Danh sách), Nguồn (kèm Jira), Cài đặt (kèm Dự án & thói quen, Thống kê, Âm thanh, Thiết bị, Hoạt động); Focus là cửa sổ rời ([ADR 0011](adr/0011-macos-admin-window.md)) |
| Windows | WinUI 3 + C# | Host | Như macOS (làm sau) |
| Linux | GTK4 + libadwaita (Rust) | Host | Như macOS (làm sau) |
| iPhone / iPad | SwiftUI | Client | Màn mirror: focus, bí mật đã che; nhận chạm |
| Android | Jetpack Compose | Client | Như iPhone |

## UI trên điện thoại khi mirror

- **Không phải video:** điện thoại nhận `state` và tự vẽ bằng UI native.
- **Màn Focus:** nền AMOLED đen, đồng hồ lớn, phase, cây task (hoặc thói quen) đang focus; chạm để xong, chọn task, pause/resume. Mất kết nối thì giữ hiển thị cuối, làm mờ, timer vẫn đếm theo mốc cuối.
- **Màn bí mật (module `vault`):** danh sách đã che; xem giá trị thật là lệnh `reveal` cần host xác nhận, hết hạn ngắn.
- **Màn điều khiển (module `control`):** âm lượng, tắt tiếng, media, và các điều khiển cơ bản khác; lệnh nguy hiểm (khoá, ngủ) cần quyền riêng và xác nhận trên host ([ADR 0004](adr/0004-security-pairing-and-secrets.md)).
- **Thích ứng kích thước** theo size class (tablet đặt danh sách cạnh đồng hồ), không cần protocol mới.
- **Tính năng mới** = module mới ở host + màn native mới ở client, bật bằng `features` trong `hello`.

## Mô hình timer (module `focus`)

- **Host giữ mốc tuyệt đối:** Pomodoro có `endsAt` (ms, đồng hồ host); Timer có `startedAt`; pause giữ `remainingMs`/`elapsedMs`. Không gửi từng giây.
- **Client tự đếm** bằng `endsAt − (now + offset)`, với `offset = hostNow − phoneNow` lấy từ `snapshot` và `pong`; sai số cỡ nửa RTT, đủ cho hiển thị theo giây.
- **Mất kết nối:** client tiếp tục đếm theo mốc cuối và làm mờ; host kết thúc pomodoro khi hết giờ dù client offline.

## Code hiện có

- **Swift package ở `apps/macos`** (app macOS; target `SoundKit` là mixer Âm thanh + ghim cửa sổ gộp từ SoundBar, Swift 5 mode, chỉ macOS — [ADR 0022](adr/0022-soundbar-merged.md)); `apps/ios` build UI điện thoại từ cùng nguồn `Sources/FocusDesk`. App Mac đọc snapshot `focus` từ `HostEngine` (`Host/HostModel.swift`); `FocusState.swift` là model snapshot dùng chung với iOS. Module `sound` của lõi chỉ chuyển lệnh client sang `Mixer`/`Ticker` của Mac qua `HostEvent::SoundCommand` và giữ gương do Mac `report` ([ADR 0029](adr/0029-sound-module-in-core.md)).
- **ADO** ([ADR 0021](adr/0021-ado-sync-with-a-pat.md)): `ado` dựng request, `host/src/ado_sync.rs` điều phối **ngoài command bus** — đọc, nhả khoá `App`, gọi HTTP trong `spawn_blocking`, khoá lại chỉ để `dispatch`. `host/src/ado_http.rs` là nơi duy nhất mở socket ra Internet, sau feature `ado` (Android build `--no-default-features`).
- **Phiên bản tối thiểu:** xem [ADR 0005](adr/0005-minimum-os-versions.md).
