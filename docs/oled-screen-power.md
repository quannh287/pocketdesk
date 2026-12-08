# Điện màn hình OLED và màn Focus

Màn Focus bật suốt phiên nên nó là tải pin lớn nhất của app điện thoại. Câu hỏi: nền đen AMOLED tiết kiệm được bao nhiêu, và còn đòn bẩy nào lớn hơn.

## Điện OLED tỉ lệ với độ sáng trung bình

Không có công tắc "tắt pixel": điện tỉ lệ với luminance trung bình của khung hình, cộng một nền cố định của panel.

- **Độ sáng là đòn bẩy lớn nhất.** Hạ 100% → 50% giảm điện màn khoảng **10×**, bất kể theme ([Purdue, MobiSys '21](https://dl.acm.org/doi/pdf/10.1145/3458864.3467682)).
- **Nền tối chỉ thắng lớn khi màn sáng gắt.** Cùng nghiên cứu: **3–9%** điện toàn máy ở 30–50% sáng, **39–47%** ở 100%. [Mobile Enerlytics](https://mobileenerlytics.com/dark-mode/) đo 1.8–23.5% ở 38% sáng, 5.6–44.7% ở full.
- **Đen tuyệt đối gần bằng xám đậm.** `#121212` phát ~0.2–0.3 nit, đắt hơn `#000000` cỡ **1 mW** (~0.3% điện màn). Giữ nền đen vì nó nhìn đúng, đừng vì pin.

## Việc nên làm

- **Hạ độ sáng window khi vào Focus**, mức chỉnh được trong Cài đặt: `window.attributes.screenBrightness` chỉ áp cho window nên không cần `WRITE_SETTINGS`, và hệ thống tự trả lại khi thoát.
- **Ghim 60 Hz cho màn Focus** (`preferredRefreshRate`): đồng hồ nhích mỗi giây không cần 120 Hz.

## Chưa đo trên máy mình

Thử trên Galaxy A26 (2026-12-08) nhưng bỏ dở: `/sys/class/power_supply/battery/current_now` bị SELinux chặn khi không root, nên cách duy nhất là lấy hiệu `Charge counter` của `dumpsys battery` (bước 5 mAh) với máy rút sạc. Làm được, chỉ là chưa chạy hết. Mọi số ở trên là của người khác đo trên máy khác.
