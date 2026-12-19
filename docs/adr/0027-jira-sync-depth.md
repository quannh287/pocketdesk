# ADR 0027 — Đào sâu Jira→ADO: lịch sử run, Dry Run, comment, Mappings catalog, Item History

**Trạng thái:** Accepted. **Ngày:** 2026-12-18. Nối tiếp [ADR 0024](0024-jira-to-ado-ingest.md), không sửa đè.

## Bối cảnh

- ADR 0024 cố tình tối giản: một connection, không scheduler, preview-rồi-apply một lần, không lưu lịch sử.
- So với app tham khảo `PERSONAL/jira-ado` (read-only, không đụng), người dùng chốt: giữ nguyên một connection và không scheduler, nhưng đào sâu phần xem-lại-kết-quả y như app tham khảo (lịch sử run, log từng lời gọi HTTP, Retry N Failed, export) cộng bốn tính năng phụ: đồng bộ comment, Dry Run, Item History, Mappings dùng catalog thật.

## Quyết định

- **`Call`/`CallSink` dùng chung** trong `pocketdesk_ado`, re-export qua `pocketdesk_jira`: mỗi `Client::send()` đo thời lượng, đếm số lần thử lại, và đẩy đúng một `Call` mỗi lời gọi logic cho `sink` nếu có — không đổi hành vi khi không gắn sink. `Call` không bao giờ chứa header `Authorization`: nó chỉ ghi `req`/`Response`, header xây riêng trong `send()`.
- **`jira-runs.json`** (`Vec<Run>`, mới nhất trước, cắt còn 50): mỗi `Run` có `kind` (Sync/DryRun/Retry), và mỗi `Ticket` trong đó mang `outcome` cộng toàn bộ `Call` đã tốn để quyết định create-vs-update và để ghi. Không phải watermark — không gì ở đây được đọc lại để quyết định `preview`/`apply` lần sau bỏ qua issue nào.
- **Dry Run** là `apply(..., dry_run: true)`: đọc thật (search Jira, tìm/đọc ADO) nhưng không `create`/`patch`/sync comment — thay vào đó dựng một `Call` tổng hợp (`status: None`) từ đúng body sẽ gửi, nhờ `Op::json` được mở `pub`. Lưu như một `Run{kind: DryRun}` bình thường, không kéo ADO sau đó (không có gì thật để kéo).
- **`retry_failed(run_id)`**: đọc lại các `Ticket` có `outcome == Failed` của run đó, gọi `apply` với đúng các key ấy, ghi thành một `Run{kind: Retry}` mới — run gốc giữ nguyên.
- **Đồng bộ comment** (`Settings.sync_comments`, mặc định tắt): sau một create/patch thật thành công, lấy `jira::Client::comments`, map `"{ado_id}:{jira_comment_id}" -> ado_comment_id` trong `jira-comments.json`; có rồi thì `update_comment`, chưa có thì `add_comment`. Ponytail: luôn gửi lại nội dung hiện tại thay vì so sánh trước — một PATCH thừa khi không đổi gì là rẻ.
- **Ledger rev tự ghi** (`ado-writes.json`, `HashMap<id, Vec<rev>>`), dùng chung giữa `ado_sync::write_row` ([ADR 0023](0023-ado-priority-pushback.md)) và `jira_sync::apply_row`: mỗi lần host này ghi thành công, rev kết quả được thêm vào. `item_history(id)` so `ado::Client::revisions` với ledger này để gắn nhãn `sync`/`manual` — chính xác theo set-membership, không đoán theo cửa sổ thời gian như app tham khảo.
- **Catalog** (`jira_sync::catalog`): Jira issue types/statuses/priorities (toàn site) cộng ADO work item types và, cho từng type `Rules` biết map tới, state của type đó — dữ liệu thật cho Mappings, Picker thay vì gõ tay. Kết quả lưu ở `jira-catalog.json` và dùng lại cho các lần mở sau; chỉ "Làm mới danh mục", đổi kết nối Jira, hoặc map sang một ADO type chưa có state trong cache mới gọi mạng lại.
- **`Rules` công khai** (`jira_sync::rules`/`save_rules`): Mappings screen đọc/ghi thẳng `jira-rules.json` qua host-ffi, không cần sửa file tay.
- **Trang Jira riêng** (`JiraSyncPage`, cạnh Hoạt động trong "Hệ thống", chỉ hiện khi đã kết nối Jira): danh sách run bên trái, chi tiết (outcome, ticket, log từng call) bên phải, nút Dry Run / Retry N Failed / Export JSON. `JiraImportSheet` giữ nguyên làm đường ghi nhanh hằng ngày — trang mới chỉ xem lại và các thao tác sâu.

## Phương án đã loại

- **Nhiều Job (nhiều cặp Jira↔ADO):** vẫn một connection như ADR 0024 — chưa thấy nhu cầu thật.
- **Scheduler/tự chạy:** giữ nguyên tắc ghi-có-người-duyệt; Dry Run thay thế nhu cầu "xem thử" mà không cần một tiến trình nền.
- **Group cha/con trong danh sách ticket:** app tham khảo có `parentKey`; `Ticket` ở đây không lưu field này (Jira không trả quan hệ cha/con qua JQL search mặc định, phải gọi thêm). Bỏ qua — danh sách phẳng theo từng run là đủ cho quy mô một connection.
- **Lọc Jira status/issuetype theo đúng project cấu hình:** catalog gọi endpoint toàn site, đơn giản hơn lặp theo từng loại; Chưa kiểm chứng bên dưới.

## Hệ quả

- **4 file dữ liệu local mới** (không phải secret, nhưng chứa nội dung issue/summary/comment thật): `jira-runs.json`, `jira-comments.json`, `ado-writes.json`, `jira-rules.json`. `PRIVACY.md` cập nhật.
- **`ado::Client`/`jira::Client` giờ `Clone`** để `jira_sync` có thể gắn một `CallSink` scoped theo từng ticket mà không dựng lại transport.
- **FFI mở rộng đáng kể**: `JiraRun`/`JiraTicket`/`JiraCall`/`JiraCatalog`/`JiraRules`/`JiraRevision`, và `jira_apply` đổi chữ ký (`dryRun`, trả về cả `runId`) — chấp nhận vì bản trước chưa phát hành rộng.

## Chưa kiểm chứng

- **Catalog Jira (`status`/`issuetype`/`priority`) đọc toàn site**, không lọc theo đúng project đã cấu hình — Mappings có thể hiện lựa chọn không áp dụng được cho project đó; một lựa chọn sai ở đây chỉ là một dòng Picker thừa, không phải lỗi ghi.
- **Comment sync luôn re-PATCH nội dung hiện tại** kể cả khi không đổi — chấp nhận được ở quy mô hiện tại (một connection, Jira ít khi sửa comment sau khi tạo), nhưng tốn một request thừa mỗi lần.
