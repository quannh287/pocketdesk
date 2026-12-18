# ADR 0024 — Gộp Jira→ADO vào Focus

**Trạng thái:** Proposed. **Ngày:** 2026-12-18. Sửa [ADR 0021](0021-ado-sync-with-a-pat.md) ("không query builder, không mapping" không còn đúng cho phía Jira).

## Bối cảnh

- `jira-ado` (Swift, `PERSONAL/jira-ado`) là app riêng: đọc issue Jira bằng JQL, tạo/cập nhật work item ADO tương ứng, có lịch chạy, dashboard, run report và chế độ chạy thử.
- Focus chỉ **đọc và PATCH** work item (`ado::Client`: `my_items`, `read`, `patch`). Chưa có đường tạo item, set Area/Iteration, gắn cha, hay tìm item theo field ngoài phạm vi `@Me/@CurrentIteration`. Đó là phần lớn việc phải làm.
- Sync ADO không có nhịp: chạy lúc mở app và khi bấm "Đồng bộ ngay". Tick duy nhất là của Pomodoro.
- Hai codebase khác ngôn ngữ; "gộp" là port ý tưởng và cấu hình, không chia sẻ code.

## Quyết định

- **Jira → ADO trực tiếp, không qua task Focus.** Item tạo trên ADO quay về Focus bằng lần kéo `@Me/@CurrentIteration` sẵn có. Không ghi gì ngược Jira.
- **Không tự động ghi, kể cả khi tạo:** lượt Jira dựng một bản xem trước (tạo N, cập nhật M, từng dòng có diff) — chính là chế độ chạy thử của app cũ — rồi chỉ ghi sau khi xác nhận, như bảng cuối ngày ([ADR 0021](0021-ado-sync-with-a-pat.md)). Lệnh áp dụng là `Tier::Top`.
- **Hành động riêng "Nhập từ Jira"**, không scheduler, không gắn vào "Đồng bộ ngay": nút đó vẫn là lượt kéo ADO im lặng; gộp vào thì mỗi lần chỉ muốn làm mới ADO cũng phải qua bước xác nhận Jira. Nhập xong thì tự kéo ADO một lượt.
- **Quét lại toàn bộ mỗi lần, bỏ watermark (`Checkpoint`/`since` của app cũ):** phạm vi chỉ là issue của mình nên đủ nhỏ, và bản xem trước cần so toàn bộ để diff đúng; không có watermark thì không có trạng thái lệch phải sửa.
- **Đường tạo item:** `POST _apis/wit/workitems/$<type>` với Title, AreaPath, IterationPath, field khoá `"KEY - id"`, và `System.AssignedTo` = chủ PAT (từ `_apis/connectionData`; định dạng xem Chưa kiểm chứng). Không gán thì item không bao giờ khớp `@Me` và không về Focus.
- **Tìm item đã tạo** bằng WIQL theo field khoá trong project — query thứ hai, ngoài phạm vi cố định của ADR 0021. Mỗi lần cập nhật dùng `test /rev` của [ADR 0023](0023-ado-priority-pushback.md).
- **Một kết nối:** `jira_sync::Settings` một site/email/token, cạnh `ado_sync::Settings`. Token ở Keychain cùng service `dev.pocketdesk.mac`, account `jira-token` (cạnh `ado-pat`). Không có "job" nhiều cặp project.
- **Chỉ issue của mình:** `assignee = currentUser()` cộng Extra JQL; bỏ UI nhiều user và bảng user↔email.
- **Mang sang:** Extra JQL, field khoá, area path + sprint root + anchor sprint/date, `Rules` (issue type→work item type, status→state tách PBI/Task, priority→1–4), field mặc định (title/description/dates/estimates). `Rules` là dữ liệu đọc lúc chạy trong `jira.json` (mặc định biên dịch sẵn, file ghi đè được), không UI: tên state theo process của org đổi được mà không cần build lại.
- **Bỏ:** comment/attachment, nhiều job, toggle "Remember PAT", thông báo xong job, trang Diagnostics (đã có Hoạt động).
- **Client Jira cùng khuôn `ado`:** transport tiêm vào, retry chỉ lỗi transient, nằm sau feature có HTTP nên Android `--no-default-features` không kéo vào. Endpoint tìm là `/rest/api/3/search/jql`.

## Phương án đã loại

- **Giữ `jira-ado` chạy riêng:** đang chạy, có test, không tốn gì. Loại vì hai app giữ hai bộ PAT, hai nhật ký, và agent (MCP) không thấy phía Jira. Nếu khi làm thật đường tạo item tốn hơn ước tính nhiều, đây là đường lùi.
- **Jira → task Focus → ADO:** task Focus thành bản trung gian phải đồng bộ hai phía, thêm một chỗ lệch.
- **Ghi tự động theo lịch như app cũ:** phá nguyên tắc ghi-có-người-duyệt của ADR 0021.

## Hệ quả

- **Kết nối ra ngoài thứ hai (Atlassian):** `PRIVACY.md` đổi khi triển khai.
- **Bề mặt FFI mới trên `host-ffi`** (cấu hình Jira, xem trước, áp dụng) theo [ADR 0026](0026-boltffi-replaces-uniffi.md): bản xem trước là record `#[data]`, lỗi là mã (`JiraErrorKind` cạnh `AdoErrorKind`) để UI Mac tự dịch, export gọi I/O là async. Token chỉ đi vào như PAT ADO (`set_jira_config`), không có field nào trả nó ra.
- **Item có Iteration lệch sprint hiện tại thì không hiện trong Focus** dù đã tạo. Bản xem trước ghi rõ dòng nào sẽ nằm ngoài sprint.
- Mất tuỳ biến mapping theo job; `Rules` vẫn sửa được qua `jira.json` cho một kết nối.
- `jira-ado` được archive khi bản này chạy thật trên org thật.

## Chưa kiểm chứng

- **Định dạng `AssignedTo`:** `connectionData.authenticatedUser.id` là VSID; JSON-patch của work item thường cần email/UPN hoặc identity descriptor. Sai thì mọi item tạo ra không về Focus — đây là điểm sống còn của ADR, phải thử trên org thật trước khi Accept.
- **Sprint tính theo anchor** (anchor sprint + số tuần) độc lập với `@CurrentIteration` thật; lệch khi sprint từng bị dừng hay đổi tên. Rủi ro có sẵn từ app cũ.

## Câu hỏi mở

- **Nhiều cặp Jira↔ADO:** mở lại ADR này nếu thực tế cần hơn một project.
