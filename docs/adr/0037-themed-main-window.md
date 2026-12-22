# ADR 0037 — Cửa sổ chính trên Mac theo chủ đề màu, phiên focus đứng đầu trang Hôm nay

**Trạng thái:** Accepted. **Ngày:** 2026-12-22. Sửa phần giao diện của [ADR 0011](0011-macos-admin-window.md).

## Bối cảnh

- Cửa sổ chính dùng màu hệ thống: chủ đề người dùng chọn chỉ đổi màu nhấn, còn nền ám theo hình nền máy.
- Phiên focus là việc chính của app nhưng chỉ là một nút nhỏ trên toolbar; rời Hôm nay là mất đồng hồ.

## Quyết định

- **Nền theo token, đục hoàn toàn:** sidebar `ink`, trang và sheet `graphite`, thẻ `raise`. Control vẫn là native.
- **Thẻ phiên ở đầu Hôm nay** giữ đồng hồ, chế độ và nút bắt đầu; hai nút này rời toolbar của Hôm nay. Trang khác có đồng hồ thu nhỏ ở chân sidebar.
- **Thiết bị là một form,** không còn bảng và inspector: thường chỉ có một, hai máy.
- **Âm thanh là lưới ô bấm,** âm lượng chỉ hiện ở ô đang bật.

## Phương án đã loại

- **Cửa sổ trong suốt:** đã thử ở #89 và bỏ ở #91.
- **Vẽ lại control theo token:** mất hành vi native, thêm code phải nuôi.

## Hệ quả

- Màu chọn của sidebar khi đang có tiêu điểm bàn phím vẫn là màu nhấn của macOS; SwiftUI không cho đổi theo chủ đề lúc chạy.
- Trang mới dùng `pageSurface`, sheet mới dùng `sheetSurface`.
