# ADR 0018 — Kindle monitor: Mac vẽ sẵn ảnh, Kindle chỉ kéo và hiển thị

**Trạng thái:** Proposed. **Ngày:** 2026-12-09. Chỉ làm khi plugin tương tác của [ADR 0017](0017-kindle-panel.md) không đạt hiệu năng; nếu được chọn, nó thay phần tương tác của ADR 0017.

## Bối cảnh

Plugin KOReader vẽ giao diện bằng Lua trên Paperwhite 3, đồng hồ đếm từng giây. Trên máy thật, đồng hồ vẫn giật dù đã gộp request, tick theo đầu giây và dùng refresh `fast`. Nguyên nhân gốc là e-ink và CPU của Kindle, không phải mạng (log cho thấy request 0–1 s).

Cộng đồng jailbreak đã có một mẫu chung: server vẽ ảnh, Kindle tải ảnh và vẽ thẳng lên màn hình ([kindle-dash-v2](https://github.com/AlexPagnotta/kindle-dash-v2), [Kindle-Dashboard](https://github.com/t0saki/Kindle-Dashboard/blob/main/README-en.md), [kindle-screen](https://github.com/rushikesh3982/kindle-screen)).

## Quyết định (nếu được chọn)

- **Mac render PNG xám** đúng 1072×1448 từ cùng thiết kế `apps/kindle/mock/panel.html`; host phục vụ qua một route Read-only, vẫn HTTPS + token của panel.
- **Kindle chỉ chạy một script KUAL:** tải ảnh, vẽ bằng FBInk hoặc `eips`, ngủ. Không Lua, không layout trên thiết bị.
- **Cập nhật theo phút,** bỏ giây; flash toàn màn hình mỗi vài lần để xoá ghosting.
- **Bỏ nút lệnh và checkbox.** Muốn có chạm phải thêm vùng chạm riêng, ngoài phạm vi ADR này.
- **Giữ token riêng, thu hồi được,** chỉ Read; không nới lỏng sang HTTP thường như nhiều dự án mẫu.

## Hệ quả

- **Nhẹ và mượt hơn,** Kindle không còn gánh việc vẽ; thiết kế đổi chỉ cần sửa ở Mac.
- **Mất tương tác:** chuyển task hoặc bắt đầu phiên phải làm trên Mac hoặc điện thoại.
- **Cần renderer ở host,** việc mới: vẽ PNG từ state, tốn CPU Mac mỗi phút.
- **Chưa kiểm chứng:** FBInk trên firmware 5.16.2.1.1, độ trễ vẽ ảnh, pin khi Wi-Fi bật định kỳ. Làm prototype nhỏ (Mac render + script `eips`) trước khi viết code thật.
