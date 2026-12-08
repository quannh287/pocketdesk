# ADR 0016 — Hết 25 phút thì đếm vượt, nghỉ chờ tối đa 5 phút

**Trạng thái:** Accepted. **Ngày:** 2026-12-08.

## Bối cảnh

`Timer::tick` chuyển thẳng từ focus sang nghỉ đúng giây thứ 1500 và ghi cho task tròn 25 phút. Hai cái giá:

- Việc không kết thúc theo đồng hồ. Phần cuối của một vòng thường là lúc đang gần xong, và màn hình bỏ người dùng lại ở đó.
- Mọi phút làm sau 25 biến mất khỏi `completedWork`, nên số giờ đổ về ADO thiếu.

Đếm vượt vô hạn thì hỏng theo kiểu khác: điện thoại ngủ quên qua đêm sẽ ghi cả đêm thành giờ làm, vì `settle` cộng khoảng giữa hai lần chạm.

## Quyết định

- **Hết 25:00 vòng vẫn được ghi** (`Tick::FocusDone`, pomodoro cộng cho task, thông báo kêu đúng phút 25), nhưng pha vẫn là `focus`, `overtime = true`, đồng hồ đếm lên từ `startedAt`.
- **Nghỉ bắt đầu khi người dùng dừng làm.** Trong lúc quá giờ, `pause` nghĩa là "chốt vòng, vào nghỉ"; UI đổi nhãn nút thành `Nghỉ`.
- **Giới hạn 5 phút** (`OVERTIME_MS`, đúng bằng một lần nghỉ ngắn). Hết hạn thì `Tick::BreakStarted` tự vào nghỉ. Máy ngủ quên vì thế ghi thừa nhiều nhất 5 phút, không phải ba tiếng.
- **Mốc thời gian lấy từ đồng hồ, không lấy từ lúc thức dậy.** Cả hai đầu của vòng (`FocusDone`, `BreakStarted`) đều `settle` tại `ends_at`, nên một `tick` muộn không biến giấc ngủ thành giờ làm.
- Snapshot thêm cờ `overtime`; `focus.selectMode`, `pause`, `resume` giữ nguyên hình dạng.

## Hệ quả

- `Tick` có thêm biến thể `BreakStarted`: đã ghi pomodoro ở `FocusDone` rồi, nên nhánh này chỉ chốt sổ thời gian.
- Lịch sử tách làm hai `FocusRun`: phần trong vòng (`done = true`) và phần bù. Trang Thống kê cộng cả hai vào thời gian thật, tỷ lệ hoàn thành vòng không đổi.
- Điện thoại đặt hai báo thức cho một vòng: phút 25 ("Hết 25 phút") và hết giờ bù ("Hết giờ bù").
