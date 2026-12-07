# ADR 0005 — Phiên bản hệ điều hành tối thiểu

**Trạng thái:** Accepted. **Ngày:** 2026-12-07.

## Quyết định

| Nền tảng | Tối thiểu | Ghi chú |
|---|---|---|
| macOS (host) | 26.0 | Giữ `.macOS("26.0")` |
| iOS (client) | 18.0 | Máy thật: iPhone 11, iOS 18 |
| Android (client) | `minSdk` 31 (Android 12) | Máy thật: Pixel 6a, Android 15 (API 35) |
| Windows, Linux (host) | chưa chốt | Quyết khi bắt đầu từng nền tảng |

## Liquid Glass

- API (`glassEffect`, `GlassEffectContainer`, `.glass`, `.glassProminent`) chỉ dùng trong `if #available(iOS 26, macOS 26, *)`; nhánh else dùng `.ultraThinMaterial`, `.bordered`, `.borderedProminent`.
- Đã thực hiện trong commit `9f2fda4`: helper `glassCapsule()`, `glassButton(prominent:)` và `GlassGroup` cuối `Views.swift`. Compiler không báo API nào khác cần iOS cao hơn 18.
- Máy iOS 18 chạy nhánh dự phòng; nhánh này mới được kiểm qua build, chưa xem tận mắt (máy chưa có runtime iOS 18 cho simulator).

## Android

- Compose cần tối thiểu API 21; đặt 31 (bản Pixel 6a ra mắt) để khỏi viết nhánh tương thích cũ. Số 31 là lựa chọn của dự án, có thể hạ.

## Chưa kiểm chứng

- iOS 26 là bản tối thiểu của Liquid Glass (trang Apple đọc được chỉ trả về tiêu đề; cần đối chiếu mục Availability của `glassEffect`).
- iPhone 11 có lên được iOS 26 hay không.
- Chưa có app target Xcode; SwiftPM chỉ build ra file thực thi, muốn cài lên iPhone thật cần tạo app target.
