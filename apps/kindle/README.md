# PocketDesk cho Kindle

Plugin KOReader biến Kindle Paperwhite đã jailbreak thành màn phụ Focus ([ADR 0017](../../docs/adr/0017-kindle-panel.md)).

1. **Jailbreak:** làm theo [kindlemodding.org](https://kindlemodding.org) (chặn OTA trước, rồi cài KUAL + KOReader).
2. **Cài plugin:** chép `pocketdesk.koplugin/` vào `/mnt/us/koreader/plugins/`.
3. **Ghép:** trên Mac, Thiết bị → Thêm Kindle, lưu `pocketdesk.json`, chép vào thư mục gốc Kindle (`/mnt/us/`).
4. **Dùng:** KOReader → menu Tools → PocketDesk. Cắm sạc khi để làm panel.

Test logic: `luajit apps/kindle/test_logic.lua`.
