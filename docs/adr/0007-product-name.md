# ADR 0007 — Tên sản phẩm: Pocketdesk

**Trạng thái:** Accepted. **Ngày:** 2026-12-07.

## Quyết định

- **Tên:** Pocketdesk, vì sản phẩm đã vượt khỏi ADO: có `vault`, `control` và agent. Điện thoại là "túi", host là "desk".
- **Module đầu tiên** đổi tên thành Focus (trước là ADO Focus Desk).
- **Đã đổi:** tên crate `pocketdesk-*`, dịch vụ Bonjour `_pocketdesk._tcp`, tên TLS.
- **Giữ nguyên:** Swift package `FocusDesk` và thư mục repo `ado-focus-desk`. Package chuyển sang `apps/macos` ở bước 5 của roadmap.

## Chưa kiểm tra

- Trùng tên trên App Store, GitHub và trademark.
