# ADR 0006 — Agent điều khiển app qua MCP, mọi tác nhân đi qua một bề mặt lệnh có phân quyền

**Trạng thái:** Accepted. **Ngày:** 2026-12-07; bản đầu chạy 2026-12-08 (socket cục bộ + `deskctl` + MCP, xem [agent.md](../agent.md)).

## Bối cảnh

- **Yêu cầu mới:** sau này agent (Claude Code, Codex, ...) phải điều khiển app, như OSMates (`/Users/quannh2871/Development/PERSONAL/osmates`) cho agent điều khiển máy ảo.
- **Rủi ro cao hơn OSMates:** app này giữ token và keystore. Một agent bị lừa (prompt injection từ nội dung nó đọc) có thể lấy bí mật.
- **Đã có hai loại tác nhân từ xa:** điện thoại đã ghép cặp (ADR 0002, 0004) và agent. Hai loại này làm cùng một việc: gửi lệnh cấp ứng dụng tới host.

## Quyết định

- **Một bề mặt lệnh duy nhất** (crate `app`): `Command {module, action, args}` trả `Result`. UI host, điện thoại và MCP đều là adapter gọi vào đây; không adapter nào chạm thẳng module.
- **Mỗi lệnh mang một `Principal`** (`local-user`, `device:<id>`, `agent:<khoá client>`) và đi qua một bước **uỷ quyền + kiểm toán** trước khi chạy. Bước này có từ bản đầu, kể cả khi mới có điện thoại; thêm sau sẽ phải sửa mọi module.
- **Agent vào bằng MCP qua stdio:** CLI (`deskctl`, tên tạm) chạy như tiến trình con của client agent và nói chuyện với host qua IPC cục bộ (Unix socket trên macOS/Linux, named pipe trên Windows). Học từ OSMates ADR 0012: tự viết phần MCP cần thiết (JSON-RPC qua stdio, discovery, tools), không phụ thuộc SDK.
- **Quyền theo từng tác nhân và từng module/action**, mặc định tắt; người dùng cấp trong app host. Có profile `read-only`, `operator`, `full` làm bộ lọc tiện dụng, không phải ranh giới bảo mật.
- **Phê duyệt trên host cho hành động không hoàn tác được** (xem bí mật, xoá, xuất khoá): hộp xác nhận native; agent chờ; từ chối có hiệu lực một lúc. Mỗi phiên agent có **lease** (một người lái mỗi lần, hết hạn, gia hạn theo từng lệnh).
- **Điện thoại đã ghép có thể làm kênh phê duyệt** cho yêu cầu của agent ở tầng cao ([ADR 0004](0004-security-pairing-and-secrets.md)); phê duyệt `reveal` vẫn chỉ trên host.
- **Bí mật không bao giờ trả cho agent theo mặc định.** `list` chỉ trả bản che. `reveal` cho agent là quyền riêng, luôn cần phê duyệt từng lần, giá trị hết hạn ngắn, mọi lần đều vào nhật ký kiểm toán.
- **Việc dài chạy thành job** (id, trạng thái, tiến độ, huỷ được), không giữ cuộc gọi quá ~30 giây (OSMates ADR 0031).
- **Nội dung do bên ngoài cung cấp là dữ liệu không tin cậy:** mô tả tool là văn bản cố định; không đưa tên token, nhãn, ghi chú hay dữ liệu ADO vào mô tả tool hay chỉ dẫn hệ thống.
- **Kết quả tool văn bản trước,** chứa mọi id mà lệnh sau cần; schema tool đơn giản (object ở gốc, một kiểu mỗi node) để mọi client nhận.

## Đã triển khai (2026-12-08)

- `agent.sock` và `agent-token` (`0600`) trong thư mục host; token là cách xác thực người gọi trên macOS, thay cho chữ ký mã.
- `deskctl` làm MCP server qua stdio với ba tool (`focus_state`, `focus_command`, `audit_tail`), mô tả là văn bản cố định.
- **Lease thay cho profile:** mặc định agent chỉ đọc; người ở Mac bật ra lệnh theo thời hạn trong Settings › Agent. High vẫn hỏi từng lần, Top không cấp.
- Quyền theo từng agent và named pipe cho Windows chưa làm.
- **2026-12-22:** agent điều khiển cả ADO, Jira, thiết bị, âm thanh và cài đặt; xoá task không hỏi; lệnh dài thành job ([ADR 0033](0033-agent-controls-the-whole-app.md)).

## Phương án đã loại

- **Agent đi thẳng vào module hoặc đọc kho bí mật:** bỏ qua uỷ quyền và kiểm toán.
- **Dùng chung quyền với điện thoại:** hai loại tác nhân có mức tin cậy khác nhau; agent bị ảnh hưởng bởi nội dung không tin cậy.
- **HTTP cục bộ ngay từ đầu:** OSMates chỉ thêm sau khi có mô hình an toàn (ADR 0150 của họ); bắt đầu bằng stdio.
- **Chỉ dựa vào profile:** profile là bộ lọc trong tiến trình MCP, không ngăn một tiến trình khác của cùng người dùng gọi host. Ranh giới thật nằm ở host.

## Hệ quả

- Điện thoại và agent dùng chung mô hình `Principal` + quyền + kiểm toán; thêm tác nhân mới là thêm một adapter.
- Mọi hành động có tác dụng phụ phải qua `app`; module không có đường vào nào khác (kiểm bằng test kiến trúc về phụ thuộc crate).
- Cần giao diện host để cấp, xem và thu hồi quyền; cần nhật ký kiểm toán xem được.
- Chưa giải quyết: nhận diện client agent một cách đáng tin trên Windows/Linux (OSMates dựa vào chữ ký mã của macOS); xem [roadmap](../roadmap.md).

## Chưa kiểm chứng

- Cơ chế nhận diện tiến trình client trên Windows và Linux, và IPC cục bộ cho phép xác thực người gọi tương đương.
- Các chi tiết MCP (hai đời giao thức, task) lấy từ ADR của OSMates, chưa đối chiếu với đặc tả MCP gốc.
- OSMates là beta; thiết kế của nó là tham khảo chứ không phải bằng chứng đã chạy ổn lâu dài.
