# ADR 0020 — Mặc định tự chuyển pha, quá giờ thành tuỳ chọn

**Trạng thái:** Accepted, điều chỉnh [ADR 0016](0016-pomodoro-overtime.md). **Ngày:** 2026-12-09.

## Quyết định

- **`Timer.overtime_ms` mặc định 0:** hết 25:00 thì ghi vòng (`Tick::FocusDone`) và vào nghỉ luôn. Đặt > 0 để có lại đếm vượt giới hạn như ADR 0016.
- **`Timer.auto_next` mặc định bật:** hết nghỉ thì tự chạy vòng focus kế (mốc bắt đầu là `ends_at` của giờ nghỉ, tick muộn không làm lệch).
- Phiên Pomodoro chạy liên tục tới khi người dùng dừng; Timer vẫn là đồng hồ bấm giờ đếm lên.

## Hệ quả

- Chỉnh ở Cài đặt > Pomodoro trên Mac (lệnh `setTimer {overtimeMinutes 0–30, autoNext}`, Low); lưu cùng `focus.json`. Điện thoại độc lập chưa có màn này nên giữ mặc định.
- Giới hạn 30 phút của `overtimeMinutes` giữ ý ADR 0016: máy ngủ quên không ghi cả đêm thành giờ làm.
