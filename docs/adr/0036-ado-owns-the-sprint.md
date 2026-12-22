# ADR 0036 — Nhập Jira giữ nguyên sprint đang đặt trên ADO

**Trạng thái:** Accepted. **Ngày:** 2026-12-22. Sửa phần "Sprint theo Jira" của [ADR 0028](0028-jira-import-parity.md).

## Bối cảnh

- Sprint trên ADO được xếp tay khi lập kế hoạch tuần; lần cập nhật từ Jira kéo item đi chỗ khác và làm mất chỗ đã xếp.
- `jira-ado` chạy với `keepIteration` bật, và PocketDesk tiếp quản chính các item đó.

## Quyết định

- **Cập nhật không bao giờ ghi Iteration.** Jira xếp khác thì bản xem trước hiện ghi chú `keptAdo`, không đăng comment lên ADO.
- **Tạo mới vẫn đặt sprint theo Jira** như ADR 0028.
- **Title theo dạng `KEY - id - tóm tắt`** của `jira-ado`, để item cũ không bị đổi tên hàng loạt.

## Phương án đã loại

- **Tuỳ chọn bật/tắt:** chưa ai cần chiều ngược lại.

## Hệ quả

- Issue chuyển sprint trên Jira thì phải chuyển tay trên ADO. Item nằm ngoài sprint hiện tại không hiện trong Focus.
