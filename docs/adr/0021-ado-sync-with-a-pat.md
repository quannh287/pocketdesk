# ADR 0021 — Đồng bộ Azure DevOps bằng PAT

**Trạng thái:** Accepted; thay [ADR 0008](0008-local-todo-instead-of-ado-sync.md). **Ngày:** 2026-12-10.

## Bối cảnh

ADR 0008 bỏ bước `ado` vì "việc giao tiếp với điện thoại quan trọng hơn" — một quyết định về thứ tự, không phải về giá trị. Phần điện thoại đã xong. Cái còn lại là todo list cục bộ, tức Focus không khác vài nghìn app Pomodoro khác.

Nhu cầu không mất: một agent đã phải bê cả sprint ADO vào Focus bằng tay qua MCP, và chính việc đó lòi ra lỗi `editTask` không ghi được `state` (PR #66).

## Quyết định

- **`ado` là hạ tầng, không phải `Module`.** `App` nằm sau một async mutex mà `Module::command` giữ suốt await, còn `SharedApp::snapshot` dùng `try_lock`. Một request 15 giây trong đó sẽ im lặng bỏ mọi snapshot của điện thoại và đóng băng `timekeeper`. Điều phối ở `host/src/ado_sync.rs`: đọc — nhả khoá — gọi HTTP trong `spawn_blocking` — khoá lại chỉ để `dispatch`. Có test chặn transport giữa request và chứng minh snapshot/lệnh vẫn chạy.
- **Phạm vi cố định:** WIQL `[System.AssignedTo] = @Me AND [System.IterationPath] = @CurrentIteration`. Không query builder, không mapping.
- **Kéo về trộn theo trường.** ADO giữ `title`/`type`/`state`/`priority`/`iteration`/`parentId`; Focus giữ `completedWork`/`plannedOn`/`notes`/`estimate`; task không có `ado` link không bị đụng. Task vắng mặt **không bị xoá** khi còn giờ chưa chốt — mất match WIQL, bị giao cho người khác, và `errorPolicy=omit` là không phân biệt được từ phía client.
- **Ghi ngược không bao giờ tự động.** Cuối ngày mở bảng, sửa số, bỏ dòng, rồi mới xác nhận. Ghi từng dòng; một dòng hỏng chỉ dừng chính nó.
- **Thống kê giữ sự thật đo được.** `history`/`daily` không bao giờ bị viết lại. Ba con số, ba chủ: Thống kê = đã xảy ra, `completedWork` = bạn nhận, ADO = bạn khai. `pushedWork` chỉ tiến, và chỉ sau 2xx.
- **`ureq` + rustls(ring) + webpki-roots, sau feature `ado` (mặc định bật).** Bốn endpoint, vài request mỗi lần sync: `reqwest` kéo hyper + h2 + tower + ~80 crate vào một workspace trước đó không có client HTTP nào. Android build `--no-default-features`.
- **PAT ở Keychain** (`dev.pocketdesk.mac`, account `ado-pat`); `ado.json` chỉ giữ nó khi không có keystore (CI, Linux). Vào host qua `set_ado_config` ở tầng engine, không qua command bus.

## Hệ quả

- **Pocketdesk mở kết nối ra Internet lần đầu, và tin cậy một root store lần đầu.** Trước đây mọi liên kết đều ghim vân tay. `PRIVACY.md` đổi theo.
- **ring không có key exchange hậu lượng tử**, nên rustls đánh dấu provider này deprecated. Lựa chọn thay thế là aws-lc-rs: thêm một bản build C/asm và có thể đụng provider `session` dựng. Chấp nhận có ý thức; PAT xoay được, và đây là đường nâng cấp khi cần.
- **Bẫy phải nhớ:** PAT sai/hết hạn bị ADO trả **203 kèm trang HTML đăng nhập, không phải 401**. Cả hai là `Unauthorized` và **không transient**. Cookie không được biên dịch vào, nếu không một cookie lưu lại sẽ che mất lần 203 kế.
- `applySync`/`applyPush` là `Tier::Top`: client gửi thì luôn phải có người duyệt.
- Không có hàng đợi offline. Việc chờ chính là `completedWork - pushedWork`, đã nằm bền trong `focus.json`.
