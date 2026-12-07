# ADR 0011 — App Mac là một cửa sổ quản trị có sidebar; Focus là cửa sổ rời

**Trạng thái:** Accepted. **Ngày:** 2026-12-07.

## Bối cảnh

- App Mac có 3 cửa sổ rời không liên quan nhau (Tasks, Focus, Điện thoại), cộng menu bar và Settings chứa form ADO.
- Tasks trên Mac vẫn đọc ADO qua `Store` Swift cũ, trong khi điện thoại đã ghép thấy todo cục bộ trong `HostEngine`. Hai bên nhìn hai bộ dữ liệu khác nhau.
- Mục tiêu sản phẩm là app quản trị (nguồn dữ liệu, thiết bị, quyền, kiểm toán, rồi vault/control/agent), nên cần một chỗ đặt các trang đó.

## Quyết định

- **Một cửa sổ chính `NavigationSplitView`:** sidebar có nhóm Focus (Tasks) và Hệ thống (Nguồn, Thiết bị, Hoạt động); trạng thái kết nối duy nhất ở chân sidebar.
- **Chỉ Focus là cửa sổ rời,** vì nó được đặt sang màn phụ và có giao diện token đen riêng.
- **Tasks và Focus đọc/ghi qua `HostEngine`:** snapshot `focus` + `localCommand` với `Principal::LocalUser`. Bỏ `Store` Swift; `ADO.swift` và `SyncTests` giữ lại làm đặc tả port ADO (ADR 0008).
- **Host báo state đổi bằng event `StateChanged {module}`,** để Mac tự cập nhật khi điện thoại sửa task.
- **Trang Hoạt động đọc `audit.jsonl`** qua `PocketHost::audit(limit)`, mới nhất trước.
- **Không có mục giữ chỗ** cho Vault/Điều khiển/Agent: module xong thì thêm mục sidebar.
- **Cửa sổ quản trị dùng control native** (`List`, `Table`, `Form`, inspector, toolbar) với `accent` làm tint; Focus giữ giao diện token.
- **Vai trò nền tảng:** macOS là quản trị + Focus; iOS đi theo Android (chạy độc lập, chọn nguồn, ADR 0009).

## Phương án đã loại

- **Giữ nhiều cửa sổ, thêm cửa sổ cho từng trang quản trị:** khó tìm, trạng thái kết nối rải nhiều nơi.
- **Tab bar thay sidebar:** không chứa được số trang sẽ tăng khi thêm module.

## Hệ quả

- Quyền theo thiết bị hiện chỉ xem (khớp `device_grant()` của host); sửa quyền cần UI và API grants sau này.
- Undo xoá task chạy ở phía Mac (thêm lại task), nên task quay về với id mới; undo giữ nguyên id cần lệnh undo ở host.
