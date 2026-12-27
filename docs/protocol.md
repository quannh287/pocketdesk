# Protocol host ↔ client

**Trạng thái:** đề xuất thiết kế, chưa duyệt. Học từ [OpenDisplay PROTOCOL.md](https://github.com/peetzweg/opendisplay/blob/main/PROTOCOL.md) (pv 3), không sao chép code.

## Truyền tải

- **Luồng byte hai chiều** do transport cung cấp ([ADR 0003](adr/0003-connection-roles-and-transports.md)), chạy **TLS 1.3 hai chiều** với ghim vân tay ([ADR 0004](adr/0004-security-pairing-and-secrets.md)).
- **Điện thoại là listener, host là bên dial.** Protocol không phụ thuộc bên nào mở kết nối.
- **Một phiên mỗi lần.** Kết nối mới chỉ thay phiên cũ sau khi gửi byte đầu tiên; kết nối im lặng bị bỏ.

## Framing

- **`[4 byte big-endian độ dài][payload]`,** độ dài không gồm header; payload 1..2^20−1 byte, ngoài khoảng đó là lỗi giao thức.
- **Người nhận ghép lại** qua nhiều lần đọc (frame có thể bị tách hoặc gộp).
- **Payload là JSON** có trường `type`. Đủ cho state nhỏ; đổi sang mã hoá nhị phân khi đo thấy cần (comment `ponytail:` ở chỗ mã hoá).

## Phiên bản và khả năng

- **`pv`:** chỉ tăng khi phá wire. Thêm type hoặc field thì không tăng. Thiếu `pv` coi như 1.
- **Bỏ qua type và field lạ,** log tối đa một lần mỗi type; payload không parse được thì bỏ qua, không đóng kết nối.
- **`hello.pv < welcome.min`** → host gửi `updateRequired`; client không được giả định host sẽ ngừng gửi.
- **`features`:** danh sách module client hiển thị được (`focus`, `vault`, ...). Host chỉ gửi snapshot của module client khai báo.

## Message

**Client → host**

- `hello` {`pv`, `id`, `name`, `panel` {`w`, `h`, `scale`}, `features`[]} — gửi trước tiên, gửi lại khi đổi (xoay, resize). Host lưu `name` làm tên thiết bị hiển thị, thay cho id ghép lúc pairing.
- `ping` {`t`}
- `sync` {`module`?} — xin snapshot đầy đủ (vừa vào hoặc quay lại từ nền).
- `cmd` {`id`, `module`, `action`, `args`} — lệnh cấp ứng dụng.
- `pair` {`proof`} — chỉ trong ghép cặp.
- `closing`

**Host → client**

- `welcome` {`pv`, `min`, `hostId`, `name`}
- `pong` {`t`, `mt`}
- `snapshot` {`module`, `rev`, `hostNow`, `state`}
- `ack` {`cmdId`, `ok`, `error`?} với `error` ∈ `denied`, `expired`, `unknown`, `badArgs`, `failed`, `conflict`
- `secret` {`secretId`, `value`, `expiresAt`} — chỉ sau `reveal` được duyệt
- `pairResult` {`ok`}
- `updateRequired` {`message`}

## State theo module

- **`rev`:** số tăng dần cho mỗi module, mỗi thay đổi +1. Client bỏ snapshot có `rev` cũ hơn bản đang giữ.
- **Bản đầu chỉ có `snapshot`, không có `delta`.** State nhỏ (vài KB); thêm `delta` khi đo thấy băng thông hoặc pin là vấn đề.
- **Module `focus`:** `tasks`[] (`id`, `title`, `type`, `state`, `priority`, `plannedOn`? (`yyyy-MM-dd`, ngày dự kiến làm, bỏ khi chưa xếp — [ADR 0019](adr/0019-planned-day-on-task.md)), `completedWork` (giờ; host tự cộng thời gian focus của task đang chạy, không tăng `rev`), `iteration`, `parentId`?, `notes`? (bỏ khi rỗng), `estimate`? (giờ), `area`? (dự án người dùng tự chọn: vắng là tự động, `0` là cố ý không có dự án — [ADR 0030](adr/0030-areas-today-and-office-hours.md)), `rev`, `ado`? (task soi gương từ Azure DevOps: `pushedWork` giờ đã chốt với ADO, `remoteWork` `CompletedWork` lần đọc cuối, `remoteState` `System.State` lần đọc cuối, `remotePriority`? `Priority` lần kéo được nhận hoặc push chốt cuối (vắng = bằng `priority`, không có gì chờ đẩy — [ADR 0023](adr/0023-ado-priority-pushback.md)), `remoteRev` `rev` của ADO lần đọc hoặc ghi cuối (nền cho `test /rev` khi push), `areaHint`? tên dự án ADO gợi ý, `lastSeen` lần sync cuối còn thấy nó; vắng mặt nghĩa là task tự tạo, sync không đụng tới)), `selected`[], `currentId`, `done`[], `mode` (`pomodoro`|`timer`), `phase` (`focus`|`shortBreak`|`longBreak`), `isFocusing`, `isRunning`, `endsAt`/`startedAt`, `remainingMs` (Pomodoro tạm dừng hoặc đang chờ), `elapsedMs` (Timer tạm dừng), `totalMs` (độ dài pha hiện tại cho vòng tiến độ; 0 với Timer), `round`, `overtime` (hết 25 phút mà chưa dừng: đồng hồ đếm lên từ `startedAt`, chỉ khi `overtimeMin` > 0), `overtimeMin` (phút làm thêm tối đa, 0–30, mặc định 0), `autoNext` (mặc định `true`; lệnh `setTimer {overtimeMinutes?, autoNext?}`, Low, lưu cùng `focus.json` — [ADR 0020](adr/0020-auto-advance-by-default.md)), `pomodoros` (id → số vòng xong), `sprintName` (tên sprint gõ tay, chỉ dùng khi không task nào có `iteration`; lệnh `setSprint {name}`, Low, cắt 40 ký tự, rỗng là xoá), `areas`[] (`id`, `name`, `place` `office`|`home`, `paused`, `match`?, `habit`? {`days`[] thứ ISO 1–7, `unit` `time`|`count`, `target`, `noun`?}, `log`? ngày → {`ms`, `count`, `done`, `skip`, `looseMs`? (giờ mức dự án chưa ghi vào task nào)}, 60 ngày gần nhất), `officeHours` {`days`[], `from`, `to` `HH:mm`}, `taskAreas` (id task → id dự án hiệu lực), `currentHabit`? (id dự án của thói quen đang focus, khi đó `currentId` là `null` — [ADR 0031](adr/0031-habits.md)), `currentArea`? (id dự án hoặc thói quen của phiên, giữ nguyên khi đồng hồ đang ở một task của nó — [ADR 0034](adr/0034-focus-by-project.md)), `syncedAt`, `error`? (chi tiết kỹ thuật tiếng Anh của lần sync hỏng, không phải câu cho người dùng). Đang chạy thì client tự tính đồng hồ từ `endsAt` (Pomodoro) hoặc `startedAt` (Timer). `collapsed` là trạng thái UI, không đồng bộ. Ví dụ ở `core/testvectors/focus_state.json`.
- **Pha Pomodoro:** hết 25 phút → nghỉ ngắn 5 phút, vòng thứ 4 → nghỉ dài 15 phút; hết nghỉ thì tự chạy vòng `focus` kế; khi `autoNext` tắt thì dừng ở pha `focus` chờ `resume`.
- **Lịch sử focus không lên dây.** `focus.json` giữ `history`[] (`from`, `to`, `task`, `seq`, `mode`, `done`, `src`?) và `daily` nhưng `snapshot` không mang chúng; Mac đọc số đã gộp qua `Module::query`, một hook cục bộ không có message nào chạm tới ([ADR 0013](adr/0013-local-analytics.md)).
- **Module `vault`:** `secrets`[] (`id`, `kind`, `label`, `hint` — vd. 4 ký tự cuối, `updatedAt`, `lastUsedAt`). **Không bao giờ chứa giá trị thật.**
- **Lệnh `focus`** (đều tầng thấp): `selectMode` {`mode`} (chỉ khi chưa focus), `startFocus` (cần ít nhất một task được chọn), `stopFocus` (task trong `done` thành `state: "Done"`, tăng `rev`), `pause`, `resume`, `selectTask` {`taskId`} (chọn task đã xong thì mở lại trong phiên; trong phiên dự án thì nhận cả task chưa chọn của dự án đó), `taskDone` {`taskId`}, `toggleSelected` {`taskId`}, `toggleGroup` {`groupId`} (chọn hoặc bỏ chọn mọi task con), `addTask` {`title`, `parentId`? (task gốc; danh sách chỉ 2 cấp), `priority`? 1..4, `notes`?, `estimate`?, `plannedOn`?, `area`?}, `editTask` {`taskId`, `title`?, `priority`?, `notes`? ("" xoá), `estimate`? (`null` xoá; > 0), `plannedOn`? (`yyyy-MM-dd`; `null` xoá), `area`? (id dự án; `0` không thuộc dự án nào, `null` về tự động), `parentId`? (`null` đưa lên gốc; task đang có con thì không được có cha), `state`? (chuỗi tự do ≤ 40 ký tự, soi gương state của hệ nguồn; chuyển sang state đã xong thì task rời khỏi `selected` như `completeTask`), `rev`?}, `batch` {`ops`[]} (tối đa 50 op `addTask`/`editTask`/`completeTask`/`deleteTask`, chạy hết hoặc không op nào, một bản ghi kiểm toán; có `deleteTask` thì cả batch là tầng cao, hỏi một lần cho cả lô), `completeTask` {`taskId`, `on`, `rev`?}, `addArea` {`name`, `place`, `match`?, `habit`?}, `editArea` {`areaId`, và các field trên, `paused`?} (`null` xoá `match`/`habit`; `match` trùng dự án khác thì `badArgs`; tạm dừng thì bỏ chọn task của dự án), `setOfficeHours` {`days`, `from`, `to`}, `startHabit` {`areaId`, `day`}, `startArea` {`areaId`, `day`, `taskId`?} (focus cả dự án, hoặc thẳng một task của nó; gọi lại khi đang ở task thì về mức dự án), `assignTime` {`areaId`, `day`, `taskId` (`null` là không ghi vào task nào), `ms`? (vắng là hết phần còn lại)}, `logHabit` {`areaId`, `day`, `add`? (số nguyên, âm để bớt; với bài tập chú ý là số lần lơ đãng), `ms`? (thời gian tập ngoài phiên focus, cộng dồn), `bestMs`? (đoạn liền mạch dài nhất của buổi, không quá `ms`; ngày giữ số lớn nhất), `done`?, `skip`?}, `importHistory` {`runs`[]} (điện thoại chạy độc lập đẩy lịch sử focus của nó lên host khi nối; host tự đặt nguồn, khử trùng theo `(from, seq)`, tối đa 500 run mỗi lô), `markExported` {`to`} (chỉ dùng trên engine cục bộ của điện thoại), `setCompletedWork` {`taskId`, `hours` (0–1000), `rev`?} (sửa tay số giờ đo được; khác `settle` của host, lệnh này tăng `rev`). **`deleteTask` {`taskId`, `rev`?} là tầng cao** (xoá cả task con; host xác nhận, trừ khi người ở Mac đã cho agent xoá không hỏi). Task tự tạo nhận id cục bộ tăng dần, luôn lớn hơn mọi id ADO đã thấy.
- **Hai lệnh của host, tầng Top** (client gửi thì luôn phải có người duyệt): `applySync` {`tasks`[] | `error`} nhận kết quả một lần kéo về và trộn theo trường — ADO giữ `title`/`type`/`state`/`iteration`/`parentId`, Focus giữ `completedWork`/`plannedOn`/`notes`/`estimate`; `priority` trộn ba chiều qua `remotePriority` — một pull chỉ nhận giá trị ADO khi `priority` cục bộ đang bằng `remotePriority` cũ (không có gì chờ đẩy), còn không thì giữ bản cục bộ ([ADR 0023](adr/0023-ado-priority-pushback.md)); task không có `ado` không bị đụng, và task vắng mặt chỉ bị bỏ khi `pushedWork` đã bằng `completedWork`; `applyPush` {`taskId`, `pushedWork`, `remoteWork`, `remoteRev`?, `state`?, `priority`?} chốt một dòng sau khi ADO nhận, `pushedWork` chỉ tiến không lùi, `priority`/`remoteRev` vắng mặt khi dòng không ghi field đó. Truy vấn `adoPending` liệt kê dòng còn nợ ADO (giờ, state hoặc priority), mỗi dòng mang cả `priority`/`remotePriority` và `remoteRev`. `notes` tối đa 10 000 ký tự ([ADR 0010](adr/0010-todo-item-fields.md)).
- **Lệnh `vault`:** `reveal` {`secretId`}; các lệnh ghi/xoá bí mật không đi qua điện thoại ở bản đầu.
- **Module `control`:** `state` gồm `volume` (0..100), `muted`, `media` (`playing`, `title`?), `capabilities`[] (lệnh host cho phép thiết bị này, để client ẩn nút không dùng được).
- **Lệnh `control`:** `volume.set` {`level`}, `volume.mute` {`on`}, `media.playPause`, `media.next`, `media.previous`; lệnh nhóm rủi ro cao (`lock`, `sleep`) chỉ có khi `capabilities` liệt kê và cần xác nhận trên host. Danh sách lệnh cơ bản chưa chốt hết.
- **Module `sound`** ([ADR 0029](adr/0029-sound-module-in-core.md)): `state` là gương do app host báo — `available` (false tới khi host có trình phát), `playing`, `preset`? (tên preset đang phát, `null` khi là mix riêng), `presets`[] (tên để client hiện chip), `master` (0..1), `hushed` (đang lặng vì giờ nghỉ), `tick`, `hushOnBreak`.
- **Lệnh `sound`** (Low): `play` {`preset`}, `stop`, `shuffle`, `setMaster` {`level` 0..1}, `setTick` {`on`}, `setHush` {`on`}. Host chuyển cho trình phát rồi gửi snapshot mới khi nó báo lại; ack `ok` chỉ nghĩa là lệnh hợp lệ. `report` {state} là Top, chỉ app trên máy host dùng.
- **Lệnh agent (về sau):** liệt kê phiên agent, xem và trả lời yêu cầu phê duyệt; phạm vi xem [ADR 0006](adr/0006-agent-control-surface.md).
- **Module `jira`:** không `snapshot`, không state nào lên dây — tồn tại chỉ để `apply` là `Tier::Top` ([ADR 0024](adr/0024-jira-to-ado-ingest.md)). Luồng "Nhập từ Jira" (xem trước, áp dụng) chỉ gọi được qua `host-ffi` trên Mac và socket của agent ([agent.md](agent.md)), không phải lệnh của protocol này; item tạo ra quay về Focus qua lệnh `applySync` có sẵn ở trên.

## Lệnh

- **Idempotent theo `id`:** gửi lại cùng `id` sau reconnect thì host không áp dụng hai lần; host nhớ kết quả `ack` gần đây.
- **Host quyết định:** `ack` có thể là `denied` (không đủ quyền, hoặc người dùng từ chối trên host).
- **Ghi theo bản đã thấy:** mỗi task có `rev` riêng, tăng sau mỗi lần sửa. Lệnh sửa/hoàn thành/xoá task gửi kèm `rev` client đang giữ; lệch thì host trả `conflict` và không đổi gì. Client luôn gửi; host bỏ qua khi thiếu (lệnh từ UI ngay trên host).
- **State chỉ đổi khi host xác nhận:** client không cập nhật lạc quan; chờ `snapshot` mới.

## Keepalive

- **Client gửi `ping` mỗi 10 giây,** host trả `pong`. Thưa để Wi-Fi của điện thoại được ở chế độ tiết kiệm pin.
- **Im lặng quá 30 giây** thì đóng luồng; link rớt im lặng (không có RST) được phát hiện chậm nhất sau chừng ấy.
- **Handshake và ghép cặp:** mỗi bước chờ trả lời tối đa 5 giây.

## Panel (Kindle, [ADR 0017](adr/0017-kindle-panel.md))

Bề mặt HTTPS riêng, ngoài phiên. Cổng `47731`, TLS 1.3 một chiều, `Authorization: Bearer <token>`; sai token trả 401 `{"error":"badToken"}`. Mỗi panel có grant Read + Low.

- **`GET /v1/focus?after=<rev>&tzMs=<ms>`:** trả `{rev, hostNow, state, today}`. Có `after` bằng `rev` hiện tại thì giữ tối đa 50 giây đến khi đổi; không có `after` thì trả ngay. `today` = `{focusMs, rounds, runs:[[from,to]]}` theo ngày địa phương (`tzMs` là lệch UTC).
- **`POST /v1/cmd {id, module, action, args}`:** trả `{cmdId, ok, error?}`. `id` trùng trong 32 lệnh gần nhất trả lại ack cũ, không chạy lại. `pre: [{action, args}]` chạy trước `action` (dừng ở bước lỗi đầu tiên); thêm `?tzMs=` thì ack kèm luôn `{rev, hostNow, state, today}` để client khỏi poll lại.
- **Giới hạn:** 8 kết nối, request ≤ 64 KiB, đọc quá 10 giây thì đóng.
- **Cài đặt:** Mac ghi `pocketdesk.json` `{name, url, cert, token, tzMs}` (`tzMs` là lệch UTC của Mac lúc tạo, vì Kindle không có múi giờ riêng); ghi vào `/mnt/us/` của Kindle. Panel lưu thêm `serial` USB của Kindle; ghép lại cùng serial thì thay panel cũ và thu hồi token cũ.

## Giới hạn

- Payload ≤ 1 MiB; số lệnh đang chờ `ack` mỗi phiên có trần (chốt khi cài đặt).
- `secret` không được ghi log; log chỉ ghi `secretId` và kết quả.
