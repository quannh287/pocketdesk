# ADR 0030 — Dự án, màn "Hôm nay" và khung giờ Văn phòng/Ở nhà

**Trạng thái:** Accepted; đợt 1 đã làm trên macOS. **Ngày:** 2026-12-22. Thay [ADR 0012](0012-weekly-planner.md). Sửa [ADR 0019](0019-planned-day-on-task.md) (bỏ thẻ cha lặp theo ngày; `plannedOn` giữ nguyên). Nối tiếp [ADR 0021](0021-ado-sync-with-a-pat.md). Thói quen tách sang [ADR 0031](0031-habits.md).

## Bối cảnh

- **Ba dự án song song ở văn phòng, thói quen ở nhà:** học hàng ngày, tập theo buổi. Danh sách dự án và nơi làm thay đổi theo thời gian.
- **Board tuần dàn trải:** tuần 21/12 Focus có 30 task mở, trong đó 6 task cha lặp thành 19 thẻ. App không có field nào nói task thuộc dự án nào.
- **Ba câu hỏi đang dồn vào một board:** hôm nay làm gì, mỗi dự án tới đâu, thói quen có đều không.

## Quyết định

### Dự án

- **Tên gọi:** code dùng `Area`; app gọi là dự án, hoặc thói quen nếu nó có nhịp ([ADR 0031](0031-habits.md)). Trong tài liệu này "dự án" chỉ cả hai.
- **`Area {id, name, place, paused, match?}`** nằm trong module `focus`, lưu cùng `focus.json`; `id` từ 1, `place` là `office` hoặc `home`. Task trỏ tới `id`, nên đổi tên dự án không phải sửa task.
- **Người dùng quản lý dự án:** thêm, đổi tên, chuyển nơi, tạm dừng. Không có xoá: tạm dừng ẩn dự án cùng task của nó khỏi Hôm nay và Tuần, dữ liệu và lịch sử còn nguyên.
- **Gợi ý từ ADO, `areaHint`, lưu trong `AdoLink`** và cập nhật mỗi lần sync: đoạn cuối của `System.AreaPath` khi path có hơn một đoạn; nếu không thì tiền tố `[X]` trong tên.
- **`area?` trên task chỉ ghi lựa chọn của người dùng:** vắng là tự động, `0` là cố ý không có dự án, còn lại là `id`. Sync không bao giờ ghi field này.
- **Dự án hiệu lực do lõi tính,** lấy cái đầu tiên có: `area` của task → dự án có `match` trùng `areaHint` (không phân biệt hoa thường) → dự án hiệu lực của cha → không có. Nhờ vậy đổi `AreaPath` hay `match` có tác dụng ngay, không phải gán lại task.
- **`match` không được trùng giữa hai dự án;** trùng thì lệnh trả `badArgs`.
- **Gợi ý chưa khớp dự án nào** thì UI đề nghị tạo dự án, không tự tạo. Không ghi dự án lên ADO.

### Màn Hôm nay và Tuần

- **Hôm nay là trang mặc định trên Mac:** Đang làm, rồi hàng chờ chia theo dự án, gồm cả task trễ (ngày hiệu lực trước hôm nay). Chỉ hiện task lá; tên task cha là nhãn nhỏ.
- **Ngày hiệu lực** là `plannedOn` của task, không có thì của cha, như ADR 0019.
- **"Đang làm" là `focusTasks` trừ `done`** (task lá đã đưa vào phiên focus), không phải `System.State`. Bắt đầu hay tạm gác việc trong ngày không đổi trạng thái cả team nhìn thấy. Khối này hiện đủ mọi việc, không theo bộ lọc nơi làm.
- **Bỏ chọn task đang chạy thì chuyển `currentId`** sang việc chưa xong kế tiếp, hết việc thì `null`, như `taskDone`. Trước đây `toggleSelected` và `toggleGroup` không làm vậy nên giờ vẫn cộng vào task đã gác. Đồng hồ đang chạy mà không còn việc nào thì việc được đưa vào kế tiếp nhận luôn đồng hồ.
- **Tạm dừng dự án cũng bỏ chọn task của dự án đó,** theo cùng luật trên.
- **Giới hạn 3 việc, tính chung, chỉ nhắc và không chặn.** Con số là quy ước, không có bằng chứng cho riêng số 3.
- **Tuần là lưới dự án × ngày**, thêm *cột* `Chưa xếp` cho task không có ngày hiệu lực. Bỏ thước giờ 08:00–20:00 vì task không có giờ bắt đầu.
- **Thả thẻ sang hàng khác** thì đổi cả ngày lẫn dự án, tính là người dùng tự chọn dự án; thả trong cùng hàng chỉ đổi ngày.
- **Hàng `Chưa có dự án`** có ở cả Hôm nay và Tuần khi có task như vậy, và hiện ở cả hai bộ lọc Văn phòng, Ở nhà.
- **Danh sách giữ nguyên** làm nơi xem toàn bộ task.
- **Xếp lại việc trễ một lượt:** chia đều các ngày còn lại, nhận hết hôm nay hoặc bỏ khỏi tuần; dùng lệnh `batch` có sẵn, tối đa 50 thao tác mỗi lượt; nhiều hơn thì chia thành nhiều lượt, mỗi lượt nguyên tử riêng.
- **Bỏ một task con khỏi tuần khi cha có ngày:** cùng `batch` đó chuyển ngày của cha xuống các con khác chưa có ngày rồi xoá ngày của cha. Nếu chỉ xoá ngày của con thì nó lại nhận ngày của cha.

