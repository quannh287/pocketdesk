# ADO Focus Desk

App macOS (SwiftUI, macOS 26) hiển thị task Azure DevOps của sprint hiện tại và chạy Pomodoro/Timer. Màn focus chạy trên một điện thoại Android được dùng làm màn hình phụ cho Mac.

| Focus Desk (màn Mac) | Đang focus (màn Android) |
|---|---|
| <img src="docs/screenshots/focus-desk.png" width="330"> | <img src="docs/screenshots/focus.png" width="600"> |

- **Màn Focus Desk:** danh sách task 2 cấp (PBI/Bug → Task), chọn task, chọn mode Pomodoro / Timer.
- **Màn đang focus:** nền đen AMOLED, đồng hồ cỡ lớn, cây task đang focus.
- **Design:** bảng màu Lumen, font duy nhất JetBrains Mono (OFL, kèm trong `Sources/FocusDesk/Resources`), Liquid Glass có sẵn của macOS.

## Trạng thái

Sync từ ADO đã chạy: WIQL `AssignedTo = @Me` + `@CurrentIteration`, kéo thêm PBI cha để dựng cây, cache lại để mở offline, tự làm mới mỗi 5 phút. Ghi ngược lên ADO (`Completed Work`, `State`) và offline queue thì chưa.

## Chạy

```sh
swift run                  # màn Focus Desk
FOCUS_DEMO=1 swift run     # dữ liệu mẫu, mở thẳng màn đang focus, không gọi ADO
swift test
```

Lần đầu mở Settings (⌘,) và điền organization, project, team (tuỳ chọn) và một Personal Access Token có quyền **Work Items (Read & write)**. PAT được lưu trong Keychain.
