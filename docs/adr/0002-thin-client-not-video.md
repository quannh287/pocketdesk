# ADR 0002 — Điện thoại là thin client và bộ điều khiển từ xa, không stream video

**Trạng thái:** Accepted; module Focus được sửa bởi [ADR 0009](0009-phone-standalone-sources.md). **Ngày:** 2026-12-07.

## Bối cảnh

- Cần hiển thị tính năng của app lên điện thoại (focus timer; sau này quản trị bí mật).
- Có hai hướng: màn hình mở rộng bằng stream video, hoặc điện thoại nhận state và tự vẽ UI.

## Quyết định

- **Host giữ toàn bộ state** và logic; **điện thoại nhận `snapshot` và tự vẽ bằng UI native**, gửi lệnh cấp ứng dụng ngược lại.
- Điện thoại không giữ bí mật và không gọi dịch vụ ngoài (ADO, ...).
- **Điện thoại còn là bộ điều khiển từ xa của host** (âm lượng, media, và các điều khiển cơ bản khác; xem agent): module `control` gồm lệnh cấp ứng dụng như `volume.set`, không phải sự kiện chạm hay phím.
- **Mức rủi ro của từng lệnh điều khiển** và quyền tương ứng nằm ở [ADR 0004](0004-security-pairing-and-secrets.md).

## Vì sao không stream video

- Cần `CGVirtualDisplay` (API private của macOS, có thể hỏng sau bản cập nhật; OpenDisplay xác nhận điều này), và phần chụp/mã hoá video là API riêng của Apple nên Rust không giúp được.
- Chữ mờ vì nén, chạm phải đi vòng qua video, không offline.
- App quản trị bí mật: truyền toàn bộ màn hình làm lộ nhiều hơn mức cần; truyền state có kiểm soát cho phép che dữ liệu nhạy cảm (xem ADR 0004).

## Mirror video thật

- **Ngoài phạm vi.** Cần thì cài [OpenDisplay](https://github.com/peetzweg/opendisplay) chạy riêng (~6.8k sao, GPL-3.0); chỉ dùng repo gốc `peetzweg`, không dùng fork.
- **Không copy code OpenDisplay:** GPL-3.0 sẽ kéo repo này sang GPL. Chỉ học thiết kế (xem [references](../references.md)).

## Hệ quả

- Tính năng mới = thêm module và màn native tương ứng, không đụng tầng video.
- Chi phí: mỗi tính năng phải thiết kế state và UI riêng cho client; đổi lại UI sắc nét và an toàn hơn.
- Điều khiển hệ thống (âm lượng, khoá màn hình, ...) do native của từng host thực thi qua trait `SystemControl`; Rust chỉ quyết định lệnh nào được phép.
