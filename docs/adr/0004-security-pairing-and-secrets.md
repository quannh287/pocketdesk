# ADR 0004 — Bảo mật: ghép cặp, TLS ghim vân tay, bí mật nằm ở host

**Trạng thái:** Proposed (cần review bảo mật trước khi phát hành). **Ngày:** 2026-12-07.

## Bối cảnh

- App quản trị token và keystore: lộ dữ liệu là hậu quả nghiêm trọng.
- OpenDisplay không có TLS hay xác thực (tin mạng nội bộ); mức đó không đủ cho dự án này.

## Quyết định

- **Bí mật chỉ nằm ở host,** trong kho của hệ điều hành (Keychain, Credential Manager, Secret Service). Điện thoại không lưu bí mật.
- **Điện thoại chỉ thấy bản che** (masked). Xem giá trị thật là lệnh `reveal`:
  - host hiện hộp xác nhận native và người dùng đồng ý;
  - giá trị chỉ gửi trong một message `secret` có `expiresAt` ngắn (đề xuất 30 giây);
  - client không lưu xuống đĩa, xoá khỏi bộ nhớ khi hết hạn hoặc khi ứng dụng vào nền.
- **Host kiểm tra mọi lệnh từ điện thoại** (host có quyền từ chối) và ghi nhật ký kiểm toán (thiết bị, lệnh, kết quả, thời điểm).
- **TLS 1.3 hai chiều (mutual) trên mọi transport, kể cả USB,** dùng chứng chỉ tự ký và **ghim vân tay SHA-256** của đối phương. Một đường code duy nhất; tránh tin cáp vật lý.
- **Ghép cặp một lần bằng QR hiển thị trên host, điện thoại quét** (điện thoại luôn có camera, desktop thì không chắc).

## Phân tầng rủi ro lệnh từ điện thoại

Mỗi lệnh thuộc một tầng; quyền cấp theo thiết bị và theo tầng/lệnh, mặc định tắt, chỉnh trong app host.

| Tầng | Ví dụ | Yêu cầu |
|---|---|---|
| Đọc | xem state focus/control, danh sách bí mật đã che | Thiết bị đã ghép |
| Thấp | âm lượng, tắt tiếng, media, chọn task, pause | Quyền của thiết bị; không hỏi từng lần |
| Cao | khoá màn hình, ngủ, xoá, trả lời phê duyệt của agent | Quyền riêng; xác nhận trên host từng lần (agent bỏ được phần xác nhận bằng một công tắc trong Settings) |
| Tối cao | `reveal` bí mật | Quyền riêng; xác nhận trên host từng lần; giá trị hết hạn ngắn |

- **Phê duyệt của agent trả lời từ điện thoại:** chỉ cho tầng cao; `reveal` của agent vẫn chỉ duyệt được trên host. Đề xuất, cần review.
- **Định danh thiết bị** để cấp quyền là vân tay TLS đã ghim, không phải `hello.id` do client tự khai. `Grants` mặc định tắt; tầng Cao và Tối cao cần xác nhận trên host mỗi lần (đã cài trong crate `app`).
- **Danh sách lệnh theo tầng** chưa chốt hết; mỗi lệnh mới phải được xếp tầng trước khi thêm.
- **Client hiển thị theo `capabilities`** host gửi; client không tự quyết quyền, host kiểm lại mỗi lệnh.

## Ghép cặp (tóm tắt, chi tiết ở [flows](../flows.md))

1. Host sinh lời mời `{hostId, hostCertFp, token một lần, hết hạn}` và hiện QR.
2. Điện thoại quét, ghim `hostCertFp`, bật listener có cờ `pair=1`.
3. Host dial; hai bên chạy mutual TLS; điện thoại gửi `pair` kèm `proof = HMAC(token, phoneFp ‖ hostFp)`.
4. Host kiểm `proof` (chứng tỏ bên kia đã quét QR), ghim `phoneFp`, huỷ token; điện thoại kiểm chứng chỉ host trùng vân tay đã ghim từ QR.

## Hạn token và chống phát lại

- **Token sống 2 phút** (`INVITE_TTL_MS`) và **dùng một lần**: một `proof` đúng đốt nó, kể cả khi người dùng bấm từ chối sau đó.
- **`proof` sai chỉ tốn một lượt, không đốt lời mời** (`MAX_TRIES` = 5, sửa 2026-12-10). Quy tắc cũ — cháy ngay ở lần kiểm đầu tiên kể cả khi sai — là một lỗ DoS: mDNS không xác thực nên bất kỳ máy nào trong LAN cũng quảng bá được `pair=1`, được host dial trước, và đốt **mọi** QR người dùng mở; không phải "phiền" mà là chặn ghép cặp vĩnh viễn. Token là 128 bit ngẫu nhiên nên ngân sách lượt không phải thứ chặn vét cạn, nó chỉ chặn tiếng ồn. Host cũng không dừng ở endpoint sai nữa mà **đi tiếp sang candidate kế**, nên một máy lạ không đứng chắn trước điện thoại đã quét QR được.
- **Phát lại không dùng được:** `proof` gắn `phoneFp ‖ hostFp`, nên máy khác không dùng lại được; cùng máy cũng không, vì token đã cháy. Lời mời chỉ nằm trong RAM của host, khởi động lại là mất.
- **Cửa sổ ghép đóng ở cả hai đầu.** Host bỏ lời mời quá hạn trước khi dial và `redeem` kiểm lại lần nữa. Điện thoại tự hẹn giờ theo `expiresAt`: hết hạn thì xoá lời mời, thôi quảng bá `pair=1` và báo người dùng quét lại. Thiếu nhịp này, một QR đã quét mà không ai dùng sẽ để máy mở cửa ghép cặp vô hạn.
- **Host luôn hỏi người dùng** trước khi ghim `phoneFp`, kèm tên thiết bị và vân tay, và chỉ hỏi sau khi `proof` đúng — máy không có lời mời không bao giờ làm phiền người dùng.

