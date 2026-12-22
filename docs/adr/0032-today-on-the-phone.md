# ADR 0032 — Hôm nay, Tuần và thói quen trên điện thoại

**Trạng thái:** Accepted; Android đã làm, iOS có UI nhưng còn chạy với lệnh giả. **Ngày:** 2026-12-22. Nối tiếp [ADR 0030](0030-areas-today-and-office-hours.md) và [ADR 0031](0031-habits.md). Sửa [ADR 0010](0010-todo-item-fields.md): nút nổi, vuốt trái và nhấn giữ để chọn trên Android; chạm để chọn và vuốt trái trên iOS. [ADR 0015](0015-focus-mode-chosen-at-start.md) giữ nguyên.

## Bối cảnh

- **Điện thoại chưa biết dự án, ngày dự định và thói quen,** dù snapshot từ Mac đã gửi đủ. Task của dự án tạm dừng vẫn hiện.
- **Chip T2–T5 trên Android suy từ P1–P4,** nên khác ngày trên board Mac và thứ Sáu không có chip.
- **Khi Mac focus một thói quen,** điện thoại ghi "Hết task trong phiên này".

## Quyết định

### Điều hướng

- **Hai mục ở thanh dưới: Hôm nay (mặc định) và Tuần.** Không có mục Danh sách riêng: chip `Tất cả` trong Tuần giữ cây hai cấp và mục `Đã xong` hiện có.
- **Hôm nay theo luật của ADR 0030:** `Đang làm n/3`, rồi hàng chờ theo dự án, gồm việc trễ; chỉ hiện task lá.
- **Tuần chọn một ngày rồi xem theo dự án,** với chip T2–CN lấy từ ngày hiệu lực, nút ‹ › đổi tuần, thêm `Chưa xếp` và `Tất cả`. Lưới dự án × ngày của Mac quá rộng cho màn dọc.
- **Dự án tạm dừng** chỉ còn trong `Tất cả` và ô tìm.
- **Bộ lọc Văn phòng/Ở nhà** tính theo giờ của điện thoại. Lựa chọn tay chỉ nằm trên máy đó, tới lần chuyển khung kế tiếp.
- **Nguồn và trạng thái kết nối** chuyển từ chip xuống dòng phụ dưới tiêu đề, chạm để mở Cài đặt; chỗ trống dành cho nút thêm.
- **Đang focus thì app chỉ hiện màn Focus,** như hiện nay. Muốn chen việc khác hay ghi nhanh thói quen thì làm trên Mac hoặc kết thúc phiên.

### Thao tác

- **Chạm vòng tròn** đưa việc vào hoặc ra khỏi `Đang làm` (`toggleSelected`; dòng cha trong `Tất cả` dùng `toggleGroup`). Chạm tên việc mở trang sửa, trên cả Android và iOS. Bỏ chế độ chọn bằng nhấn giữ, vì `Đang làm` tồn tại lâu dài.
- **Hai loại vòng tròn, như Mac:** nét đứt là "đưa vào Đang làm", nét liền ở thói quen là "đánh dấu xong".
- **Vuốt phải là xong, vuốt trái là dời sang ngày sau.** Xoá chuyển vào trang sửa; xoá task của Mac vẫn cần xác nhận trên Mac. Dòng cha không có vuốt trái, vì các con có thể có ngày riêng.
- **"Ngày sau" tính từ hôm nay hoặc ngày của việc, lấy ngày muộn hơn:** việc văn phòng sang ngày làm việc kế tiếp, việc khác sang ngày liền sau. Thông báo ghi rõ ngày đích.
- **Dời ngày cũng đưa việc ra khỏi `Đang làm`:** gửi `editTask` trong một `batch`, rồi `toggleSelected` nếu việc đang được chọn. Đây là hai lệnh rời; một lệnh hỏng thì lệnh kia vẫn có hiệu lực.
- **Mỗi lần vuốt chỉ gửi một lượt:** khoá dòng tới khi có snapshot mới hoặc lệnh bị từ chối, vì `SwipeToDismissBox` có thể xác nhận hai lần và `toggleSelected` gọi lặp sẽ đưa việc trở lại.
- **Hoàn tác cho cả hai chiều vuốt** trả lại `plannedOn` riêng (kể cả `null`), `state` cũ và `Đang làm`, bằng `editTask` với `rev` mới nhất. Không dùng `completeTask on:false`, vì lệnh đó luôn đặt `New`.
- **Nút nổi chỉ để focus,** hiện ở cả hai mục khi `Đang làm` có việc: chạm chạy Pomodoro, giữ chạy Timer.
- **Nút thêm ở hàng tiêu đề gán sẵn ngày đang xem:** Hôm nay gán hôm nay, Tuần gán ngày đang chọn, `Chưa xếp` và `Tất cả` để trống.
- **Trang sửa** có thêm ngày dự định (bộ chọn ngày của hệ thống) và dự án. Đưa task con về `Chưa xếp` khi cha có ngày thì theo luật `batch` của ADR 0030.
- **Hết giờ văn phòng mà còn việc** thì đề nghị dời sang ngày làm việc sau, như Mac. Xếp lại việc trễ hàng loạt và gợi ý tạo dự án chỉ có trên Mac.

