# ADR 0008 — Todo list cục bộ thay cho đồng bộ ADO (tạm thời)

**Trạng thái:** Superseded bởi [ADR 0021](0021-ado-sync-with-a-pat.md) (2026-12-10); mở rộng bởi [ADR 0009](0009-phone-standalone-sources.md) (todo cục bộ cả trên điện thoại). **Ngày:** 2026-12-07.

## Quyết định

- **Bỏ bước `ado` (client Azure DevOps) lúc này:** việc giao tiếp với điện thoại quan trọng hơn.
- **Task do người dùng tự tạo** (todo list) trong module Focus, lưu cục bộ trên host (file JSON nguyên tử); id cục bộ tăng dần.
- **Giữ chỗ cắm lại ADO:** `FocusModule::apply(items)` thay danh sách task và nâng `nextId` qua id lớn nhất, nên id ADO không đụng id cục bộ.
- **Swift package cũ giữ nguyên,** vẫn có ADO sync riêng; bản Rust là bản chuẩn cho client mới.

## Hệ quả

- `deleteTask` là tầng cao (xác nhận trên host), các lệnh todo còn lại tầng thấp.
- Chưa có đường đồng bộ hai chiều giữa todo cục bộ và ADO; thiết kế khi quay lại.
