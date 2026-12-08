# ADR 0013 — Analytics chỉ nằm trên máy, lịch sử focus trong `focus.json`

**Trạng thái:** Accepted. **Ngày:** 2026-12-08.

## Bối cảnh

- App đã dùng được hằng ngày nhưng không có số nào để quyết định xây gì tiếp: 25 phút có hợp không, Pomodoro hay Timer được dùng nhiều hơn, action nào chưa ai gọi.
- `audit.jsonl` đã ghi mọi lệnh (`ts, principal, module, action, outcome, detail`; `detail` chỉ có khi outcome không tự nói được nguyên nhân, và không bao giờ chứa args) vì mọi side effect đi qua `App::dispatch`, nhưng chưa ai đếm nó và điện thoại chạy độc lập thì dùng `NoAudit`.
- Focus không lưu lịch sử nào có ngày giờ: `pomodoros` và `completed_work` chỉ là tổng lũy kế theo task.
- Kết nối (`Connected`/`Disconnected`/`Error`) không phải lệnh nên không để lại dấu vết nào.

## Quyết định

- **Không có SDK analytics, không có kết nối ra ngoài.** Dự án no-cloud (ADR 0003) và app một người dùng; số liệu nằm cạnh dữ liệu, trong thư mục dữ liệu của host hoặc của app điện thoại.
- **Lịch sử focus nằm trong `focus.json`,** là `history: Vec<FocusRun>` của `Persisted`. Mỗi `FocusRun` là một khoảng focus liên tục trên một task; `seq` nhận diện vòng nên tạm dừng cắt record chứ không cắt vòng.
- **Ghi ở `FocusModule::settle`,** điểm duy nhất mọi đường đi đều qua khi cộng thời gian focus. Không rải ra từng action.
- **Kích thước có trần cứng:** tối đa `HISTORY_MAX` = 2000 run thô (đo được ~125 byte/run, tức trần khoảng 250 KB và chừng 4 tháng dùng nhiều), phần tràn gộp vào `daily` theo ngày UTC. `focus.json` được ghi lại toàn bộ mỗi lần `rev` đổi, nên không có trần thì mỗi thao tác là một lần serialize cả lịch sử từ đầu.
- **Không đưa lịch sử hay số liệu vào `View`.** Snapshot đi qua dây mỗi lần state đổi. Mac đọc số qua `Module::query` — một hook read-only, không có message protocol nào chạm tới, không ghi kiểm toán.
- **Chỉ macOS hiển thị.** Android và iOS thu thập nhưng không có màn thống kê.
- **Điện thoại chạy độc lập đẩy lịch sử lên Mac khi nối:** action `focus.importHistory` (`Tier::Low`), watermark `exported_to` ở phía điện thoại, host khử trùng theo `(from, seq)` nên gửi lại là vô hại. **Host tự đặt `src = "device"`,** không tin trường điện thoại gửi.
- **`FileAudit` chuyển sang crate `app`** và điện thoại chạy độc lập dùng nó: ở đó nó là nhật ký dùng app, không phải nhật ký bảo mật.
- **Sự kiện phiên vào `audit.jsonl`** ngay trong `Inner::emit`, nên mọi nơi phát event đều được ghi mà không phải nhớ gọi thêm.

## Phương án đã loại

- **PostHog hoặc SDK tương tự:** thêm một kết nối ra ngoài phải khai trong `PRIVACY.md` và cho tắt, đổi lại dữ liệu mà một người dùng tự đọc được từ file.
- **File `focus-history.jsonl` riêng, append O(1):** đúng hơn về chi phí ghi, nhưng phải kéo I/O vào module vốn thuần. Trần cứng giữ chi phí ghi đủ nhỏ, nên chưa cần.
- **SQLite:** không có truy vấn nào cần nó; cả kho vừa trong một file JSON dưới trần đã đặt.
- **Đẩy cả `audit.jsonl` của điện thoại lên Mac:** chưa có câu hỏi nào cần nó.

## Hệ quả

- `stats` fold O(history) nên chỉ chạy khi mở trang Thống kê, không chạy mỗi snapshot.
- Múi giờ do người xem truyền vào (`focusStats(tzMs:)`): lõi không có múi giờ nào của riêng nó.
- `daily` khoá theo ngày UTC, chấp nhận lệch với ngày địa phương vì chỉ dữ liệu cũ hơn cửa sổ thô mới rơi vào đó.
- Lịch sử trước ADR này không có; `focus.json` cũ vẫn load được nhờ `#[serde(default)]`.