## Hạn phiên

- **Một kết nối** hết hạn theo im lặng: không có gì trong 30 giây là đóng (`SILENCE`); ping 10 giây giữ nhịp.
- **Ghép cặp không tự hết hạn theo thời gian.** Đã cân nhắc và loại: hết hạn im lặng sẽ cắt điều khiển đúng lúc người dùng cần nhất, trong khi kẻ tấn công đã có khoá riêng của điện thoại thì vài ngày không đổi gì. Thu hồi là thao tác tường minh của người dùng ở mục dưới.
- **Một phiên tại một thời điểm.** Host dial lần lượt các endpoint và dừng ở máy đầu tiên nối được; máy khác chờ vòng sau. Protocol cho phép nhiều điện thoại, UI và quy tắc xung đột lệnh thì chưa — đây là hạn chế đã biết, không phải thiết kế đã chốt.

## Thu hồi

- **Quên một thiết bị** ở host: xoá vân tay, bỏ quyền, cắt phiên đang chạy ngay (`forget_device`).
- **Khoá mới** ở host: sinh chứng chỉ mới, quên mọi thiết bị cùng lúc, cắt phiên. Dùng khi mất điện thoại hoặc nghi khoá host đã lộ; mỗi máy phải quét lại QR.
- **Quên host ở điện thoại:** xoá vân tay host, ngừng nhận kết nối.
- Cả ba đều vào nhật ký kiểm toán.

## Phương án đã loại

- **Noise protocol:** gọn, nhưng thêm một giao thức nữa; TLS (`rustls`) đủ cho nhu cầu và có công cụ quen thuộc.
- **PIN ngắn không có QR:** yếu trước tấn công vét cạn và không mang được vân tay chứng chỉ.
- **Gửi toàn bộ bí mật trong `snapshot`:** lộ nhiều hơn mức cần; client bị đánh cắp là mất hết.

## Chưa kiểm chứng

- Thiết kế ghép cặp là đề xuất chưa được ai review; cần xem lại (đặc biệt cơ chế `proof`) trước khi phát hành. Lập luận về hạn token, phát lại và thu hồi đã ghi ở trên.
- **File bí mật một đường code** (2026-12-10): `agent-token`, `identity.json` và `panels.json` đều đi qua `store::write_private` / `store::read_private`. Ghi: file tạm tạo sẵn mode `0600` *trước* byte đầu tiên, vì `write` rồi mới `chmod` để lại một cửa sổ file đọc được bởi tiến trình khác cùng máy. Đọc: từ chối file có mode rộng hơn `0600` hoặc không thuộc user này — nếu không, kẻ tấn công cắm sẵn một `agent-token` là có luôn quyền điều khiển host. `identity.json` hỏng kiểu đó thì báo lỗi chứ không sinh khoá mới, vì sinh khoá mới là âm thầm huỷ ghép cặp mọi điện thoại.
- **Khoá host đã vào Keychain** (2026-12-08): `identity.json` chỉ còn `hostId`; chứng chỉ và khoá riêng nằm chung một mục trong login keychain, service `dev.pocketdesk.mac`. Để chung vì cert ở một nơi và key ở nơi khác có thể lệch nhau rồi chỉ hỏng lúc bắt tay TLS. Bản cài ký ad-hoc nên mỗi lần build lại là một binary khác, macOS có thể hỏi lại quyền đọc mục này.
- **Agent xoá hàng loạt** (2026-12-09): hỏi từng lệnh xoá làm việc dọn sprint mất hàng chục lần bấm, nên tầng Cao có hai lối gộp: một `batch` chứa `deleteTask` lên tầng Cao và chỉ hỏi một lần, và công tắc **Cho xoá task không hỏi lại** trong Settings › Agent (`Grant::unattended`) bỏ hẳn hộp thoại trong thời gian lease. Chỉ áp cho Cao và chỉ cho agent trên chính cái Mac đó; Tối cao vẫn luôn hỏi, và công tắc tắt theo lease.
- Thư viện TLS/QR phía mobile; việc iOS/Android cho phép tự ký chứng chỉ và ghim trong listener (cần thử).
