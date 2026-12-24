# ADR 0039 — Quét, chọn và ghi Jira trên cùng một trang

**Trạng thái:** Accepted. **Ngày:** 2026-12-24. Sửa phần giao diện của [ADR 0024](0024-jira-to-ado-ingest.md), [ADR 0027](0027-jira-sync-depth.md) và [ADR 0035](0035-jira-live-run.md).

## Bối cảnh

- **Hai đường cho một việc:** trang Jira quét được nhưng không chọn được từng issue; sheet "Nhập từ Jira" chọn được nhưng phải quét lại từ đầu.
- **Việc cần làm bị chìm:** một lần quét thật có 26 dòng thì 20 dòng là issue đã Done trên ADO, và không dòng nào cho biết trường nào sẽ đổi.
- **Lỗi bị khuất:** comment không đồng bộ được chỉ hiện khi mở từng ticket.

## Quyết định

- **Trang Jira là nơi duy nhất để nhập.** Lần quét mới nhất có ô chọn từng issue; ghi sau khi xác nhận. Nút "Nhập từ Jira" ở Danh sách mở trang này và quét luôn. Bỏ sheet.
- **Chỉ lần quét mới nhất ghi được.** Lần cũ mở từ menu lịch sử, chỉ để xem.
- **Một thẻ trạng thái với một nút chính** thay bốn ô số và các dòng thông báo.
- **Mỗi dòng ghi thay đổi đáng chú ý nhất;** cột chi tiết có đủ trường, ghi chú và lời gọi HTTP. Issue đã Done gom vào mục đóng sẵn.
- **Chữ trên màn hình là "Quét" và "Ghi lên ADO".** Tên `dryRun`, `sync` trong lõi, file lưu và lệnh của agent giữ nguyên.

## Phương án đã loại

- **Giữ cột lịch sử bên trái:** chiếm 260 pt cho thứ ít khi mở lại.
- **Tự ẩn cột chi tiết khi không có gì để xem:** cột của SwiftUI không ẩn/hiện ổn định khi lần chạy bắt đầu và kết thúc sát nhau.

## Hệ quả

- `jira_preview` và `jira_preview_progress` không còn được UI Mac gọi; agent vẫn dùng `jira.preview`.
- Bỏ chọn issue cha sẽ được tạo thì issue con báo "Chưa gắn được cha"; lõi vẫn ghi issue con.
