# PocketDesk cho Kindle

Plugin KOReader biến Kindle Paperwhite đã jailbreak thành màn phụ Focus ([ADR 0017](../../docs/adr/0017-kindle-panel.md)).

1. **Jailbreak:** làm theo [kindlemodding.org](https://kindlemodding.org) (chặn OTA trước, rồi cài KUAL + KOReader).
2. **Cài plugin:** chép `pocketdesk.koplugin/` vào `/mnt/us/koreader/plugins/`.
3. **Font:** chép `JetBrainsMono-Regular.ttf`, `-Medium.ttf`, `-Light.ttf` ([JetBrains Mono](https://github.com/JetBrains/JetBrainsMono/releases), bản tĩnh) vào `/mnt/us/koreader/fonts/`; thiếu thì dùng font mặc định của KOReader.
4. **Ghép:** cắm Kindle vào Mac qua USB, rồi Thiết bị → Thêm Kindle; app tự ghi `pocketdesk.json` vào thư mục gốc Kindle (`/mnt/us/`). Không thấy Kindle thì app hỏi chỗ lưu để chép tay.
5. **Lối tắt (tuỳ chọn):** chép `kual/pocketdesk/` vào `extensions/` của Kindle; KUAL sẽ có mục **PocketDesk** mở thẳng panel.
6. **Dùng:** KUAL → PocketDesk, hoặc KOReader → menu Tools → PocketDesk. Cắm sạc khi để làm panel.

Font JetBrains Mono và `"seconds": false` (tắt giây) là tuỳ chọn.

Test logic: `luajit apps/kindle/test_logic.lua`.
