Dr. Unslopovich's diagnosis
Verdict: Sheet thêm task tự mở bàn phím rồi giấu chính nút Lưu dưới nó, còn Undo của thao tác xoá được vẽ xanh-trên-kem ở 1.18:1 — màn hình đẹp và rất có bản sắc, nhưng chỗ nào cũng phải đoán.
Stack: Kotlin + Jetpack Compose Material 3 (compose-bom 2025.09), minSdk 31, Android phone only (arm64), Rust core qua UniFFI
Reviewed: Tasks (Task của tôi), Add/Edit sheet, Settings, Focus — chạy thật trên Samsung SM-A266B (1080x2340, density 450, theme Everforest, font_scale 0.9 và 2.0), cộng đọc code toàn bộ `apps/android/app/src/main`
Score: 14/24 Admitted  Task path 2 · Truth 2 · Native fit 3 · States 2 · Access 1 · Specificity 4
Performance: Not profiled. Hai lead tĩnh: `FocusScreen.kt:57` poll `hostNow()` mỗi 250 ms và `FocusScreen.kt:108` chạy `rememberInfiniteTransition` vĩnh viễn — cả hai nằm đúng trên màn hình giữ sáng cả pomodoro, tức là đi ngược mục tiêu tiết kiệm pin của goal 10b. Danh sách đã virtualize (`LazyColumn`) và `FocusState` dùng `by lazy`, nên phần list ổn.

Critical
- `TasksScreen.kt:267-303` Sheet thêm/sửa task là `Column` không cuộn, không `imePadding()`; `TasksScreen.kt:264` tự `requestFocus()` mở bàn phím ngay. Kết quả đo trên máy: nút "Thêm"/"Lưu" nằm hoàn toàn dưới bàn phím và không kéo tới được (ảnh `2026-12-08-1405-shots/06-edit-sheet.png` vs `07-sheet-nokb.png`). Người dùng phải tự đoán là bấm Back tắt bàn phím mới lưu được -> bọc nội dung trong `verticalScroll(rememberScrollState())` + `imePadding()`, hoặc ghim nút lưu vào đáy sheet ngoài vùng cuộn.
- `TasksScreen.kt:161` Snackbar dùng `containerColor = C.fg`, `actionColor = C.accent`. Tỉ lệ tương phản của chữ "Hoàn tác" trên nền đó: Everforest 1.18, Moss 1.19, Moonlit 1.32, Lumen 1.47, Kanagawa 1.56, Midnight 2.07 — sáu theme tối đều không đọc được (ảnh `2026-12-08-1405-shots/15-undo.png`). Đây là đường cứu duy nhất sau khi vuốt xoá -> đổi `actionColor` sang `C.graphite` (hoặc `C.ink`) trên nền `C.fg`, chỉ Paper mới hợp với accent.
- `TasksScreen.kt:95` `Row(Modifier.height(20.dp))` khoá cứng chiều cao hàng tóm tắt. Ở font_scale 2.0, "1 VIỆC · 1 ĐÃ CHỌN" và nút "Bỏ chọn" bị cắt ngang thân chữ (ảnh `2026-12-08-1405-shots/13-tasks-font2.png`); "Bỏ chọn" là lối thoát duy nhất khỏi chế độ chọn ngoài phím Back -> bỏ `height(20.dp)`, dùng `heightIn(min = 20.dp)`.
- `Theme.kt:36` + dùng khắp nơi: `fg3` làm chữ nội dung nhưng không đạt AA ở mọi theme. Trên `graphite`: 2.45 (Lumen) đến 3.54 (Everforest). Trên `ink` của màn Focus: 2.39 (Paper) đến 4.08 (Everforest) — và màn đó còn bị ép `screenBrightness = 0.35f` (`MainActivity.kt:61`). Nó đang gánh empty state (`TasksScreen.kt:119`), hàng task đã xong, header "ĐANG FOCUS", và toàn bộ hàng task chờ trên màn Focus (`FocusScreen.kt:151`) -> nâng `fg3` lên ngưỡng ≥4.5 trên `graphite`/`ink`, hoặc chuyển các chỗ là nội dung sang `fg2` (5.4–6.9, đạt).

