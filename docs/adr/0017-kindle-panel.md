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
- **Phía Kindle poll ngắn (~15 s), không long-poll.** KOReader đơn luồng, một HTTP chặn sẽ đứng cả UI. Host vẫn hỗ trợ long-poll 50 s cho client khác.

## Hệ quả

- **Cần jailbreak** (KUAL + KOReader). Máy không jailbreak được thì chưa có đường; HTTP chỉ đọc là biến thể có thể làm riêng và phải có ADR riêng vì nới lỏng mô hình này.
- **Giới hạn host:** 8 kết nối, request ≤ 64 KiB, đọc quá 10 s thì đóng.
- **Địa chỉ LAN ghi lúc tạo file cài đặt;** đổi IP thì tạo lại.
- **Chưa kiểm chứng trên máy thật:** LuaSec ghim cert, ghosting/refresh, screensaver, pin, kích thước vùng chạm.
