# ADR 0029 — Module `sound` trong lõi Rust: host phát, client điều khiển

**Trạng thái:** Accepted. **Ngày:** 2026-12-19. Nối tiếp [ADR 0022](0022-soundbar-merged.md).

## Bối cảnh

- Âm thanh (mixer Background Sounds, tiếng tích tắc) chỉ chạy trên Mac, điều khiển ở cửa sổ Focus.
- Điện thoại nối vào thì cửa sổ Focus trên Mac đóng, nên lúc đó không còn chỗ đổi nhạc.
- Sau này có host Windows/Linux, mỗi host phát bằng thư viện riêng.

## Quyết định

- **Lõi giữ state và lệnh, không phát âm thanh.** Module `sound` trong `pocketdesk-host`: lệnh client hợp lệ được chuyển cho app host qua `HostEvent::SoundCommand {action, args}`, app phát rồi `report` lại.
- **Snapshot là gương do host báo:** `available` (false tới khi app báo lần đầu), `playing`, `preset`, `presets`[], `master`, `hushed`, `tick`, `hushOnBreak`. `rev` chỉ tăng khi bản báo khác bản cũ.
- **Lệnh Low:** `play {preset}`, `stop`, `shuffle`, `setMaster {level 0..1}`, `setTick {on}`, `setHush {on}`. **`report` là Top**: chỉ app trên máy host được nói cái gì đang phát.
- **Không có callback trait FFI mới.** Dùng lại `HostListener` có sẵn; client nhận kết quả qua snapshot như mọi module ("chờ host xác nhận").
- **Mac:** `HostModel.runSound` thực thi lệnh trên `Mixer`/`Ticker`; `reportSound` gửi gương sau 300 ms yên lặng, bỏ qua khi không đổi.
- **Client khai báo feature `sound`** mới nhận snapshot; `available: false` thì ẩn điều khiển.
- **Điện thoại:** pill Âm thanh cạnh đồng hồ ở màn Focus, chỉ khi nguồn là Mac và đang nối. Android mở bottom sheet (`SoundSheet.kt`), iOS mở popover (`PocketSound.swift`); kéo âm lượng chỉ gửi một `setMaster` khi thả tay.

## Phương án đã loại

- **Stream audio từ host sang điện thoại:** tốn pin và băng thông, có độ trễ, ngược [ADR 0002](0002-thin-client-not-video.md).
- **Mixer riêng trên điện thoại đồng bộ với Mac:** hai nguồn sự thật, dễ phát trùng.
- **Callback trait `SoundSink` qua BoltFFI:** thêm một bề mặt FFI để làm việc mà event có sẵn đã làm được.
- **Chuyển bảng preset sang Rust ngay:** chỉ có một host; làm khi có host thứ hai.

## Hệ quả

- Mỗi `report` là một dòng audit (`local sound report`); khử trùng nên chỉ ghi khi thứ client thấy thật sự đổi.
- Phone chạy độc lập ([ADR 0009](0009-phone-standalone-sources.md)) không có module này; tiếng tích tắc cục bộ trên điện thoại là việc riêng, chưa làm.
- Host khác (Windows/Linux) chỉ cần nghe `SoundCommand` và gọi `report`.
- iOS chưa nối engine Rust nên `PocketModel.sendSound` là bản mô phỏng tại chỗ, như các lệnh `focus` khác của nó.
