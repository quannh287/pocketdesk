# ADR 0021 — Gộp SoundBar: Âm thanh và ghim cửa sổ thành module của app Mac

**Trạng thái:** Accepted. **Ngày:** 2026-12-17.

## Quyết định

- **Target `SoundKit`** (`apps/macos/Sources/SoundKit`, Swift 5 mode như `PocketHostFFI`, chỉ macOS) chứa mixer Background Sounds và phần ghim cửa sổ + làm tối, port từ app SoundBar.
- **Một engine Pomodoro:** `PinSession` không có đồng hồ; `HostModel` bám pha của snapshot `focus` (`focus` = tối, nghỉ = bỏ tối, hết phiên = gỡ overlay). Timer, vòng, thống kê ngày của SoundBar bỏ vì trùng lõi Rust ([ADR 0013](0013-local-analytics.md)).
- **UI mới:** trang sidebar **Âm thanh** và mục **Ghim cửa sổ** trong Cài đặt, theo token `DESIGN.md`. Menu bar riêng của SoundBar bỏ, đã có `MenuBarExtra`.
- **Liên kết:** `pocketdesk://sound/preset/<tên>|shuffle|stop`; `soundbar://preset/<tên>|shuffle|stop` giữ để Shortcut cũ không hỏng.

## Hệ quả

- **Không giữ git history** của repo SoundBar và **không chuyển dữ liệu**: preset người dùng tự lưu, mix đang nhớ và cài đặt ghim ở domain `local.soundbar` không sang app mới. Âm thanh đã tải (Application Support/SoundBar) vẫn dùng lại.
- Cấp lại quyền Ghi màn hình (tên cửa sổ) và Trợ năng (toàn màn hình) cho PocketDesk.app.
- Tên preset là tên riêng bằng tiếng Anh và là khoá của URL; không dịch.
- Nhật ký phiên ghim (`sessions.jsonl`) vẫn ghi vào Application Support/SoundBar, chưa có nơi đọc.
- Repo SoundBar cũ và formula Homebrew ngừng cập nhật; archive sau khi người dùng đồng ý.
