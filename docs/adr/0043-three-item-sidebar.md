# ADR 0043 — Sidebar Mac còn ba mục

**Trạng thái:** Accepted, điều chỉnh [ADR 0011](0011-macos-admin-window.md). **Ngày:** 2026-12-29.

## Quyết định

- **Sidebar chỉ có Hôm nay, Nguồn, Cài đặt.** Số task đang mở nằm ở mục Hôm nay.
- **Hôm nay** có nút chuyển Hôm nay / Tuần / Danh sách ở đầu trang; **Nguồn** có nút chuyển Nguồn / Jira khi đã nối Jira.
- **Cài đặt › Trang khác** dẫn tới Dự án & thói quen, Thống kê, Âm thanh, Thiết bị, Hoạt động. Các trang này có nút quay lại, sidebar vẫn chọn Cài đặt.
- **Chân sidebar** chỉ hiện trạng thái điện thoại khi đã ghép ít nhất một máy.
- **`Page.home` là nơi duy nhất nói một trang nằm sau mục nào.** Thêm trang mới thì phải chọn mục cho nó, không thêm mục sidebar.
- **Không xoá gì:** tính năng, dữ liệu, mặc định và tên trang (`FOCUS_PAGE`, lệnh `open` của agent) giữ nguyên.

## Lý do

- 11 mục ngang hàng che mất việc chính là danh sách việc hôm nay.
- Ẩn trước, xoá sau: chưa đủ số liệu để biết trang nào bỏ được.

## Hệ quả

- Năm trang trong Cài đặt xa thêm một lần bấm; âm thanh vẫn chỉnh nhanh được ở cửa sổ Focus.
- Trang nào vẫn được mở nhiều thì đưa lại ra sidebar; trang không ai mở thì xét bỏ bằng một ADR khác.
