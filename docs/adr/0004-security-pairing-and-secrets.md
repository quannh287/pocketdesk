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
| Cao | khoá màn hình, ngủ, xoá, trả lời phê duyệt của agent | Quyền riêng; xác nhận trên host từng lần |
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

## Thu hồi

- Xoá thiết bị ở host: xoá vân tay, host ngừng dial.
- Quên host ở điện thoại: xoá vân tay host, ngừng nhận kết nối.

## Phương án đã loại

- **Noise protocol:** gọn, nhưng thêm một giao thức nữa; TLS (`rustls`) đủ cho nhu cầu và có công cụ quen thuộc.
- **PIN ngắn không có QR:** yếu trước tấn công vét cạn và không mang được vân tay chứng chỉ.
- **Gửi toàn bộ bí mật trong `snapshot`:** lộ nhiều hơn mức cần; client bị đánh cắp là mất hết.

## Chưa kiểm chứng

- Thiết kế ghép cặp là đề xuất chưa được ai review; cần xem lại (đặc biệt cơ chế `proof`, thời hạn token, chống phát lại) trước khi phát hành.
- Thư viện TLS/QR phía mobile; việc iOS/Android cho phép tự ký chứng chỉ và ghim trong listener (cần thử).
