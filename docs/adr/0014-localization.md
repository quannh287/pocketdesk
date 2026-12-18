# ADR 0014 — Mọi chữ hiển thị đi qua cơ chế i18n của nền tảng; tiếng Việt là ngôn ngữ nguồn duy nhất

**Trạng thái:** Accepted. **Ngày:** 2026-12-08.

## Bối cảnh

- Toàn bộ chữ trên Android, macOS và iOS đang viết cứng bằng tiếng Việt trong code UI, nên thêm ngôn ngữ thứ hai nghĩa là sửa từng file.
- Hiện chỉ cần một ngôn ngữ. Việc cần làm bây giờ là chuyển chữ ra khỏi code để sau này chỉ thêm bản dịch.

## Quyết định

- **Tiếng Việt là ngôn ngữ nguồn, chưa có ngôn ngữ thứ hai.** Thêm ngôn ngữ là thêm bản dịch, không sửa code.
- **Android:** `res/values/strings.xml` là bản mặc định (tiếng Việt). Khoá là snake_case theo màn hình, tham số dùng `%1$s`/`%1$d` chứ không nối chuỗi. Thêm ngôn ngữ bằng `values-<lang>/strings.xml`.
- **macOS và iOS dùng chung một String Catalog,** `apps/macos/Sources/FocusDesk/Localizable.xcstrings`, vì target iOS build từ cùng nguồn. Khoá là chính câu tiếng Việt (cách mặc định của Apple), nên `Text("…")`, `Label`, `Button` vốn đã là khoá cần dịch.
- **Chữ không phải `Text` literal thì dùng `String(localized:)`:** thuộc tính `String`, `NSAlert`, notification, tham số `value:`. Hàm helper nhận chữ thì khai báo tham số `LocalizedStringKey`, không dùng `String`, vì `Text(string)` là verbatim.
- **`scripts/i18n-sync.sh` làm mới catalog** từ trình biên dịch (cả macOS lẫn iOS Simulator). SwiftPM không tự trích chuỗi như Xcode. Script điền sẵn bản `vi` để `compile` luôn sinh `vi.lproj`.
- **App macOS** biên dịch catalog vào `Contents/Resources` trong `scripts/macos-app.sh` và đặt `CFBundleDevelopmentRegion` = `vi`. SwiftUI tra chuỗi trong `Bundle.main`, không phải bundle tài nguyên của SwiftPM.

## Phương án đã loại

- **Khoá tượng trưng trên Apple** (`focus.pause`): phải sửa mọi call site, trong khi SwiftPM không sinh symbol như Xcode. Khoá là câu tiếng Việt đọc được ngay trong code.
- **`bundle: .module` ở từng `Text`:** quên một chỗ là chỗ đó không dịch được, và target iOS không có `Bundle.module`.

## Hệ quả

- **Chưa làm:** thông báo lỗi tiếng Việt do lõi Rust phát ra (tới cả hai UI; [ADR 0025](0025-coded-errors-across-ffi.md) chuyển thành mã), chuỗi trong `Info.plist` (`NSLocalNetworkUsageDescription`), dữ liệu mẫu của chế độ demo. Làm khi thêm ngôn ngữ thứ hai.
- `apps/ios/Pocketdesk.xcodeproj` do `xcodegen` sinh và đã lệch khỏi `project.yml`; chạy lại `xcodegen` để nó nhận catalog.
- Hàm nhận `String` rồi đưa vào `Text` lọt khỏi i18n mà không báo lỗi biên dịch; chữ nào không thấy trong catalog sau `scripts/i18n-sync.sh` là chữ đó chưa được bắt.
