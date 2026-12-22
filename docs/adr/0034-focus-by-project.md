# ADR 0034 — Focus theo dự án, chọn việc sau

**Trạng thái:** Accepted; đợt 1 đã làm trên macOS. **Ngày:** 2026-12-22. Mở rộng [ADR 0030](0030-areas-today-and-office-hours.md) và [ADR 0031](0031-habits.md), nối vào chốt giờ của [ADR 0021](0021-ado-sync-with-a-pat.md).

## Bối cảnh

- **Bắt buộc chọn task trước khi bấm giờ** là quá chi tiết cho phần lớn thời gian làm việc: người dùng nghĩ "giờ làm KAI", không phải "giờ làm #36761".
- **Hôm nay liệt kê từng task**, nên ba dự án thành một danh sách dài.
- **ADO chỉ nhận giờ theo work item**, nên giờ của cả dự án phải có task mới lên được ADO.

## Quyết định

- **Dự án là mức focus mặc định, task là tuỳ chọn.** `startArea` chạy đồng hồ cho một dự án mà không cần chọn task.
- **Thu hẹp và quay ra không đổi vòng:** `selectTask` một task trong dự án thì đồng hồ chạy tiếp cho task đó; `startArea` lần nữa, hoặc `taskDone`, thì về mức dự án. Không tự nhảy sang task kế tiếp. Chọn task ngoài dự án thì kết thúc phiên dự án.
- **Giờ thuộc về đúng một nơi:** đang ở task thì cộng vào `completedWork` của task; đang ở mức dự án thì cộng vào `log[ngày].ms` và `looseMs` của dự án.
- **Chọn task sau:** `looseMs` là phần chưa thuộc task nào. Sheet `Chốt giờ` liệt kê nó theo dự án và ngày; ghi hết hoặc một phần vào một task, hoặc không ghi. Không có hạn và không hỏi lúc kết thúc phiên.
- **Lên ADO qua đường cũ:** `assignTime` chỉ cộng vào `completedWork`; việc ghi lên ADO vẫn do người bấm trong cùng sheet.
- **Task nhận được giờ:** task lá đang mở của dự án, và task đã xong mà lần sync gần nhất còn trả về hoặc xếp đúng ngày đó.
- **Hôm nay:** mỗi dự án một dòng, mặc định thu gọn, kèm số việc chờ, số việc trễ và giờ chưa ghi. Dự án không có việc vẫn hiện để focus được.
- **Thống kê `perArea`** gộp giờ mức dự án với giờ của các task đang thuộc dự án, tính lúc xem.

## Lệnh

- **`startArea {areaId, day, taskId?}`**, Low. `taskId` bắt đầu thẳng ở một task của dự án, trong một lệnh để không có trạng thái dở.
- **`assignTime {areaId, day, taskId, ms?}`**, Low. `taskId: null` bỏ phần giờ đó khỏi danh sách chờ; `ms` lớn hơn phần còn lại thì lấy hết phần còn lại.
- **Snapshot có thêm `currentArea`,** giữ nguyên khi đã thu hẹp về task. `currentHabit` không đổi nghĩa, nên client cũ vẫn chạy.

## Bằng chứng

- **Giờ mức dự án, chuyển sang task sau:** [Everhour](https://support.everhour.com/article/175-tracking-time-without-a-task) cho chuyển, và không gửi giờ thiếu task sang Jira hay Asana. [Intervals](https://help.myintervals.com/time-tracking/use-timers/) có đồng hồ mức dự án và hỏi task lúc lưu.
- **Task không bắt buộc:** [TickTick](https://help.ticktick.com/articles/7055782010496745472) cho bấm giờ rồi gắn task nếu muốn.
- Đây là tài liệu của hãng, không phải nghiên cứu về hiệu quả.

## Phương án đã loại

- **Hỏi task ngay khi kết thúc phiên:** thêm một bước vào mỗi phiên; người dùng muốn chọn cuối ngày.
- **Tự chia giờ dự án cho các task:** ghi lên ADO con số không ai đo.
- **Tạo một task "chung" cho mỗi dự án:** làm đầy board, và vẫn phải chọn lại task thật khi khai ADO.

## Hệ quả

- Giờ đã ghi vào task không đổi lịch sử: Thống kê vẫn xếp nó ở dòng của dự án, không ở dòng của task.
- Snapshot chỉ gửi 60 ngày nhật ký, nên giờ chưa ghi cũ hơn thế không còn hiện để chọn.
- Kindle chưa biết `currentArea`: phiên dự án hiện như phiên đã hết task.

## Trên điện thoại

- **Hôm nay:** mỗi dự án một dòng (số việc chờ, trễ, phút chưa ghi) có nút Focus gửi `startArea`; chạm dòng để mở danh sách việc. Không có dự án thì danh sách vẫn phẳng.
- **Màn Focus:** liệt kê việc hôm nay của dự án; chạm một việc để thu hẹp, `Cả dự án` để quay ra.
- **`today_view` trả thêm `projects` và `session`,** Android đọc thẳng; Swift tính lại và chạy cùng `core/testvectors/today.json` (ADR 0032).
- **Ghi giờ vào việc vẫn chỉ ở Mac,** vì ghi lên ADO nằm ở sheet Chốt giờ.
- **Phiên dự án luôn chạy trên Mac:** nguồn `Điện thoại` không có dự án, nên lịch sử nó gửi về không cần mang `area`.