### Thói quen

- **Một dòng trong Hôm nay vào ngày có buổi hoặc cần bù,** với `+1`/`−1` nếu tính theo số lượng, Xong, Focus và Bỏ qua buổi bù.
- **Màn Focus đọc `currentHabit`:** hiện tên, chỉ tiêu và số buổi trong tuần. Không có nút Xong, như Mac; `Kết thúc` hỏi xác nhận như khi focus task.
- **Tạo và sửa dự án, thói quen, giờ văn phòng chỉ làm trên Mac.** Chưa có thông báo nhắc thói quen.

### Dữ liệu

- **Không đổi protocol:** các lệnh cần dùng đều đã có, tier Low (riêng `deleteTask` là High như cũ).
- **Luật Hôm nay viết một lần trong lõi Rust:** hàm thuần nhận snapshot, ngày giờ địa phương và bộ lọc của máy đang xem, trả về làn, ngày hiệu lực, thói quen đến hạn và khung giờ. `ffi` mở hàm này cho Android; hàm chạy trên máy nên mất kết nối vẫn dùng được.
- **`AreaState.swift` giữ nguyên trong đợt này.** Rust và Swift chạy chung một bộ ca trong `core/testvectors`; chuyển Swift sang hàm của lõi là việc sau.
- **`areas` vắng hoặc rỗng** (nguồn Điện thoại, Mac bản cũ) thì Hôm nay là danh sách phẳng, ẩn bộ lọc nơi làm, và thêm nhóm `Chưa xếp` ở cuối. Thiếu nhóm này thì task cũ trên điện thoại, vốn chưa có ngày, sẽ biến mất khỏi màn mặc định.
- **Mất kết nối Mac** thì vẫn xem được snapshot cuối; lệnh ghi bị từ chối kèm thông báo như hiện nay, không xếp hàng chờ gửi.

## Thứ tự làm

- **Đợt 1, luật và dữ liệu:** hàm trong lõi, bộ ca chung, FFI, `Model.kt`. Thêm `core/testvectors/**` vào bộ lọc `macos` của `ci.yml`, nếu không đổi bộ ca sẽ không chạy test Swift.
- **Đợt 2, Android Hôm nay và Tuần:** dùng lại dòng task, vuốt và trang sửa trong `TasksScreen.kt`.
- **Đợt 3, Android thói quen:** dòng ghi nhanh và màn Focus.
- **Đợt 4, iOS:** dùng `AreaState.swift` và `PocketModel.send` tại chỗ; chạy thật phải chờ nối lõi Rust vào app iOS.

## Phương án đã loại

- **Lưới tuần cuộn ngang như Mac:** mỗi lúc chỉ thấy một phần, và kéo thả tranh với cử chỉ cuộn.
- **Ba mục, có Danh sách riêng:** gần trùng với Tuần khi chọn `Tất cả`.
- **Giữ vuốt trái là xoá:** dời ngày là việc hằng ngày, còn xoá thì hiếm.
- **Đưa sẵn làn của Hôm nay vào snapshot:** kết quả phụ thuộc ngày giờ và bộ lọc của từng máy, nên một snapshot chung không đúng cho mọi client.
- **Viết lại luật bằng Kotlin:** thêm một bản phải giữ khớp, trong khi Android đã gọi lõi qua FFI.
- **Tạo thói quen trên điện thoại ngay đợt này:** thêm nhiều màn nhập liệu cho việc hiếm làm.

## Hệ quả

- Người đang quen vuốt trái để xoá sẽ dời nhầm việc sang ngày sau; Hoàn tác bù cho lỗi này.
- Ai chỉ dùng nguồn Điện thoại thì chưa có dự án và thói quen.
- Luật có hai bản (Rust và Swift) tới khi Mac và iOS chuyển sang hàm của lõi; đổi luật phải sửa cả hai và bộ ca chung.

## Kiểm chứng

- **Luật:** `core/testvectors/today.json` chạy ở Rust, Kotlin và Swift.
- **Android:** thử trên máy ảo API 34 với nguồn Điện thoại: lọc nơi làm, vuốt hai chiều và Hoàn tác, đổi tuần, đổi ngày và dự án, thói quen, dời việc sau giờ văn phòng.
- **iOS:** bản build cho Simulator dịch được; xem các màn và chạy các lệnh giả qua Mac Catalyst với khung cỡ điện thoại.

## Chưa kiểm chứng

- Android nối với Mac thật, máy thật, TalkBack.
- Cử chỉ vuốt và VoiceOver trên iPhone hoặc Simulator.