Noticeable
- `FocusScreen.kt:105-114` Trạng thái kết nối trên màn Focus chỉ là một chấm đổi màu giữa `positive` và `accent`, không nhãn, không banner. Ở Everforest hai màu đó là `#83C092` và `#A7C080` — gần như cùng một màu xanh; người dùng mất kết nối giữa phiên sẽ không nhận ra -> thêm chữ cạnh chấm (tái dùng `link_lost`/`link_waiting`), hoặc đổi hình dạng chứ không chỉ màu.
- `SettingsScreen.kt:83,88` `link.name` (tên enum Kotlin) đổ thẳng vào UI: hàng Settings hiện "Danh sách trên Mac · Connected" (ảnh `2026-12-08-1405-shots/08-settings.png`). Chuỗi đã dịch `link_connected`/`link_lost`/`link_waiting` có sẵn và `HostPage` dùng đúng rồi -> dùng lại chúng; đây cũng là vi phạm quy tắc i18n trong AGENTS.md.
- `PocketCore.kt:157` Khi `source = Mac` và link rớt, chỉ `StartPill` bị khoá bằng `canSend`; mode tabs, vuốt xong/xoá, sheet sửa vẫn gọi `client?.send(...)` và im lặng rơi. Nút trông bấm được, bấm xong không có gì xảy ra, không toast -> khoá hoặc xếp hàng các lệnh ghi theo `canSend` giống `StartPill`, và nói ra khi không gửi được.
- `TasksScreen.kt:119` + `strings.xml:tasks_empty` Mac mất kết nối thì snapshot rỗng và màn hình nói "Chưa có task nào · Bấm + để thêm, hoặc chọn nguồn Mac trong Cài đặt" — đúng lúc người dùng *đang* ở nguồn Mac. Lỗi tải hiện ra thành empty state -> tách empty state theo nguồn và theo link; khi mất kết nối thì nói là mất kết nối, không mời thêm task.
- `TasksScreen.kt:169` FAB accent (hành động chính theo Material) đang dành cho "thêm task thủ công" — việc mà ADR 0010 nói là phụ — còn "Bắt đầu focus", hành động chính của app, phải long-press mới hiện ra (`TasksScreen.kt:163-167`). Người dùng lần đầu không có affordance nào cho việc chính -> cân nhắc đổi vai: FAB là bắt đầu focus khi đã có lựa chọn, hoặc để một gợi ý chọn task thấy được.
- `TasksScreen.kt:88-113` Phần chrome cố định (tóm tắt, tiêu đề, mode tabs, dòng gợi ý) chiếm ~25% chiều cao và không cuộn đi. Mode chọn một lần rồi thôi nhưng giữ một dải accent toàn chiều ngang vĩnh viễn, và "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" lặp lại định nghĩa Pomodoro ở mọi lần mở app -> cho tiêu đề cuộn theo list (`TopAppBar` co lại), bỏ dòng gợi ý hoặc chỉ hiện khi đổi mode.
- `FocusScreen.kt:100-102` Ba pill "Tạm dừng · Xong · Kết thúc" giống hệt nhau về màu, nền, trọng lượng; "Kết thúc" huỷ phiên đang chạy mà không xác nhận cũng không undo -> phân cấp lại (Tạm dừng là chính, Kết thúc là text button), hoặc xác nhận khi kết thúc giữa vòng.
- `FocusScreen.kt:65-66` Màn Focus đổi `dp.toSp()` nên nhãn, mode và đồng hồ *không* theo cỡ chữ hệ thống, trong khi tiêu đề task và pill thì có. Ở font_scale 2.0 kết quả là nửa màn hình phóng to, nửa kia đứng yên, và ba pill gần chạm mép phải (ảnh `2026-12-08-1405-shots/12-focus-font2.png`) -> giữ `dp.toSp()` cho riêng đồng hồ (có lý do: nó phải vừa khung), cho phần còn lại scale bình thường.

Minor
- `TasksScreen.kt:391` Chevron thu gọn nhóm: 20dp icon + 6dp padding = 32dp, dưới mức 48dp của Material. `TasksScreen.kt:98` “Bỏ chọn” còn nhỏ hơn (~24dp).
- `TasksScreen.kt:80-86` Khi đang chờ Undo, hàng bị ẩn nhưng bộ đếm đầu màn vẫn tính nó: list 0 dòng mà header nói "1 VIỆC".
- `AndroidManifest.xml:13` Không bật `android:enableOnBackInvokedCallback="true"`, nên predictive back của Android 13+ không chạy dù code đã dùng `BackHandler` đúng chỗ.
- `Widgets.kt:53` Thumb của scrollbar tính theo `firstVisibleItemIndex`, mà hàng cao thấp khác nhau nhiều (tiêu đề PBI 5 dòng vs task 1 dòng), nên nó nhảy.
- `TasksScreen.kt:119` Empty state chỉ có chữ, không có nút hành động.
- `SettingsScreen.kt:86` Header section "Mac" đứng ngay trên hàng cũng tên "Mac".

Waived
- `status-dot` ở `TasksScreen.kt:106` và `SettingsScreen.kt:148`: chấm mang trạng thái link thật và có banner/nhãn chữ đi kèm trên chính màn đó — là status, không phải trang trí.
- `status-dot` ở `TasksScreen.kt:226`: đó là số pomodoro đã xong, là dữ liệu.

Worth keeping
- Màn Focus ngang với đồng hồ kiểu odometer, drift chống burn-in, vòng chấm pomodoro: không app nào khác trông như vậy. Đây là bản sắc, đừng đụng vào khi sửa những cái trên.
- JetBrains Mono + bảy theme tay chọn, không có tí nào của template Material (không `Purple40`, không gradient, không icon trong ô bo góc).
- Material 3 thật: `SwipeToDismissBox`, `SegmentedButton`, `ListItem`, `ModalBottomSheet`, snackbar có Undo, `BackHandler` cho cả chế độ chọn lẫn Settings, edge-to-edge có inset đúng.
- `tid()` đặt test id + nhãn đọc màn hình ở một chỗ, phủ gần hết control.

Not checked
- Performance: chưa profile. Không có số về jank khi cuộn, khi gõ, hay khi recompose đồng hồ.
- Màn hình nhỏ (320dp) và tablet/foldable: app khoá portrait/landscape theo trạng thái, chưa thử ở kích thước khác.
- TalkBack: nhãn đã đọc trong code, chưa chạy thật để nghe thứ tự đọc và việc `tid()` gộp mô tả có nuốt mất meta của hàng không.
- Theme Paper (sáng) và các theme còn lại: chỉ đo tương phản bằng số, chỉ nhìn tận mắt Everforest.
- Luồng pairing (QR scanner của Play Services) và màn Host: máy đã ghép sẵn, không thử lại.
- Trạng thái mất kết nối trên thiết bị: Mac nối suốt buổi review; các phát hiện về link rớt suy ra từ code.
