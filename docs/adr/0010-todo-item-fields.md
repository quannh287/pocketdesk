# ADR 0010 — Thuộc tính của todo item và thao tác trên dòng task

**Trạng thái:** Accepted; nút nổi, vuốt trái và cách chọn task trên điện thoại được [ADR 0032](0032-today-on-the-phone.md) thay. **Ngày:** 2026-12-07. Mở rộng [ADR 0008](0008-local-todo-instead-of-ado-sync.md) và [ADR 0009](0009-phone-standalone-sources.md).

## Bối cảnh

- UI chỉ cho nhập và hiện tên task, dù `WorkItem` đã có `priority`, `parent_id`, `state` và `completed_work`.
- Đối chiếu Todoist, Microsoft To Do, Google Tasks, Apple Reminders, TickTick và Things: mọi app đều có tên, ghi chú và trạng thái xong. Riêng TickTick gắn ước lượng pomodoro với thời gian đã làm, và đó là thứ hợp nhất với một app focus.
- Field nào đưa vào phải map được sang ADO khi quay lại đồng bộ (ADR 0008).

## Quyết định

- **Thêm `notes`** (text, mặc định rỗng). Map sang `System.Description` của ADO; HTML từ ADO được đổi thành text khi kéo về.
- **Thêm `estimate`** (giờ, tuỳ chọn). Dùng đơn vị giờ như `completed_work` và ADO; UI hiện thành số pomodoro (25 phút) hoặc phút.
- **Timer cộng vào `completed_work`:** cuối mỗi pha focus, hoặc khi dừng Timer, cộng thời gian focus thực của task đang chạy. UI hiện "đã làm / ước lượng". Khi đồng bộ ADO thì cộng thêm vào giá trị trên server, không ghi đè.
- **Hiện các field đã có:** cho sửa `priority` (1–4, 1 cao nhất, giống ADO) và chọn parent. Danh sách chỉ 2 cấp, nên parent phải là task gốc và task đang có con thì không có parent; host từ chối bằng `badArgs`.
- **Không thêm field trạng thái:** done là `state == "Done"` (như hiện tại); in progress là task đang chạy timer (`currentId`). Lưu riêng thì dễ lệch khi app bị tắt giữa phiên.
- **Bỏ ô nhập ở đầu danh sách, chỉ còn một nút nổi:** task chủ yếu được đồng bộ từ nguồn, nhập tay là phụ. Nút nổi mang hành động chính theo ngữ cảnh — chưa chọn gì thì là Thêm task, đang chọn thì mở rộng thành Bắt đầu focus (Android, 2026-12-08).
- **Protocol chỉ thêm, không đổi:** `addTask`/`editTask` nhận `notes`, `estimate`; snapshot có thêm hai field này. Client cũ bỏ qua field lạ nên không cần tăng phiên bản; cập nhật `docs/protocol.md` và `core/testvectors`.
- **Sửa task bằng UI native:** iOS là sheet `Form`, Android là `ModalBottomSheet`, macOS là sheet. Android mở bằng chạm vào dòng; iOS mở bằng vuốt (Sửa) vì chạm vẫn là chọn task.
- **Thao tác nhanh trên dòng bằng vuốt:** iOS dùng `.swipeActions` (Sửa, Xoá); Android dùng `SwipeToDismissBox` (vuốt phải xong, vuốt trái xoá) cho cả dòng cha, bỏ menu nhấn giữ (thêm task con bằng ô Thuộc trong sheet); macOS giữ menu chuột phải. Xoá task nguồn Mac vẫn cần xác nhận trên host (ADR 0008); nguồn điện thoại hiện Undo thay cho hộp thoại.
- **Nhấn giữ để chọn task cần focus (Android):** nhấn giữ một dòng thì vào chế độ chọn; lúc đó ô tick hiện ra và nút nổi đổi sang Bắt đầu focus, chạm để chọn thêm, Back hoặc "Bỏ chọn" để thoát. Không chọn gì thì danh sách gọn, chạm để sửa. Chế độ chọn suy ra từ `selected` khác rỗng, không phải trạng thái riêng.

## Phương án đã loại

- **Gộp task nhiều nguồn thành các section trong một danh sách:** trái ADR 0009 (mỗi nguồn là một danh sách riêng).
- **`source` + `external_id` trên từng task:** mỗi danh sách hiện chỉ thuộc một nguồn, và ADO đang tạm bỏ. Thêm khi có đồng bộ với nguồn ngoài đầu tiên.
- **Ngày hết hạn, giờ, nhắc nhở, tag, lặp lại:** task ADO không có các field này, và Google Tasks hay Apple Reminders cũng không lưu chung được; timer đã đóng vai trò nhắc việc. Ngày hết hạn (chỉ ngày) là ứng viên đầu tiên nếu cần.
- **Lưu số pomodoro thay cho giờ:** không dùng được cho chế độ Timer và không map sang ADO.

## Hệ quả

- `WorkItem` có thêm 2 field, thêm `#[serde(default)]` để file `focus.json` cũ vẫn đọc được.
- `pomodoros` (số vòng xong) vẫn giữ để vẽ chấm tròn; `completed_work` là số liệu chuẩn cho thời gian.
- Cộng thời gian vào `completed_work` không tăng `rev`, để timer chạy không làm hỏng lệnh sửa đang mở trên điện thoại.
