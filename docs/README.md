# Tài liệu thiết kế

**Mục tiêu sản phẩm:** app quản trị (token, keystore, tasks, syncing, ...) có UI native trên từng desktop (macOS, Windows, Linux), cùng app trên iPhone/Android vừa mirror UI native vừa điều khiển lại máy host (âm lượng, agent, các điều khiển cơ bản). Về sau agent điều khiển được app, như OSMates. Phần lõi kết nối viết chung bằng Rust. Tên sản phẩm là **Pocketdesk** ([ADR 0007](adr/0007-product-name.md)); module đầu tiên là Focus (task sprint ADO + Pomodoro/Timer, trước đây ADO Focus Desk).

**Tech stack chốt:** Rust làm lõi dùng chung + BoltFFI ([ADR 0026](adr/0026-boltffi-replaces-uniffi.md), thay UniFFI) + UI native cho từng nền tảng. Ngày chốt: 2026-12-07.

## Mục lục

- [architecture.md](architecture.md) — vai trò host/client, cấu trúc repo, crate, ranh giới Rust và native
- [protocol.md](protocol.md) — framing, handshake, message, state, phiên bản
- [agent.md](agent.md) — bề mặt cho agent: socket cục bộ, `deskctl`, MCP, lease
- [flows.md](flows.md) — kết nối, lệnh, reveal bí mật, mất kết nối, ghép cặp, từng transport
- [roadmap.md](roadmap.md) — thứ tự làm, bản thử trước khi viết lõi, câu hỏi mở
- [cicd.md](cicd.md) — CI/CD: đang chạy gì, phát hành AAR, desktop, phần chưa làm
- [macos-focus-pin-and-sounds.md](macos-focus-pin-and-sounds.md) — ghim cửa sổ + làm tối và mixer Âm thanh trên Mac
- [references.md](references.md) — nguồn đã đọc và trạng thái kiểm chứng

## ADR

