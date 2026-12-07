# ADO Focus Desk

App macOS (SwiftUI, macOS 26) hiển thị task Azure DevOps và Pomodoro/Timer. Màn focus chạy trên một điện thoại Android được dùng làm màn hình phụ cho Mac.

- **Màn Focus Desk** (màn hình Mac): danh sách task 2 cấp (PBI/Bug → Task), chọn task, chọn mode Pomodoro / Timer.
- **Màn đang focus** (màn hình Android): nền đen AMOLED, đồng hồ cỡ lớn, cây task đang focus.
- **Design:** bảng màu Lumen, font duy nhất JetBrains Mono (OFL, kèm trong `Sources/FocusDesk/Resources`), Liquid Glass có sẵn của macOS.

## Trạng thái

Đã chốt UI, đang chạy bằng dữ liệu mẫu (`DemoState`). Client ADO (`ADO.swift`) đã viết nhưng chưa nối vào UI.

## Chạy

```sh
swift run                  # màn Focus Desk
FOCUS_DEMO=1 swift run     # mở thẳng màn đang focus
```
