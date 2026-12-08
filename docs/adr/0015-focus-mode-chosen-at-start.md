# ADR 0015 — Chế độ Pomodoro/Timer chọn lúc bắt đầu phiên, lật được giữa vòng

**Trạng thái:** Accepted. **Ngày:** 2026-12-08.

## Bối cảnh

Chế độ từng là trạng thái thường trực của màn danh sách: một segmented `Pomodoro | Timer` nằm trong header, phải chọn trước khi tick task, và `Timer::set_mode` từ chối mọi thay đổi khi `focusing` (ADR 0010 chỉ nói về trường của task, không nói về chỗ đặt công tắc này).

Hai vấn đề:

- Trên điện thoại, segmented ăn 56dp thường trực cho một lựa chọn mỗi phiên dùng một lần. Header chiếm hơn một phần ba màn hình trước khi thấy task đầu tiên.
- Người ta chỉ biết "25 phút không đủ" khi đang chạy, đúng lúc lõi từ chối đổi.

## Quyết định

- **Chế độ là quyết định của một phiên, không phải trạng thái của danh sách.** Nút bắt đầu nói lên nó: chạm chạy Pomodoro 25 phút, nhấn giữ chạy Timer đếm lên. Không còn segmented trong header điện thoại.
- **Lật được giữa vòng focus.** `Timer::set_mode(mode, now)` chuyển thời gian đã làm sang đồng hồ kia: Pomodoro → Timer giữ nguyên số phút đã chạy, Timer → Pomodoro để lại `25:00 − đã chạy`. Quá 25 phút thì vòng coi như xong và `tick` kết thúc nó ở lần kiểm kế tiếp.
- **Trong giờ nghỉ thì từ chối** (`ack {ok:false}`): nghỉ không có thời gian nào để mang sang. Màn Focus khoá chỗ bấm luôn, Mac vô hiệu picker.
- Trên Mac, picker trong toolbar vẫn là lối đổi chế độ (chuột và bàn phím có chỗ cho nó), nay bật cả khi đang focus.

## Hệ quả

- Lệnh `focus.selectMode` giữ nguyên hình dạng; chỉ điều kiện chấp nhận rộng ra, nên client cũ không hỏng.
- Điện thoại gửi `selectMode` ngay trước `startFocus`, nên chế độ của phiên trước không âm thầm quyết định phiên sau.
- Nhấn giữ là lối duy nhất tới Timer trên điện thoại; dòng gợi ý dưới danh sách nói điều đó, và chỉ hiện khi đã chọn task.
