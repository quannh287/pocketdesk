# ADR 0017 — Kindle đã jailbreak là một "panel": HTTPS riêng, token riêng, chỉ Read + Low

**Trạng thái:** Accepted. **Ngày:** 2026-12-08. Thay hướng (a) của roadmap bước 13 (trang HTTP thuần cho trình duyệt Kindle).

## Bối cảnh

Kindle Paperwhite 3 đặt cạnh Mac làm màn phụ cho Focus: đồng hồ, task đang làm, việc hôm nay, vài nút. Phiên [ADR 0003](0003-connection-roles-and-transports.md) dành cho điện thoại: mutual TLS, một slot phiên, khoá công khai ghép cặp. Kindle (KOReader trên máy đã jailbreak) không làm được mutual TLS theo cách đó, và nó không được chiếm slot phiên của điện thoại.

HTTP thuần cho trình duyệt Kindle bị loại: token lộ trên LAN và trong lịch sử trình duyệt, TLS 1.3 không chạy, màn hình ngủ sau vài phút.

## Quyết định

- **Một bề mặt riêng, không dùng phiên.** Host mở HTTPS ở cổng `47731` (`panel.rs`), chỉ bind khi đã có ít nhất một panel. Không chiếm slot phiên của điện thoại.
- **TLS một chiều, ghim chứng chỉ.** Dùng chứng chỉ tự ký của host; Kindle nhận PEM qua file cài đặt và ghim bằng `cafile` + `verify = "peer"`. Token là thứ xác thực client.
- **Token riêng mỗi panel, thu hồi được.** Bearer token, lưu `0600`; principal `Device("panel:<id>")`. "Quên Kindle" ở Mac làm token hết hiệu lực ngay (401 `badToken`).
- **Chỉ Read + Low.** Panel không có chỗ hiện hộp xác nhận nên không bao giờ chạm tầng Medium/High; `deleteTask` trả `denied`. Mọi lệnh vẫn đi qua `dispatch` và vào Hoạt động.
- **Đổi khoá host thì mọi panel bị xoá** (như thiết bị đã ghép).
- **Lệnh có `id` do client sinh;** host nhớ 32 ack gần nhất mỗi panel để gửi lại sau khi mất phản hồi không chạy hai lần.
- **Phía Kindle poll ngắn, không long-poll:** 15 s khi rảnh, 30 s khi đồng hồ đang chạy. KOReader đơn luồng, một HTTP chặn sẽ đứng cả UI và đồng hồ từng giây. Host vẫn hỗ trợ long-poll 50 s cho client khác.
- **Một request mỗi lệnh.** Mỗi request chặn UI nên `POST /v1/cmd` nhận `pre` (bước chạy trước, ví dụ `selectMode`) và `?tzMs=` để phản hồi kèm snapshot, khỏi poll lại.
- **Phản hồi lệnh thiếu snapshot thì poll lại ngay** (host cũ hoặc trả muộn), để đồng hồ không đợi chu kỳ poll sau.
- **Đồng hồ tick theo đầu giây,** vẽ vùng đồng hồ bằng refresh `fast`; mỗi phút `ui`, mỗi 10 phút full flash.
- **Giờ lấy từ host.** Kindle giữ `offset = hostNow − giờ máy` sau mỗi poll và tính đồng hồ từ `endsAt`, nên đồng hồ Kindle sai không ảnh hưởng; sai số còn lại cỡ ±1 s.
- **Múi giờ của Mac nằm trong file cài đặt** (`tzMs`) vì Kindle thường chạy UTC.
- **Ghép bằng cách ghi thẳng file.** Cắm Kindle, app Mac tìm ổ có `documents/` + `system/` và ghi `pocketdesk.json` vào gốc; không thấy ổ thì hỏi chỗ lưu để chép tay. Token không hiện ra ngoài file này.
- **Chọn task bằng checkbox:** ô vuông gửi `toggleSelected`, phần còn lại của hàng gửi `selectTask`; cả hai là Low.

## Hệ quả

- **Cần jailbreak** (KUAL + KOReader). Máy không jailbreak được thì chưa có đường; HTTP chỉ đọc là biến thể có thể làm riêng và phải có ADR riêng vì nới lỏng mô hình này.
- **Giới hạn host:** 8 kết nối, request ≤ 64 KiB, đọc quá 10 s thì đóng.
- **Địa chỉ LAN ghi lúc tạo file cài đặt;** đổi IP thì tạo lại.
- **Đã chạy trên Paperwhite 3 thật** (firmware 5.16.2.1.1): kết nối, ghim cert, vẽ theo thiết kế, refresh vùng kèm full flash mỗi 10 phút để chống ghosting.
- **Chưa kiểm chứng:** pin khi để cắm lâu, độ rõ của refresh `fast`, đứng hình lúc poll (log ghi thời gian từng request và tick trễ), lệnh POST thỉnh thoảng quá 3 s (đã nới timeout lên 8 s).
- **OTA đã chặn** bằng `renameotabin` (KUAL → Rename OTA binaries, đổi tên `otaupd`/`otav3`); phải chạy Restore trước khi factory reset hoặc cập nhật firmware có chủ đích.
- **Hướng dự phòng:** bản tương tác này là base. Nếu hiệu năng e-ink vẫn kém sau các chỉnh trên, chuyển sang monitor chỉ đọc (bỏ đồng hồ từng giây và nút lệnh, cập nhật theo phút) và ghi ADR mới thay phần tương tác của ADR này (đề xuất ở [ADR 0018](0018-kindle-monitor.md)).
- **Chưa có dữ liệu host** cho ô Agent/Lịch và lưới ngày của sprint trong mock.