### Khung giờ

- **`officeHours {days, from, to}`**, mặc định T2–T6, 08:00–17:30. Trong khung (tính cả `from`, không tính `to`) là Văn phòng; mọi lúc khác, gồm trước giờ làm và cuối tuần, là Ở nhà.
- **Khung giờ chỉ chọn bộ lọc mặc định;** người dùng đổi tay được tới lần chuyển khung kế tiếp. Hết giờ mà còn việc thì đề nghị dời sang ngày làm việc sau; nhận lời thì các việc đó cũng ra khỏi `Đang làm`, trừ khi đồng hồ đang chạy.
- **Quay lại ngữ cảnh theo nơi làm mà ADR 0012 đã loại:** ở đây nơi làm gắn với dự án và lịch cố định, không dò vị trí; nguồn không thay được vì cả ba dự án cùng một nguồn ADO.
- **Giờ là giờ địa phương của máy đang xem;** lõi chỉ lưu và kiểm định dạng, như `plannedOn`.

## Lệnh

- **`addArea`, `editArea`, `setOfficeHours`** là Low; `addTask` và `editTask` nhận thêm `area` (`null` là về tự động, `0` là không có dự án). Snapshot có thêm `areas`, `officeHours`, `taskAreas` (id task → id dự án hiệu lực) để client không tự tính lại.
- **Không tăng phiên bản protocol:** client cũ bỏ qua field lạ.

## Bằng chứng

- **Gợi ý dự án đã thử trên sprint thật (2026-12-22, chỉ đọc):** 23/23 task mở mà ADO trả về đều có gợi ý, 21 nhờ `AreaPath` và 2 nhờ tiền tố tên. Focus lúc đó có 30 task mở; task mà sync không trả về thì chưa có gợi ý và nằm ở `Chưa có dự án` tới khi người dùng chọn.
- **Nhãn hai tầng và làn:** [Sunsama](https://help.sunsama.com/docs/channels-and-contexts) nhóm kênh thành ngữ cảnh công việc/cá nhân; [Leantime](https://leantime.io/kanban-swimlanes/) khuyên 3–7 làn, chia theo một chiều. Đây là tài liệu của hãng, không phải nghiên cứu.

## Thứ tự làm

- **Đợt 1:** dự án, sync đọc `AreaPath`, Hôm nay, lưới Tuần, khung giờ; chỉ macOS.
- **Đợt 2:** thói quen ([ADR 0031](0031-habits.md)).
- **Sau:** Android và iOS ([ADR 0032](0032-today-on-the-phone.md)); trạng thái "chờ người khác" (chưa thiết kế); cảnh báo quá tải, khi task đã có ước lượng.

## Phương án đã loại

- **Mỗi dự án một board:** không trả lời được "hôm nay làm gì".
- **Lấy dự án từ project ADO:** mọi dự án đang nằm chung một project ADO.
- **"Đang làm" theo `System.State`:** nhiều việc `In Progress` kéo dài nhiều ngày, và tạm gác một việc sẽ thành đổi trạng thái công khai.
- **Khung giờ nhận task theo nguồn (ADR 0012):** cả ba dự án cùng một nguồn ADO nên không phân biệt được.
- **Sync gán thẳng `area` vào task:** không phân biệt được dự án tự gán với dự án người dùng chọn, nên gỡ dự án sẽ bị gán lại và đổi `AreaPath` không có tác dụng.
- **Thời gian di chuyển trong khung giờ:** chỉ dời lúc đổi bộ lọc 15 phút; sửa `to` là đủ.

## Hệ quả

- `field::READ` đọc thêm `System.AreaPath`; không cần quyền PAT mới.
- **Task rời sprint rồi quay lại** mất `area` tự chọn và `plannedOn`, vì sync xoá task vắng mặt khi không còn giờ chưa chốt (ADR 0021). Dự án tự động thì tính lại được.
- Bản app cũ mở `focus.json` mới rồi lưu lại sẽ làm mất dự án và khung giờ.
- Điện thoại chỉ thấy task của dự án tạm dừng trong `Tất cả` và ô tìm ([ADR 0032](0032-today-on-the-phone.md)).

## Kiểm chứng

- **Lõi:** test ở `core/crates/focus/tests/area.rs`, gồm việc gấp chen ngang (giờ sau khi gác không cộng vào task cũ), sync không ghi đè dự án đã chọn, tạm dừng dự án.
- **macOS:** test ở `AreaTests.swift` cho làn, ngày hiệu lực, bỏ khỏi tuần, biên khung giờ; đã xem Hôm nay, Tuần và Dự án trên dữ liệu demo.

## Chưa kiểm chứng

- **Sync với ADO thật bằng bản này:** gợi ý đã thử bằng truy vấn riêng và đường sync có test với HTTP giả, chưa chạy app với ADO thật.
- **Kéo thả trên lưới Tuần:** chưa thử bằng tay; đổi ngày qua menu `Chuyển sang` đã thử trên app và luật phía sau có test.
