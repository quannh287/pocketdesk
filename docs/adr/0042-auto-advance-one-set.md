# ADR 0042 — Tự chuyển pha tối đa một bộ 4 vòng

**Trạng thái:** Accepted, điều chỉnh [ADR 0020](0020-auto-advance-by-default.md). **Ngày:** 2026-12-29.

## Quyết định

- **Hết nghỉ dài thì chờ bấm:** `auto_next` chỉ tự chạy vòng kế khi vòng vừa xong không phải vòng thứ `ROUNDS_BEFORE_LONG`. Một bộ (25/5 × 4) khoảng 2 giờ 10 phút.
- **Tick trễ hơn `STALE_MS` (1 phút) sau hạn của giờ nghỉ thì chờ bấm:** máy ngủ dậy muộn coi như không có ai.
- Timer (đồng hồ bấm giờ) không đổi.

## Lý do

- ADR 0020 để phiên chạy tới khi người dùng dừng; một phiên bỏ quên chạy xuyên đêm ghi 40 vòng (16,9 giờ) và làm sai mọi số liệu.
- Trần sai số: máy thức mà bỏ quên dư tối đa ~100 phút; máy ngủ dư tối đa 1 vòng.

## Đã cân nhắc

- Tắt `auto_next` mặc định: chặt hơn nhưng mỗi vòng phải bấm, đúng thứ ADR 0020 muốn bỏ.
- Đo thời gian không chạm bàn phím/chuột: chính xác nhất nhưng cần code riêng cho từng nền tảng.
