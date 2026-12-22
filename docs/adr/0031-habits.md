# ADR 0031 — Thói quen có nhịp riêng, không phải task lặp

**Trạng thái:** Accepted; đã làm trên macOS. **Ngày:** 2026-12-22. Tách từ [ADR 0030](0030-areas-today-and-office-hours.md).

## Bối cảnh

- Việc ở nhà là thói quen: học hàng ngày, tập theo buổi. Chúng không có điểm kết thúc như task.

## Quyết định

- **Thói quen là một `Area` có thêm `habit {days, unit, target, noun?}`**, không sinh task mỗi ngày. `days` là thứ theo ISO, thứ Hai là 1. `unit` là `time` (phút) hoặc `count` (bài, trang, km).
- **Nhật ký theo ngày `yyyy-MM-dd`** (`log`) giữ thời gian (`ms`), số lượng, cờ đã xong và cờ bỏ qua. Cờ đã xong được chốt lúc hoàn thành, nên đổi đơn vị hay chỉ tiêu không sửa ngày cũ; chỉ bớt số lượng hoặc bỏ đánh dấu mới gỡ nó.
- **Giới hạn nhật ký:** `focus.json` giữ 400 ngày gần nhất mỗi thói quen, snapshot gửi 60 ngày, vì cả hai được ghi lại mỗi lần đổi state.
- **Focus luôn ghi phút;** chỉ đơn vị đang dùng mới hoàn thành buổi. Phiên qua nửa đêm tính cho ngày bắt đầu, vì `startHabit` mang theo ngày của máy đang xem và lõi giữ nó tới hết phiên.
- **Không cộng dồn:** thói quen hàng ngày lỡ thì bỏ qua; thói quen theo buổi được bù vào một ngày nghỉ trong cùng tuần, hoặc bấm bỏ qua. Buổi lỡ được tính ra từ nhật ký, không lưu riêng.
- **Không đặt sẵn chỉ tiêu cá nhân:** người dùng tự nhập sau khi cài.
- **Phiên focus của thói quen không gắn task:** `startHabit` đặt `currentHabit` và để `currentId` là `null`; `selectTask` hoặc `startFocus` chuyển về task. `FocusRun` ghi `task: 0` kèm `area`, nên bản cũ vẫn đọc được lịch sử.

## Lệnh

- **`startHabit {areaId, day}`** và **`logHabit {areaId, day, add?, done?, skip?}`**, đều Low. `habit` đặt qua `addArea`/`editArea`; `null` bỏ thói quen nhưng giữ nhật ký.

## Bằng chứng

- **Tách việc lặp lại khỏi task có điểm kết thúc:** [Reclaim](https://help.reclaim.ai/en/articles/11325700-habits-vs-tasks-vs-focus-time-when-to-use-each-in-reclaim) chia Habit và Task theo cách này.

## Phương án đã loại

- **Chỉ tiêu thói quen theo tuần:** không khớp lịch học hàng ngày.
- **Tạo task lặp mỗi ngày:** làm đầy board và để lại việc trễ giả.

## Hệ quả

- Điện thoại và Kindle chưa biết `currentHabit`: khi Mac đang focus một thói quen, chúng hiện đồng hồ như phiên đã hết task.
- Lịch sử điện thoại đẩy lên bị bỏ `area`, vì id dự án là của riêng từng nguồn.
