# ADR 0035 — Lần nhập Jira hiện từng issue khi đang chạy, Dry Run chỉ quét một lần

**Trạng thái:** Accepted. **Ngày:** 2026-12-22. Sửa phần Dry Run, tiến độ và Item History của [ADR 0027](0027-jira-sync-depth.md) và [ADR 0028](0028-jira-import-parity.md).

## Bối cảnh

- **Chờ mà không biết gì:** trên org thật một Dry Run ghi nhận 148 giây, và trước đó còn một lượt preview quét y hệt không được ghi. Tiến độ chỉ đếm lúc ghi, nên thanh đứng ở 0 suốt lúc so với ADO; nút Dừng cũng không có tác dụng ở đoạn đó.
- **Rời trang là mất dấu:** trạng thái đang chạy nằm trong view.
- **Preview hỏng thì không có dòng lịch sử,** vì run chỉ được tạo sau preview.
- **Lịch sử work item bắt gõ ID** dù app đã biết các item đó.

## Quyết định

- **`jira_dry_run`:** một lượt quét, lấy mọi dòng preview sẽ đưa ra (kể cả dòng giữ nguyên). Quét hỏng hay không có gì để ghi vẫn thành một run.
- **`jira_progress` trả cả lần chạy:** loại, lúc bắt đầu, bước (`connecting`, `comparing`, `writing`), đếm trong bước, issue đang xử lý, số đã khớp, và từng issue khác ADO. Core giữ trạng thái; trang Jira chỉ đọc lại, nên thấy cả run do sheet nhập hay agent bắt đầu.
- **`jira_preview_progress` tách riêng** để preview không khoá một lần chạy.
- **Dừng có hiệu lực ngay lúc so.** Dry Run bị dừng vẫn báo phần đã so; lần ghi thật bị dừng lúc so thì không ghi gì.
- **`Run.matched`:** số issue đã khớp nên không liệt kê; run cũ đọc ra 0.
- **Lịch sử work item chọn từ danh sách:** item trong các run đã giữ, rồi task ADO của sprint; ô tìm nhận tên, mã Jira hoặc ID. Mỗi ticket trong run có nút mở thẳng.

## Phương án đã loại

- **Đẩy tiến độ bằng event qua FFI:** đọc lại 300 ms một lần là đủ, không thêm kênh.
- **Ghi run đang chạy xuống đĩa:** app tắt giữa chừng vẫn mất bản ghi của lần đó; quét lại không hại gì (ADR 0024).

## Hệ quả

- Mỗi issue vẫn tốn ít nhất một lời gọi ADO, chạy tuần tự. Gộp WIQL theo lô là cách rút thời gian tiếp theo.
