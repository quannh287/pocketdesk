# ADR 0040 — Tập chú ý là một thói quen theo phút có cửa sổ riêng

**Trạng thái:** Accepted; đã làm trên macOS. **Ngày:** 2026-12-27. Bổ sung [ADR 0031](0031-habits.md).

## Bối cảnh

- Muốn có bài tập tập trung ngắn, tăng dần từ 5 phút. Vòng Pomodoro 25 phút không tự dừng ở chỉ tiêu của bài.

## Quyết định

- **Cờ `attention` trên `habit`**, chỉ cho `unit: "time"`; lõi bỏ cờ nếu đổi sang `count`.
- **Cửa sổ "Tập chú ý" trên Mac:** một chấm, không hiện đồng hồ, hết giờ thì kêu một tiếng. Phím cách là "vừa lơ đãng", vì nhận ra rồi quay lại mới là phần được tập.
- **Đồng hồ của buổi nằm ở cửa sổ, không ở lõi:** không đụng Pomodoro, không tính vào Thống kê focus. Không mở được từ Hôm nay khi đang có phiên focus.
- **Ghi một lần khi kết thúc:** `logHabit {ms, add}`. `HabitDay.count` của thói quen này là số lần lơ đãng, không ảnh hưởng `done`. Dưới một phút thì không ghi.
- **Đề nghị tăng 3 phút, tối đa 13**, khi 5 trong 7 ngày gần nhất đạt chỉ tiêu (hoặc đủ số buổi mỗi tuần nếu ít hơn 5). Tính từ `ms` trong nhật ký nên tăng xong là đếm lại từ đầu. Đây là ngoại lệ của "không đặt sẵn chỉ tiêu" ở ADR 0031: chỉ đề nghị, người dùng bấm mới đổi.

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
