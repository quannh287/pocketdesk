# ADR 0038 — Nhiều Mac dùng chung task qua một file trên iCloud Drive

**Trạng thái:** Accepted. **Ngày:** 2026-12-22. Bổ sung [ADR 0003](0003-connection-roles-and-transports.md): kênh điều khiển vẫn không qua đám mây.

## Bối cảnh

- Người dùng có Mac ở công ty và Mac ở nhà, muốn thấy cùng danh sách task.
- App ký ad-hoc, không có Apple Developer Program, nên không dùng được CloudKit hay key-value store. App không sandbox nên đọc ghi được iCloud Drive như thư mục thường.
- Id task đánh số tuần tự trên từng máy; giờ đo được còn nợ ADO. Gộp hai danh sách sẽ trùng id và dễ ghi giờ hai lần.

## Quyết định

- **Chuyển giao, không gộp:** cả trạng thái `focus` là một khối, dùng mỗi lúc một Mac. Mặc định tắt, bật ở trang Nguồn.
- **Một file `Pocketdesk/focus.json`** gồm định dạng, bộ đếm phiên bản theo từng Mac (version vector), tên máy và trạng thái. `icloud.json` trên máy nhớ phiên bản đã thấy.
- **So bằng bộ đếm, không bằng giờ:** iCloud có thể bỏ một trong hai lần ghi cùng lúc mà không báo; chỉ bộ đếm cho thấy bản còn lại chưa từng thấy bản kia.
- **Hai bên đều sửa thì hỏi:** bản không được chọn vào `backups/` của máy vừa trả lời. Nội dung giống nhau thì tự khớp.
- **Kéo sprint từ ADO không tính là sửa,** vì Mac nào cũng tự kéo. Chốt giờ lên ADO thì có, để máy kia không ghi lại. Bảng chốt đợi đồng bộ tối đa 5 giây trước khi hiện.
- **Đang focus thì chưa nhận bản mới;** đồng hồ không rời máy đang chạy.
- **Không đưa lên:** PAT, token Jira, khoá, thiết bị đã ghép, cấu hình ADO/Jira, nhật ký.

## Phương án đã loại

- **Gộp từng task (CRDT):** cần id toàn cục, dấu xoá, giờ tách theo máy. Xem lại nếu thường sửa offline trên cả hai máy.
- **CloudKit:** cần tài khoản trả phí.
- **Đồng bộ qua LAN:** hai Mac hiếm khi cùng mạng.

## Hệ quả

- `focus.json` thêm trường thì phải tăng `FORMAT` trong `icloud.rs`; app cũ gặp định dạng mới sẽ dừng thay vì làm mất trường đó.
- Chốt giờ trước khi iCloud tải xong bản của máy kia vẫn có thể ghi trùng; bảng chốt hiện giờ đang có trên ADO để người dùng kiểm.
- Máy nhân bản bằng Migration Assistant mang cùng `hostId`, nên bộ đếm không phân biệt được hai máy.
- iPhone và Android không đọc file này; chúng thấy task qua Mac đang nối.
- File trên iCloud Drive không được app mã hoá thêm.
