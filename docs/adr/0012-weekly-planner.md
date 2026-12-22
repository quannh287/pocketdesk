# ADR 0012 — Màn "Tuần": xếp task vào ngày và khung giờ theo nguồn

**Trạng thái:** Superseded bởi [ADR 0030](0030-areas-today-and-office-hours.md). **Ngày:** 2026-12-08. Liên quan [ADR 0008](0008-local-todo-instead-of-ado-sync.md), [ADR 0009](0009-phone-standalone-sources.md), [ADR 0010](0010-todo-item-fields.md), [ADR 0011](0011-macos-admin-window.md).

## Ý tưởng

- **Vấn đề:** sau khi kéo task từ ADO về, chưa có chỗ quyết định tuần này làm gì, ngày nào, khung giờ nào. Danh sách Tasks chỉ trả lời "có gì", không trả lời "khi nào".
- **Màn "Tuần" trên app Mac:** kéo task từ backlog vào ô (ngày × khung giờ). Mỗi khung giờ thuộc một ngữ cảnh và chỉ nhận task từ những nguồn đã khai báo.
- **Ví dụ:** khung "Office" T2–T6 09:00–17:00 nhận task nguồn ADO công ty; khung "Home" T2–T6 20:00–22:00 nhận task nguồn Mac (việc cá nhân, Pocketdesk).

## Bằng chứng (đã tìm trên mạng)

