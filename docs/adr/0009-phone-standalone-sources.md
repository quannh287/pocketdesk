# ADR 0009 — Điện thoại chạy độc lập; Mac là một nguồn dữ liệu

**Trạng thái:** Accepted. **Ngày:** 2026-12-07. Sửa [ADR 0002](0002-thin-client-not-video.md) (chỉ cho module Focus) và [ADR 0008](0008-local-todo-instead-of-ado-sync.md).

## Bối cảnh

- App điện thoại hiện vô dụng khi chưa ghép Mac: màn đầu tiên là ghép cặp.
- Muốn app tự đứng được như một app todo + focus; Mac là thứ cộng thêm. Sau này có thể nối Google Tasks, Notion, Apple Reminders.

## Quyết định

- **Mỗi nguồn là một danh sách riêng, không gộp:** nguồn `Điện thoại` (cục bộ) và nguồn `Mac` (host đã ghép). Mỗi nguồn sở hữu task, lựa chọn và đồng hồ của nó; điện thoại hiện nguồn đang chọn, không trộn task giữa các nguồn.
- **Nguồn cục bộ chạy cùng lõi Rust:** `ffi` có `LocalEngine` = `App` + `FocusModule` + lưu `focus.json` trong thư mục app. Lệnh vẫn đi qua `App::dispatch` với `Principal::LocalUser`; snapshot cùng định dạng với host nên UI không đổi.
- **Đồng hồ thuộc nguồn:** focus task cục bộ thì đồng hồ chạy trên điện thoại; focus task của Mac thì đồng hồ chạy trên Mac như cũ.
- **Không ghép cặp vẫn dùng được:** app mở thẳng danh sách `Điện thoại`; ghép Mac nằm trong Cài đặt.
- **Chuyển task giữa nguồn (khi cần) là lệnh tường minh** (sao chép rồi xoá bên cũ), không đồng bộ ngầm.
- **Chỉ module Focus chạy độc lập.** `vault`, `control`, MCP vẫn cần host.

## Phương án đã loại

- **Một danh sách, sửa offline rồi gộp với Mac:** cần giải xung đột khi cả hai cùng sửa offline, dấu xoá, hai đồng hồ chạy song song. Tốn hơn mọi phần còn lại cộng lại; xem lại khi có nhu cầu thật.
- **Viết sẵn interface cho Google Tasks/Notion:** mô hình dữ liệu khác nhau (Google Tasks không có priority, Apple Reminders chỉ có trên iOS). Chốt interface khi làm nguồn ngoài đầu tiên; mỗi nguồn khai báo khả năng của nó.

## Hệ quả

- Điện thoại giờ giữ state (cho nguồn cục bộ); ADR 0002 vẫn đúng cho nguồn Mac.
- Dữ liệu cục bộ nằm trong bộ nhớ riêng của app; gỡ app là mất. Sao lưu/xuất chưa làm.
