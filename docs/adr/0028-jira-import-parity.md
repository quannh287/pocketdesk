# ADR 0028 — Nhập Jira cho đủ: ngữ nghĩa ghi, bảo vệ item đã xong, UI báo lỗi thật

**Trạng thái:** Proposed — chuyển Accepted sau khi chạy được trên org thật và xem được các màn mới (xem Chưa kiểm chứng). **Ngày:** 2026-12-19. Nối tiếp [ADR 0024](0024-jira-to-ado-ingest.md) và [ADR 0027](0027-jira-sync-depth.md); sửa phần "Mang sang" và "Bỏ" của 0024.

## Bối cảnh

- Bản port đầu có khung (preview, apply, run history) nhưng thiếu phần ngữ nghĩa mà `jira-ado` đã làm đúng: ghi đè item đã Done, status chưa map thành "New", description phẳng thành text, không có ngày/ước lượng, không gắn cha, không kiểm path trước khi ghi.
- UI nuốt lỗi bằng `try?`, nên preview hỏng hiện như "không có gì để nhập"; lỗi ADO bị gọi là lỗi Jira; Retry trên Dry Run ghi thật.

## Quyết định

- **Item đã xong trên ADO thì không ghi.** State `Done`/`Closed`/`Removed` + Jira có thay đổi ⇒ dòng `held`: hiện trong preview kèm ghi chú, không chọn được, apply bỏ qua (outcome `Skipped`).
- **Status chưa map ⇒ giữ nguyên state ADO** (ghi chú `unmappedStatus`), không đoán "New". Mặc định theo process Scrum của `jira-ado` (PBI, To Do/New, Verify Test, Done); không còn default theo Agile.
- **Type:** map theo `Rules`, không có thì Sub-task → `Task`, còn lại → `Product Backlog Item`. Item đã có thì dùng type đang có trên ADO.
- **Priority chỉ ghi lúc tạo.** Cập nhật priority thuộc ADR 0023; diff ở đây từng giành ghi với nó.
- **Description:** ADF → HTML (`pocketdesk_jira::adf`), cập nhật khi khác sau khi chuẩn hoá `<br>`/khoảng trắng. Media bỏ qua.
- **Ngày và ước lượng:** `created` → StartDate; `duedate` → TargetDate (không phải Task); Task nhận Original Estimate, Remaining, Completed. Giá trị đã có trên ADO của TargetDate/Original/Completed được giữ và chỉ báo chênh lệch (`keptAdo`); Jira chỉ điền chỗ trống.
- **Giữ Done cho Task:** đóng Task cần Completed Work — lấy time spent, không có thì Original Estimate (ghi chú `completedFromEstimate`), không có nữa thì giữ state (`doneHeld`).
- **Sprint theo Jira:** field Sprint (`gh-sprint`) có sprint `active` ⇒ iteration tuần này theo anchor; có field mà không active ⇒ backlog; **không có dữ liệu sprint ⇒ để nguyên** (không đẩy về backlog). Item đã xong không trôi về backlog. Dòng rơi ngoài sprint hiện thành ghi chú `outsideSprint` (đóng lời hứa của ADR 0024).
- **Cha/con:** link `Hierarchy-Reverse` khi cha đã có trên ADO; cha tạo cùng lượt được xử lý trước (`parents_first`) rồi con link theo id vừa tạo; cha không có đâu cả ⇒ ghi chú `parentMissing`.
- **Pre-flight:** area path, sprint root và iteration tuần này phải tồn tại (`classificationnodes`); sai ⇒ dừng trước khi ghi gì, run vẫn được lưu với mã `areaMissing`/`iterationMissing`. Cùng kiểm tra đó là nút "Kiểm tra kết nối" ở Cài đặt (kèm `/myself`).
- **State sau khi tạo là một lần ghi thứ hai; nếu nó hỏng thì dòng hỏng**, không âm thầm để item ở "New".
- **Mã lỗi tách Jira và ADO** (`ado*` cạnh `notConfigured/unauthorized/network/http`) để PAT hết hạn không bị gọi là token Jira. Core chỉ gửi mã + ghi chú có tham số; app dịch hết ([ADR 0025](0025-coded-errors-across-ffi.md)). Tên field trong preview là id ổn định (`title`, `state`...), không phải chữ.
- **Retry giữ nguyên dry-run** của run gốc. Có cancel (`jira_cancel`, dừng sau ticket đang chạy, run lưu `cancelled`) và tiến độ (`jira_progress`); chỉ một lượt chạy cùng lúc.
- **Comment:** HTML từ ADF, mở đầu bằng tên tác giả Jira (ADO đăng dưới tên chủ PAT); lỗi đếm thành ghi chú `commentsFailed` thay vì im lặng.
- **Báo cáo nhóm sub-task dưới cha** (`Ticket.parent_key`); cha không có trong lượt chạy thì có dòng tiêu đề riêng.
- **Run log:** request/response cắt ở 4000 ký tự mỗi call.

## Phương án đã loại

- **Watermark/`since` như app cũ:** vẫn quét lại toàn bộ (ADR 0024); không có trạng thái lệch.
- **Đính kèm, nhiều job, scheduler, nhóm user↔email:** vẫn ngoài phạm vi.

## Hệ quả

- FFI đổi: `JiraErrorKind` thêm nhánh, `JiraPreviewRow` có `kind/adoId/notes`, `JiraAction.Held`, `JiraTicket` có `changes/notes/code`, `JiraRun` có `dryRun/cancelled`; thêm `jira_check/progress/cancel/default_rules`.
- `jira-runs.json` cũ vẫn đọc được (field mới có default).
- Mỗi preview tốn thêm: `GET /field`, 3 lần kiểm path, một `GET` đầy đủ mỗi item có sẵn trên ADO, và WIQL cho cha (nhớ lại trong lượt).

## Chưa kiểm chứng

- Mọi thứ trên chạy với transport giả; chưa chạy trên org thật. Định dạng `AssignedTo` vẫn là điểm sống còn của ADR 0024.
- Đã xem trên demo với server giả (`scripts/demo-fake-server.py`, 2026-12-19): trang Jira (run, thẻ thống kê, banner, dòng ticket mở ra với link và bảng field), sheet nhập chạy preview thật (tóm tắt, link, field đã dịch, mô tả dạng chữ), Mappings (catalog, nhãn Tự động), Item History (trạng thái rỗng), trang Nguồn, và lỗi ADO 401 với khối "Chi tiết kỹ thuật" mở sẵn. Chưa xem: ghi thật qua sheet (Tạo/Cập nhật/Dừng), dòng giữ nguyên và ghi chú ở cuối danh sách, Item History có dữ liệu, validate form Cài đặt. Vẫn chưa chạy trên org thật.
- Demo chỉ mở cửa sổ khi tuỳ chọn hiện app là Dock; nếu đã lưu "chỉ thanh menu" thì chạy với `-appPresence dock`.
