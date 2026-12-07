# Design

Hệ thống thiết kế của Pocketdesk. Hiện chỉ **Lumen** chạy thật (`Color` extension đầu `Sources/FocusDesk/Views.swift`); các theme còn lại là bảng token đã chọn sẵn, chưa nối vào code.

## Nguyên tắc

- **Tối, ấm, ít màu.** Một accent duy nhất; còn lại là thang xám.
- **Màn focus nền đen AMOLED** (`ink`) ở mọi theme tối, để điện thoại tiết kiệm pin và đồng hồ là thứ duy nhất sáng.
- **Một font:** JetBrains Mono (OFL, kèm trong `Sources/FocusDesk/Resources`).
- **Liquid Glass có sẵn của macOS** cho nút và panel, không tự vẽ kính.

## Token

| Token | Vai trò |
|---|---|
| `ink` | Nền màn focus, nền overlay |
| `graphite` | Nền cửa sổ chính |
| `raise` | Card, hàng được chọn, banner lỗi |
| `fg` | Chữ chính, vòng Pomodoro đã xong |
| `fg2` | Chữ phụ, nhãn |
| `fg3` | Chữ mờ, viền, id task |
| `accent` | Vòng đang chạy, thumb của mode switch, link (Lumen: `amber`) |
| `positive` | Chấm trạng thái ổn (Lumen: `sage`) |
| `onAccent` | Chữ/icon đặt trên `accent` (hiện đang dùng `ink`) |

## Theme

| Token | **Lumen** (mặc định) | **Midnight** | **Moss** | **Paper** (sáng) |
|---|---|---|---|---|
| `ink` | `#000000` | `#000000` | `#000000` | `#F6F2E9` |
| `graphite` | `#0F1013` | `#0B0F1A` | `#0C110E` | `#FBF9F4` |
| `raise` | `#1A1B20` | `#151B2B` | `#151C17` | `#EFEAE0` |
| `fg` | `#ECE7DE` | `#E6EAF5` | `#E4EBE0` | `#1C1B18` |
| `fg2` | `#8E8A82` | `#8A93AD` | `#86918A` | `#6B665D` |
| `fg3` | `#55524D` | `#525A73` | `#4F5A53` | `#A39E94` |
| `accent` | `#FFB13B` amber | `#7AA2FF` periwinkle | `#B8E65A` lime | `#C26A00` burnt amber |
| `positive` | `#86B89D` sage | `#6FD3C0` teal | `#5FD6A0` mint | `#3F7D5E` forest |
| `onAccent` | `#000000` | `#000000` | `#000000` | `#FFFFFF` |

- **Midnight:** lạnh, hợp ban đêm và màn OLED; accent xanh thay amber.
- **Moss:** kiểu terminal, accent xanh chanh, dễ phân biệt với Lumen ngay từ vòng Pomodoro.
- **Paper:** theme sáng duy nhất, cho Mac dùng ban ngày. `ink` ở đây là nền sáng, nên **không** dùng `ink` làm chữ trên accent: dùng `onAccent`.

## Để đổi theme được cần sửa

- **Gom token vào một `Theme` struct** (9 field ở trên) và đưa qua `@Environment`; thay các `Color.fg`, `Color.amber`... rải trong `Views.swift`.
- **Lưu lựa chọn** bằng `@AppStorage` như các setting hiện có (`Key.org`...), thêm picker trong `SettingsView`.
- **Bỏ ba chỗ hard-code dark** trước khi bật Paper: `.preferredColorScheme(.dark)` (hai chỗ), `Color.white.opacity(0.07)` cho đường chia, và `.tint(.white).foregroundStyle(.black)` ở nút bắt đầu.
- **Đổi `Color.ink` làm chữ trên accent** (check mark, thumb mode switch) sang `onAccent`.

## Chưa kiểm chứng

- Chưa đo contrast WCAG cho các theme mới, nhất là `fg3` trên `graphite` và `accent` của Paper.
- Chưa xem thật trên màn Android 4:3 và Liquid Glass với nền sáng.
