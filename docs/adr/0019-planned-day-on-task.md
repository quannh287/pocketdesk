# ADR 0019 — Ngày dự kiến là field trên task; priority thôi làm cột board

**Trạng thái:** Accepted; phần board được [ADR 0030](0030-areas-today-and-office-hours.md) thay bằng lưới dự án × ngày. **Ngày:** 2026-12-09. Sửa [ADR 0010](0010-todo-item-fields.md) (đã loại ngày khỏi task) và thay bước 1 của [ADR 0012](0012-weekly-planner.md).

## Bối cảnh

- Board tuần trên Mac lấy cột từ `priority` (P1–P4 = T2–T5) để khỏi thêm field.
- Hệ quả: board vẽ T6, T7, CN nhưng không cột nào trong đó nhận được thẻ, vì `priority` chỉ hợp lệ 1–4 (dải của ADO). Một tuần làm việc 5 ngày mất hẳn thứ 6, và không xếp được cho tuần khác.
- Hai nghĩa bị gộp làm một: "việc này quan trọng" và "định làm hôm nào".

## Quyết định

- **`plannedOn` trên `WorkItem`**: chuỗi `yyyy-MM-dd`, bỏ khi chưa xếp. `priority` quay về đúng nghĩa ưu tiên.
- **Chuỗi ngày, không phải mốc thời gian:** core không phải biết timezone của người xem; nhóm theo ngày là so chuỗi. Host kiểm định dạng (`planned_arg`), nên mọi client ghi ngày theo cùng một hình.
- **Field trên task, không phải lớp phủ `plan.json`** như ADR 0012 đề xuất: `ado` còn là crate rỗng (ADR 0008) và `FocusModule::apply` chưa có caller thật, nên rủi ro "sync ADO thay danh sách rồi mất kế hoạch" chưa tồn tại. Có đồng bộ ADO thật thì xét lại overlay.
- **Board là ngày thật:** cột T2–CN của tuần đang xem, thêm cột `Chưa xếp` cho task không có ngày; đổi tuần bằng ‹ ›. Kéo thẻ ghi `plannedOn`, kéo về `Chưa xếp` xoá nó.
- **`plannedOn` đặt được cho cả task con:** thẻ của một task cha hiện ở mọi ngày có task con của nó, mỗi ngày chỉ kèm đúng số con của ngày đó; con chưa có ngày thì theo ngày của cha. Nếu không, cả cụm con nằm chung một ngày và sức chứa ngày đó vô nghĩa.
- **Chỉ macOS trước.** Chip ngày trên Android vẫn lọc theo priority cho tới khi port; nó không vỡ, chỉ lệch nghĩa.

## Phương án đã loại

- **Nới `priority` lên 1–5:** map thẳng sang ADO Priority sẽ sai, và vẫn chỉ được 5 ngày, không có tuần khác.
- **Bỏ cột T6/T7/CN cho khỏi lệch:** nhất quán nhưng mất thứ 6 thật.
- **Lớp phủ `Placement{date, blockId, order}`** (ADR 0012): đúng hơn khi có nguồn ngoài, nhưng là một kho dữ liệu nữa phải lưu, kiểm toán và đồng bộ cho thứ hiện chỉ cần một field.

## Hệ quả

- Snapshot và `addTask`/`editTask` có thêm `plannedOn`; client cũ bỏ qua field lạ nên không tăng phiên bản protocol.
- Thứ tự thẻ trong một ngày vẫn là thứ tự danh sách — chưa có `order`, kéo lên xuống trong cùng cột không lưu được.
- Android, iOS và Kindle chưa dùng `plannedOn`; mỗi nơi là một thay đổi riêng.