- **Xếp "khi nào, ở đâu" có hiệu quả:** meta-analysis 94 thử nghiệm cho d = 0,65 ([Gollwitzer & Sheeran 2006](https://psycnet.apa.org/record/2007-19538-002)); bản mới 642 thử nghiệm cho hiệu ứng nhỏ hơn, d = 0,27–0,66 tuỳ định dạng và động lực ([tóm tắt](https://goalsandprogress.com/implementation-intentions-research/), nguồn thứ cấp). Đây là bằng chứng mạnh nhất, nhưng cho việc đặt kế hoạch cụ thể, không riêng time-blocking.
- **Gom theo nguồn giảm chuyển ngữ cảnh:** "attention residue" ([Leroy 2009](https://www.researchgate.net/publication/46489122_Why_is_it_so_Hard_to_do_My_Work_The_Challenge_of_Attention_Residue_when_Switching_Between_Work_Tasks)): bỏ dở task này thì chú ý còn kẹt ở task cũ khi sang task mới. Việc "gom task để giảm chuyển" là suy diễn của các blog, bài gốc không thử.
- **Khung giờ được bảo vệ có tác dụng nhẹ:** thử nghiệm ngẫu nhiên của Microsoft ([CHI 2023](https://www.microsoft.com/en-us/research/publication/focused-time-saves-nine-evaluating-computer-assisted-protected-time-for-hybrid-information-work/)): tự báo hiệu suất và mức đắm chìm cao hơn, làm ngoài giờ ít hơn; mẫu nhỏ, một công ty, tự báo cáo.
- **Chưa có thử nghiệm đối chứng cho riêng time-blocking.** Các số kiểu "làm được nhiều hơn 53%" trên blog không truy được nguồn gốc; không dùng.
- **Ngữ cảnh theo địa điểm đã lỗi thời:** GTD `@home`/`@office` kém hữu ích khi làm ở đâu cũng được ([GTD forum](https://forum.gettingthingsdone.com/threads/rethinking-contexts.11142/), [PCWorld](https://www.pcworld.com/article/225176/context_tags.html)). Ngữ cảnh còn giá trị khi là người, công cụ, năng lượng. Vì vậy khung giờ gắn với **nguồn**, không gắn với địa điểm.
- **Kế hoạch cứng dễ vỡ:** họp trễ hoặc việc gấp làm cả ngày lệch, rồi người dùng bỏ luôn lịch ([Chaser](https://www.trychaser.com/blog/time-blocking), blog). Cách chữa thường gặp: chừa khoảng 25% đệm, coi lịch là hướng dẫn, rà lại hằng ngày.
- **Planning fallacy:** sinh viên ước 33,9 ngày, thực tế 55,5 ngày ([Buehler 1994](https://en.wikipedia.org/wiki/Planning_fallacy)); nên đo hệ số riêng từ dữ liệu thật thay vì tin ước lượng.

## Quyết định đề xuất

- **Kế hoạch là lớp phủ, không phải field của task:** `plan.json` lưu `Placement {date, blockId, source, taskId, order}`. Không đụng `WorkItem`/`rev`, không phải field ADO, nên không trái ADR 0010 (đã loại ngày/giờ khỏi task); sống sót khi đồng bộ ADO thay danh sách. Task biến mất khỏi nguồn thì hiện mờ là "mồ côi", không xoá.
- **Không gộp danh sách:** màn Tuần chỉ là một *view* chéo nguồn; mỗi nguồn vẫn là danh sách riêng (ADR 0009).
- **Khung giờ là mẫu tuần:** `Block {name, days, start, end, sources}`, sửa được từng ô theo ngày. Xếp theo khung (ngày × khung), không theo phút, để họp trễ không làm vỡ cả ngày.
- **Nguồn của khung là cảnh báo mềm, không chặn:** thả task sai nguồn thì hiện nhãn, vẫn cho thả.
- **Sức chứa:** `remaining = estimate − completed_work` (đã có, ADR 0010) so với độ dài khung trừ 25% đệm. Thanh tải đổi màu khi quá; task chưa ước lượng bị gắn cờ, không tính 0 im lặng.
- **Nối Focus:** nhấn task trong khung "hiện tại" để bắt đầu Pomodoro; thời gian focus tự cộng vào `completed_work` như hiện nay.
- **Đo hiệu quả bằng dữ liệu của chính mình:** cuối tuần so kế hoạch với số vòng thực tế (module Stats/history đang làm) và hiện hệ số ước lượng riêng. Không có số này thì không biết tính năng có đáng giữ.
- **Chỉ macOS ở bản đầu;** state ở host nên điện thoại xem "Hôm nay" được về sau.

## Thứ tự làm

- **Tiền đề:** `ado` đang là crate rỗng và `Store` Swift đã bỏ (ADR 0011), nên "sync ADO về" chưa tồn tại. Cần `source` trên task (ADR 0010 hoãn tới lúc có nguồn ngoài đầu tiên) và kéo ADO **một chiều** (WIQL sprint hiện tại, gán cho mình).
- **Bước 1:** lớp phủ `plan` (trong crate `focus`, tái dùng persist/audit/`Module::query`) + trang Tuần trên task cục bộ; không phụ thuộc ADO.
- **Bước 2:** trang "Hôm nay" + nối Focus + kế hoạch so với thực tế.
- **Sau:** xem "Hôm nay" trên điện thoại; ghi ngược lên ADO (chỉ khi cần).

## Câu hỏi mở

- **Kéo ADO một chiều đủ chưa,** hay cần ghi ngược `Completed Work`/`State` ngay (roadmap bước 3)?
- **Task chưa ước lượng** tính bằng bao nhiêu: 1 pomodoro, hay bắt buộc nhập?
- **Cuối ngày task dở:** tự dời sang khung kế, hay chỉ hiện nút "Dời" (đề xuất: nút, không tự động, tránh cảm giác thất bại)?
- **Cuối tuần/ngày nghỉ:** hiện sẵn hay ẩn?
- **Có đọc lịch họp** (Calendar) để trừ khỏi sức chứa không? Đề xuất: chưa.

## Phương án đã loại

- **Xếp theo giờ-phút cụ thể (kiểu Google Calendar):** vỡ khi bị chen ngang, nhiều việc quản lý hơn việc làm.
- **Thêm `dueDate`/`scheduledAt` vào `WorkItem`:** trái ADR 0010, và mất khi ADO ghi đè danh sách.
- **Ngữ cảnh theo địa điểm (GPS/Wi-Fi):** không còn phân biệt được việc cần làm; nguồn mới là ranh giới thật (việc công ty khác việc nhà).
