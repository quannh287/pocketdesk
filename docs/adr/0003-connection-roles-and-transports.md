# ADR 0003 — Vai trò kết nối và transport

**Trạng thái:** Accepted (phần Android USB: Proposed). **Ngày:** 2026-12-07.

## Bối cảnh

- Cần kết nối host (desktop) với điện thoại qua LAN và USB (có thể qua hub).
- usbmuxd chỉ cho host kết nối **sang** iPhone, không có chiều ngược lại như `adb reverse`.

## Quyết định

- **Điện thoại mở listener, host chủ động kết nối.** Cùng một đường code cho mọi transport (học từ OpenDisplay).
- **Mọi transport trả về một luồng byte hai chiều;** protocol nằm trên luồng đó và không biết transport bên dưới.
- **Một phiên mỗi lần.** Kết nối mới chỉ thay phiên cũ sau khi gửi byte đầu tiên; kết nối im lặng bị bỏ.
- **Ưu tiên:** USB trước LAN; rút cáp thì quay về LAN nếu đã ghép.

## Transport

| Transport | Cách hoạt động |
|---|---|
| LAN | Điện thoại quảng bá Bonjour/mDNS `_pocketdesk._tcp` (TXT: `id`, `pv`); host browse, lọc theo `id` đã ghép, dial TCP, `TCP_NODELAY` |
| USB iOS | Host nghe attach/detach của usbmuxd, kết nối tới cổng listener trên iPhone (PeerTalk/`iproxy`); app iOS phải ở foreground |
| USB Android | `adb track-devices` rồi `adb forward tcp:<local> tcp:<port>`, host dial `127.0.0.1:<local>` |

- **Cáp** phải có đường data; USB 2.0 là đủ; hub không ảnh hưởng giao thức.
- **Bảo mật:** mọi transport chạy TLS với ghim vân tay (ADR 0004).

## Android USB: `adb forward` hay AOA

- **Mặc định `adb forward`:** đơn giản, cần bật USB debugging.
- **AOA (Android Open Accessory, bulk endpoints):** OpenDisplay dùng; không cần debugging nhưng phức tạp hơn.
- Chọn sau khi thử trên Pixel 6a; trạng thái Proposed.

## Hệ quả

- Điện thoại ở nền không nhận được kết nối (iOS yêu cầu foreground): app client giữ màn sáng khi đang mirror.
- Host phải quét liên tục nhiều nguồn (Bonjour, usbmuxd, adb); mỗi nguồn là một crate `transport-*` riêng.

## Chưa kiểm chứng

- Độ chín của crate `peertalk` (Rust); có thể cần gọi `usbmuxd` trực tiếp hoặc bọc `iproxy`.
- Hành vi giữ listener khi app Android/iOS chuyển nền.
