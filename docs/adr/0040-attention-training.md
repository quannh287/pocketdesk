# ADR 0040 — Tập chú ý là một thói quen theo phút có cửa sổ riêng

**Trạng thái:** Accepted; đã làm trên macOS. **Ngày:** 2026-12-27. Bổ sung [ADR 0031](0031-habits.md).

## Bối cảnh

- Muốn có bài tập tập trung ngắn, tăng dần từ 5 phút. Vòng Pomodoro 25 phút không tự dừng ở chỉ tiêu của bài.

## Quyết định

- **Cờ `attention` trên `habit`**, chỉ cho `unit: "time"`; lõi bỏ cờ nếu đổi sang `count`.
- **Cửa sổ "Tập chú ý" trên Mac:** một chấm, không hiện đồng hồ, hết giờ thì kêu một tiếng. Phím cách là "vừa lơ đãng", vì nhận ra rồi quay lại mới là phần được tập.
- **Hình ảnh nói về sự chú ý:** chấm là mặt trời đang bay giữa bầu trời sao, các hành tinh quay quanh và để lại vệt xoắn, sau mặt trời là một dải sáng mờ đứng yên, màu theo thực tế trên nền đen ở mọi theme; lơ đãng thì quỹ đạo rung, gợn đó nằm lại trong vệt rồi trôi xa dần; bấm Bắt đầu thì vào toàn màn hình, nút và con trỏ tự ẩn khi tập. Xong buổi, vòng tròn bị ngắt ở từng lần lơ đãng, đoạn liền dài nhất mang màu nhấn. Reduce Motion thì cả cảnh đứng yên. Thời điểm từng lần lơ đãng không được lưu, chỉ giữ đoạn dài nhất của ngày (`HabitDay.bestMs`).
- **Đồng hồ của buổi nằm ở cửa sổ, không ở lõi:** không đụng Pomodoro, không tính vào số liệu phiên focus. Không mở được từ Hôm nay khi đang có phiên focus.
- **Tập thêm lúc nào cũng được:** đã xong hôm nay thì nút Tập vẫn còn, và màn kết quả có "Tập tiếp". Phút và số lần lơ đãng cộng dồn vào ngày, đoạn dài nhất giữ số lớn nhất.
- **Ghi một lần khi kết thúc:** `logHabit {ms, add}`. `HabitDay.count` của thói quen này là số lần lơ đãng, không ảnh hưởng `done`. Dưới một phút thì không ghi.
- **Báo cáo ở trang Thống kê:** đoạn liền mạch dài nhất theo ngày trong 30 ngày là chỉ số chính; kèm số lần lơ đãng mỗi phút và số ngày tập, 7 ngày qua so với 7 ngày trước đó. Tính ở client từ 60 ngày nhật ký trong snapshot, nên kỷ lục là "gần đây". Số do người tập tự bấm, và lơ đãng tăng lúc đầu có thể là nhận ra giỏi hơn, nên không chấm tốt hay xấu.
- **Đề nghị tăng 3 phút, tối đa 13**, khi 5 trong 7 ngày gần nhất đạt chỉ tiêu (hoặc đủ số buổi mỗi tuần nếu ít hơn 5). Tính từ `ms` trong nhật ký nên tăng xong là đếm lại từ đầu. Đây là ngoại lệ của "không đặt sẵn chỉ tiêu" ở ADR 0031: chỉ đề nghị, người dùng bấm mới đổi.
- **Cảnh nền theo thiên văn thật, trừ tỉ lệ:** nhìn về tâm thiên hà nên đường bay chạy dọc dải Ngân Hà và lõi nằm sau mặt trời; mặt phẳng hành tinh lệch khoảng [60°](https://en.wikipedia.org/wiki/Ecliptic) nên hành tinh có lúc vượt trước, không chỉ [kéo theo sau](https://slate.com/technology/2013/03/vortex-motion-viral-video-showing-suns-motion-through-galaxy-is-wrong.html); lõi vàng, nhánh xanh, trung bình là [trắng](https://www.universetoday.com/articles/what-color-is-the-milky-way-white-as-snow-not-milk); khe tối là [Great Rift](https://en.wikipedia.org/wiki/Great_Rift_(astronomy)). Dải này vẽ một lần và đứng yên. Kích thước, khoảng cách và chu kỳ nén từ số thật bằng hàm mũ; mặt trời và hành tinh có bề mặt riêng, tự xoay theo độ nghiêng trục thật, nửa xa mặt trời thì tối.

- **Vẽ bằng Metal, không bằng `Canvas` (2026-12-29):** cùng cảnh này chạy làm hình nền trên ba màn hình thì `Canvas` giữ luồng chính bận 43%, Metal còn khoảng 8%, và bóng, khí quyển, nhật hoa tính được theo từng điểm ảnh. Shader là chuỗi biên dịch lúc chạy vì `swift build` bản cũ không biên dịch file `.metal`; test `shaderCompiles` bắt lỗi thay trình biên dịch.
- **Shader tự tính vệt, sao và tiểu hành tinh (2026-12-29):** CPU chỉ gửi vài tham số mỗi khung hình, nhịp vẽ lấy từ `CADisplayLink` 30 hình/giây; hình nền trên ba màn hình từ khoảng 13% xuống 6% một nhân. Công thức quỹ đạo vì thế có hai bản, Swift và shader; test `trailsRunThroughWhereThePlanetsWere` giữ chúng khớp nhau.
- **Màn tập không có thứ xuất hiện đột ngột:** [bắt đầu chuyển động thì hút chú ý](https://pubmed.ncbi.nlm.nih.gov/12930472/), nên sao chổi và sao lấp lánh chỉ có ở hình nền.

## Bằng chứng

- **Thiền chú ý:** hiệu ứng nhỏ lên chú ý bền vững, g ≈ 0,21 ([111 RCT](https://www.researchgate.net/publication/373041373_Mindfulness_Enhances_Cognitive_Functioning_A_Meta-Analysis_of_111_Randomized_Controlled_Trials)); 13 phút/ngày có lợi ở tuần 8, chưa có ở tuần 4 ([Basso 2019](https://www.sciencedirect.com/science/article/abs/pii/S016643281830322X)).
- **Nhìn một điểm:** bằng chứng yếu; ở học sinh không hơn đối chứng về chú ý bền vững ([Lai & Chang 2020](https://pmc.ncbi.nlm.nih.gov/articles/PMC7370093/)).
- **Bước 3 phút và ngưỡng 5/7** là lựa chọn của app, chưa có nghiên cứu kiểm chứng.

## Phương án đã loại

- **Phát video:** video thiên nhiên 5 phút không cho kết quả test chú ý tốt hơn nhìn màn hình trống ([2021, n = 25](https://www.frontiersin.org/journals/psychology/articles/10.3389/fpsyg.2021.619347/full)). Tiếng nền dùng lại trang Âm thanh.
- **Dùng `startHabit`:** kéo theo vòng Pomodoro, giờ nghỉ và Thống kê.

## Hệ quả

- Điện thoại chưa có màn tập: nút Focus của thói quen này vẫn chạy phiên focus thường.
- Thoát app giữa buổi thì mất buổi đó.
