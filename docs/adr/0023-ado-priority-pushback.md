# ADR 0023 — Ghi Priority lên ADO; chặn ghi đè bằng `rev`

**Trạng thái:** Accepted. **Ngày:** 2026-12-18. Sửa [ADR 0021](0021-ado-sync-with-a-pat.md) (chủ của `priority`, cách chặn ghi đè). Phần Jira→ADO tách sang [ADR 0024](0024-jira-to-ado-ingest.md).

## Bối cảnh

- Ghi ngược ADO hiện chỉ có `CompletedWork` và `State` (`PushRow`, `host/src/ado_sync.rs`). Đổi ưu tiên trong Focus không đi đâu cả.
- Kéo về gán `priority` vô điều kiện (`focus/src/state.rs`, `apply`): sửa priority ở Focus rồi bấm Đồng bộ trước bảng cuối ngày thì mất bản sửa. Khác `completedWork`, thứ kéo về không bao giờ đụng.
- `write_row` đọc lại item rồi mới PATCH và so `expect_work` bằng tay: giữa lần đọc và lần ghi vẫn có khe, và mỗi field ghi thêm lại cần một `expect_*` nữa.

## Quyết định

- **Thêm `Priority` (`Microsoft.VSTS.Common.Priority`) vào bảng cuối ngày**, cạnh `CompletedWork`/`State`. Vẫn không bao giờ tự động ghi.
- **Priority trộn ba chiều — cơ chế mới, không phải tái dùng `completedWork`:** `AdoLink` thêm `remote_priority` (cạnh `remote_work`/`remote_state`). Kéo về: `priority == remote_priority` thì nhận giá trị ADO; khác thì giữ bản cục bộ vì đang chờ đẩy. `remote_priority` chỉ đổi khi (a) lần kéo được nhận, hoặc (b) push thành công; đổi ở chỗ khác là phá chính phép so "đang chờ đẩy". Dòng chờ đẩy khi `priority != remote_priority`. Item lần đầu kéo về (kể cả item vừa tạo từ Jira, [ADR 0024](0024-jira-to-ado-ingest.md)) đặt cả hai bằng giá trị ADO.
- **Chặn ghi đè bằng `rev`, không bằng từng field:** `Item` đọc thêm `ado_rev` (tên tránh nhầm với `focus::WorkItem.rev`, bộ đếm sửa cục bộ); `PushRow` thay `expect_work` bằng `expect_rev`; patch mở đầu bằng `{"op":"test","path":"/rev","value":expect_rev}`. ADO từ chối nguyên patch nếu item đã đổi, nên khe đọc-rồi-ghi biến mất và field thêm sau không cần check riêng.
- **Nhận diện xung đột:** test thất bại về là HTTP 400 (VS403351), không transient nên không bị retry, nhưng không phân biệt được với 400 vì giá trị sai. Gặp 400, host đọc lại item: `ado_rev` khác `expect_rev` thì dòng trả mã `changed` (`AdoErrorKind::Changed`, đã có), không thì mã của lỗi gốc; câu chữ do UI chọn theo mã ([ADR 0025](0025-coded-errors-across-ffi.md), [ADR 0026](0026-boltffi-replaces-uniffi.md)). Chỉ tốn thêm một request khi đã lỗi.
- **`reconcile` (crash giữa PATCH và commit) so cả dòng, không phải từng field:** một PATCH mang `test /rev` cộng mọi op field trong một request, nên không có "ghi nửa chừng" ở mức field — ADO nhận hết hoặc từ chối hết. Mở lại app, journal giữ đích của cả `CompletedWork` lẫn `Priority`; `CompletedWork` và `Priority` (nếu có) trên ADO đã bằng đích thì toàn dòng coi là đã ghi (commit); `ado_rev` vẫn bằng `expect_rev` thì chưa ai chạm, bỏ qua; còn lại là người khác đã sửa giữa chừng, báo lỗi.
- **`Op` mang loại op (`add`/`test`)** thay vì ngầm định `add`: `test` cần ngay cho `test /rev`. `remove` (một field về rỗng) chưa có caller nào cần — hoãn tới khi có, không dựng sẵn.

## Phương án đã loại

- **`expect_priority` cạnh `expect_work`:** đúng từng field, nhưng mỗi field mới thêm một check và vẫn còn khe đọc-rồi-ghi.
- **Focus giữ hẳn priority, không kéo về:** người khác đổi priority trên ADO sẽ bị đè cuối ngày mà không ai thấy.

## Hoãn: `DueDate` từ `plannedOn`

Chưa làm cho tới khi trả lời được:

- **Nghĩa:** `plannedOn` là "định làm hôm nào" ([ADR 0019](0019-planned-day-on-task.md)); `DueDate` là hạn chót cả team thấy. Kéo thẻ xếp lịch cá nhân sẽ thành dời deadline công khai.
- **Field có tồn tại không:** `Microsoft.VSTS.Scheduling.DueDate` chưa chắc có trên Task/PBI của process Scrum ở org thật; không có thì PATCH lỗi. Kiểm bằng `_apis/wit/workitemtypes/{type}/fields` trước.
- **Chiều ngược:** DueDate người khác sửa trên ADO có kéo về không, và kéo thẻ về "Chưa xếp" có xoá DueDate (`remove`) không.

## Hệ quả

- **`rev` tăng cả khi có comment** hay đổi field không liên quan: dòng bị từ chối dù không xung đột thật. Chấp nhận — bảng mở và ghi trong vài phút; bấm Đồng bộ rồi mở lại là xong.
- **Người khác đổi priority cùng lúc** không làm mất bản sửa: lần kéo giữ bản cục bộ, `test /rev` chặn lúc push. Xung đột báo trễ tới lúc push, đúng nguyên tắc ADR 0021.
- `focus.json` có thêm `remote_priority`; thiếu thì coi bằng `priority` (không có gì chờ đẩy), nên file cũ đọc được.
- Snapshot/protocol không đổi: `remote_priority` là chuyện của host.
- **FFI đổi:** `AdoPushRow` thay `expect_work` bằng `expect_rev`, `AdoRow` thêm priority; sinh lại binding bằng `scripts/macos-core.sh` ([ADR 0026](0026-boltffi-replaces-uniffi.md)).

## Đã kiểm chứng

- `cargo fmt --all --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace` (core), `cargo ndk -t arm64-v8a clippy -p pocketdesk-host --no-default-features --all-targets -- -D warnings` (Android).
- `scripts/macos-core.sh` sinh lại binding BoltFFI, `swift build` và `swift test` qua, app demo (`FOCUS_DEMO=1 swift run`) khởi động được.
- Test giả lập transport: `test /rev` mở đầu patch body; 400 cộng `rev` đã đổi trả mã `changed`; 400 cộng `rev` không đổi trả lỗi gốc (`http`); priority push settle local và ADO; reconcile coi dòng đã ghi khi cả work lẫn priority khớp.

## Chưa kiểm chứng

- Mã lỗi `test /rev` thất bại là 400 theo tài liệu Microsoft (Work Items - Update); chưa thử trên org thật.
- Toggle Priority trên bảng cuối ngày (`AdoCloseSheet`) chưa xem bằng mắt: demo data hiện không có task ADO đang chờ đẩy priority để hiện toggle đó.