- [0001 — Lõi Rust + UniFFI + UI native](adr/0001-rust-core-uniffi-native-ui.md)
- [0002 — Điện thoại là thin client và bộ điều khiển từ xa, không stream video](adr/0002-thin-client-not-video.md)
- [0003 — Vai trò kết nối và transport](adr/0003-connection-roles-and-transports.md)
- [0004 — Bảo mật: ghép cặp, TLS, bí mật nằm ở host](adr/0004-security-pairing-and-secrets.md)
- [0005 — Phiên bản hệ điều hành tối thiểu](adr/0005-minimum-os-versions.md)
- [0006 — Agent điều khiển app qua MCP, mọi tác nhân qua một bề mặt lệnh có phân quyền](adr/0006-agent-control-surface.md)
- [0007 — Tên sản phẩm: Pocketdesk](adr/0007-product-name.md)
- [0008 — Todo list cục bộ thay cho đồng bộ ADO](adr/0008-local-todo-instead-of-ado-sync.md)
- [0009 — Điện thoại chạy độc lập; Mac là một nguồn dữ liệu](adr/0009-phone-standalone-sources.md)
- [0010 — Thuộc tính của todo item và thao tác trên dòng task](adr/0010-todo-item-fields.md)
- [0011 — App Mac là một cửa sổ quản trị có sidebar; Focus là cửa sổ rời](adr/0011-macos-admin-window.md)
- [0012 — Màn "Tuần": xếp task vào ngày và khung giờ theo nguồn](adr/0012-weekly-planner.md) (Superseded bởi 0030)
- [0013 — Thống kê Focus chỉ nằm trên máy](adr/0013-local-analytics.md)
- [0014 — Mọi chữ hiển thị đi qua cơ chế i18n của nền tảng](adr/0014-localization.md)
- [0017 — Kindle đã jailbreak là một panel: HTTPS riêng, token riêng, chỉ Read + Low](adr/0017-kindle-panel.md)
- [0018 — Kindle monitor: Mac vẽ sẵn ảnh, Kindle chỉ kéo và hiển thị (Proposed, dự phòng của 0017)](adr/0018-kindle-monitor.md)
- [0019 — Ngày dự kiến là field trên task; priority thôi làm cột board](adr/0019-planned-day-on-task.md)
- [0020 — Mặc định tự chuyển pha; quá giờ và tự chạy vòng kế chỉnh được ở Cài đặt (điều chỉnh 0016)](adr/0020-auto-advance-by-default.md)
- [0042 — Tự chuyển pha tối đa một bộ 4 vòng (điều chỉnh 0020)](adr/0042-auto-advance-one-set.md)
- [0043 — Sidebar Mac còn ba mục](adr/0043-three-item-sidebar.md)
- [0021 — Đồng bộ Azure DevOps bằng PAT (thay 0008)](adr/0021-ado-sync-with-a-pat.md)
- [0022 — Gộp SoundBar: Âm thanh và ghim cửa sổ thành module của app Mac](adr/0022-soundbar-merged.md)
- [0023 — Ghi Priority lên ADO; chặn ghi đè bằng `rev` (sửa 0021)](adr/0023-ado-priority-pushback.md) (Proposed)
- [0024 — Gộp Jira→ADO vào Focus (sửa 0021)](adr/0024-jira-to-ado-ingest.md) (Accepted)
- [0025 — Lỗi qua FFI là mã, câu chữ do UI native dịch (sửa 0014)](adr/0025-coded-errors-across-ffi.md) (Superseded bởi 0026)
- [0026 — Generator FFI đổi từ UniFFI sang BoltFFI (thay 0025, sửa 0001)](adr/0026-boltffi-replaces-uniffi.md)
- [0027 — Đào sâu Jira→ADO: lịch sử run, Dry Run, comment, Mappings, Item History](adr/0027-jira-sync-depth.md)
- [0028 — Nhập Jira cho đủ: ngữ nghĩa ghi, bảo vệ item đã xong](adr/0028-jira-import-parity.md) (Proposed)
- [0029 — Module `sound` trong lõi Rust: host phát, client điều khiển](adr/0029-sound-module-in-core.md) (Accepted)
- [0030 — Dự án, màn "Hôm nay" và khung giờ Văn phòng/Ở nhà (thay 0012)](adr/0030-areas-today-and-office-hours.md)
- [0031 — Thói quen có nhịp riêng, không phải task lặp](adr/0031-habits.md)
- [0032 — Hôm nay, Tuần và thói quen trên điện thoại (sửa 0010)](adr/0032-today-on-the-phone.md) (Accepted)
- [0033 — Agent điều khiển mọi phần của app, người chỉ duyệt thứ rời khỏi Mac](adr/0033-agent-controls-the-whole-app.md) (Accepted)
- [0034 — Focus theo dự án, chọn việc sau (mở rộng 0030, 0031)](adr/0034-focus-by-project.md) (Accepted)
- [0035 — Lần nhập Jira hiện từng issue khi đang chạy, Dry Run chỉ quét một lần (sửa 0027, 0028)](adr/0035-jira-live-run.md) (Accepted)
- [0036 — Nhập Jira giữ nguyên sprint đang đặt trên ADO (sửa 0028)](adr/0036-ado-owns-the-sprint.md) (Accepted)
- [0037 — Cửa sổ chính trên Mac theo chủ đề màu, phiên focus đứng đầu trang Hôm nay (sửa 0011)](adr/0037-themed-main-window.md) (Accepted)
- [0038 — Nhiều Mac dùng chung task qua một file trên iCloud Drive (bổ sung 0003)](adr/0038-icloud-drive-handoff.md) (Accepted)
- [0039 — Quét, chọn và ghi Jira trên cùng một trang (sửa 0024, 0027, 0035)](adr/0039-jira-one-page.md) (Accepted)
- [0040 — Tập chú ý là một thói quen theo phút có cửa sổ riêng (bổ sung 0031)](adr/0040-attention-training.md) (Accepted)
- [0041 — A black hole for focus: a second attention scene, and the wallpaper during a round (extends 0040)](adr/0041-black-hole-sky.md) (Accepted)

## Quy ước

- **Trạng thái ADR:** Accepted (đã chốt), Proposed (đề xuất, chưa duyệt), Superseded.
- **Mục "Chưa kiểm chứng"** trong mỗi tài liệu liệt kê điều chưa có nguồn xác nhận; đừng coi là sự thật.
