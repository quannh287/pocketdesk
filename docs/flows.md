# Flow

Mọi flow là đề xuất thiết kế, chưa duyệt. Message ở [protocol.md](protocol.md).

## 1. Kết nối thường (đã ghép cặp)

```
Điện thoại                                Host
  | mở listener, quảng bá (LAN)             |
  |<----------- phát hiện, dial, mutual TLS |
  |---- hello {pv,id,panel,features} ------>|
  |<---- welcome {pv,min,hostId} -----------|
  |<---- snapshot {module,rev,hostNow,state}|  // đầy đủ mỗi khi (re)connect
  | (hiển thị, timer tự đếm)                |
  |---- ping {t} mỗi 10s ------------------>|
  |<---- pong {t,mt} -----------------------|
```

- **Hello đổi** (xoay, resize) → gửi lại `hello`.
- **Quay lại từ nền** → gửi `sync`.
- **`pv < min`** → host gửi `updateRequired`, client hiện thông báo cập nhật.

## 2. Gửi lệnh

```
Điện thoại                                Host
  |---- cmd {id,module,action,args} ------->|
  |                                         | app: kiểm quyền (principal=device:<id>)
  |                                         | ghi kiểm toán, chạy module
  |<---- ack {cmdId,ok} --------------------|
  |<---- snapshot {module,rev+1,...} -------|
```

- **Từ chối:** `ack {ok:false, error:"denied"}`, không đổi state.
- **Gửi lại sau reconnect** cùng `id` thì host trả lại `ack` cũ.

## 3. Reveal bí mật

```
Điện thoại                                Host (+ người dùng)
  |---- cmd {id, vault, reveal, secretId} ->|
  |                                         | kiểm quyền; hiện hộp xác nhận native
  |                                         |<-- người dùng đồng ý / từ chối
  |<---- ack {ok:true} --------------------|
  |<---- secret {secretId,value,expiresAt} -|   // ~30 giây
  | hiển thị; xoá khi hết hạn / vào nền     |
```

- **Từ chối hoặc hết hạn xác nhận:** `ack {ok:false, error:"denied"|"expired"}`.
- **Giá trị không được lưu** ở client, không vào `snapshot`, không vào log.
- **Mỗi lần reveal** ghi kiểm toán: thiết bị, `secretId`, kết quả, thời điểm.

## 4. Mất kết nối

- **Phát hiện:** im lặng quá 30 giây ở một phía thì đóng luồng (đứt TCP thật thì biết ngay).
- **Điện thoại:** giữ giao diện cuối, làm mờ, timer đếm theo mốc cuối; không dial (là listener).
- **Host:** thử lại sau ~1 giây, timeout 5 giây mỗi lần; sau 10 giây không được thì báo "mất kết nối" và giảm tần suất thử (vẫn quét Bonjour/USB).
- **Kết nối lại:** chạy từ `hello`; lệnh chưa có `ack` gửi lại cùng `id`.

## 5. Ghép cặp (một lần, mọi transport)

```
Host                                      Điện thoại
  | sinh lời mời {hostId,hostFp,token,hạn} |
  | hiện QR                                |
  |                                        | quét QR: ghim hostFp, giữ token
  |                                        | bật listener, quảng bá pair=1
  |---- dial, mutual TLS ----------------->|
  |<---- pair {proof=HMAC(token,phoneFp‖hostFp)}
  | kiểm proof; hỏi người dùng (Mac)       |
  | đồng ý: ghim phoneFp; huỷ token        |
  |---- pairResult {ok:true} ------------->|
  |                                        | kiểm chứng chỉ host == hostFp đã ghim
```

- **Token** dùng một lần, hết hạn ngắn (đề xuất 2 phút).
- **Hỏi sau khi proof đúng:** máy không có lời mời không bao giờ làm hiện hộp xác nhận; điện thoại chờ `pairResult` tới 65 giây để người dùng kịp trả lời. Từ chối cũng huỷ token.
- **Thêm Kindle ([ADR 0017](adr/0017-kindle-panel.md)):** cắm Kindle qua USB → Thiết bị → Ghép Kindle đang cắm (app tự ghi `pocketdesk.json` vào thư mục gốc; không thấy Kindle thì hỏi chỗ lưu để chép tay; ghép lại cùng Kindle thì thay panel cũ theo serial USB; đã cài KOReader + plugin) → mở PocketDesk trong menu KOReader. Quên Kindle → xác nhận → token hết hiệu lực ngay.
- **Thu hồi:** xoá thiết bị ở host (xoá vân tay, ngừng dial); quên host ở điện thoại (xoá vân tay, ngừng nhận).
- **Cần review bảo mật** trước khi phát hành ([ADR 0004](adr/0004-security-pairing-and-secrets.md)).

## 6. Phát hiện theo transport

- **LAN:** điện thoại quảng bá Bonjour `_pocketdesk._tcp` (TXT: `id`, `pv`, `pair`); host browse, lọc theo `id` đã ghép (hoặc `pair=1` khi đang ghép), dial.
- **USB iOS:** host nghe attach/detach của usbmuxd; thấy iPhone đã ghép thì kết nối tới cổng listener, nhận một luồng TCP. App iOS phải ở foreground, giữ màn sáng.
- **USB Android:** host theo dõi `adb track-devices`; có thiết bị thì chạy `adb -s <serial> forward tcp:<local> tcp:<port>`, rồi dial `127.0.0.1:<local>`. AOA là phương án thay thế ([ADR 0003](adr/0003-connection-roles-and-transports.md)).
- **Ưu tiên:** USB trước LAN; rút cáp thì tự quay về LAN nếu đã ghép.

## 7. Agent gọi lệnh ([ADR 0006](adr/0006-agent-control-surface.md), [ADR 0033](adr/0033-agent-controls-the-whole-app.md))

```
Client agent --stdio MCP--> deskctl mcp --IPC cục bộ--> Host: app
                                                         | principal = agent:<nhãn>
                                                         | có lease chưa
                                                         | rời khỏi Mac hoặc không hoàn tác: hiện phê duyệt, agent chờ
                                                         | chạy module, ghi kiểm toán
                                  <---- kết quả văn bản (id cần cho lệnh sau) hoặc job
```

- **Lệnh dài** quá 20 giây trả `job`; đọc tiếp bằng `agent.job`, dừng lần nhập Jira bằng `jira.cancel`.
- **Lease:** người ở Mac bật 1 giờ, dùng chung cho mọi agent, hết giờ tự khoá. Khoá trong lúc hộp thoại mở thì lệnh đang chờ cũng bị từ chối.
- **Xoá task** chạy ngay và chỉ xoá bản trong PocketDesk; ADO và Jira không đổi.
- **Chờ duyệt không chặn ai:** đồng hồ, điện thoại và UI Mac vẫn chạy khi hộp thoại đang mở.
- **Bí mật:** `list` trả bản che; `reveal` cho agent là quyền riêng, phê duyệt từng lần.
- **Cấp và thu hồi quyền** trong app host.

## 8. Điều khiển Mac từ điện thoại

```
Điện thoại                                Host
  |---- cmd {id, control, volume.set, 40} ->|
  |                                         | app: tầng "thấp", thiết bị có quyền
  |                                         | gọi SystemControl (native) đặt âm lượng
  |<---- ack {cmdId,ok} --------------------|
  |<---- snapshot {control,rev+1,volume:40}-|
```

- **Lệnh tầng cao** (khoá, ngủ): host hiện hộp xác nhận trước khi gọi `SystemControl`; từ chối trả `ack {ok:false, error:"denied"}`.
- **Âm lượng đổi ở host** (phím, app khác) cũng phát `snapshot` mới, nên thanh trượt trên điện thoại luôn theo giá trị thật.
- **Trả lời phê duyệt của agent từ điện thoại** là lệnh tầng cao: host phát yêu cầu chờ trong state, điện thoại gửi `cmd` duyệt/từ chối, host kiểm lại quyền rồi chuyển kết quả cho agent.

## 9. Dùng điện thoại không có Mac ([ADR 0009](adr/0009-phone-standalone-sources.md))

- **Mở app:** vào thẳng danh sách nguồn `Điện thoại`; không có màn ghép cặp chặn ở đầu.
- **Lệnh:** UI gửi cùng `Command` như với Mac, nhưng vào `LocalEngine` ngay trên máy (`Principal::LocalUser`, không cần xác nhận); lưu `focus.json` trong thư mục riêng của app.
- **Đồng hồ:** `LocalEngine` chỉ thức lúc pha Pomodoro hết (tối đa mỗi 30 giây, vì đồng hồ đơn điệu dừng khi máy ngủ) hoặc khi có lệnh; UI tự đếm từ `endsAt`. Hết pha thì hệ điều hành báo (Android `AlarmManager`, iOS `UNNotificationRequest`), app không cần thức ở nền.
- **Chọn nguồn:** Cài đặt › Nguồn dữ liệu. Chọn `Mac` khi chưa ghép thì mở trang ghép cặp; ghép xong tự chọn `Mac`, quên Mac thì quay về `Điện thoại`.
- **Hai mục Hôm nay và Tuần ([ADR 0032](adr/0032-today-on-the-phone.md)):** Hôm nay gồm `Đang làm`, hàng chờ theo dự án (mỗi dự án một dòng có nút `Focus`, chạm để mở việc — [ADR 0034](adr/0034-focus-by-project.md)) và thói quen, lọc theo Văn phòng/Ở nhà theo giờ của điện thoại; Tuần chọn một ngày, `Chưa xếp` hoặc `Tất cả`. Nguồn Điện thoại chưa có dự án nên Hôm nay là danh sách phẳng, thêm nhóm `Chưa xếp` ở cuối.
- **Dời việc:** vuốt trái chuyển việc sang ngày sau và đưa ra khỏi `Đang làm`; Hoàn tác trả lại ngày, trạng thái và `Đang làm` cũ. Xoá nằm trong trang sửa.
- **Quá giờ ([ADR 0016](adr/0016-pomodoro-overtime.md), mặc định đổi bởi [ADR 0020](adr/0020-auto-advance-by-default.md)):** mặc định hết 25 phút là ghi vòng và vào nghỉ ngay, hết nghỉ tự chạy vòng tiếp theo, tối đa một bộ 4 vòng: sau nghỉ dài, hoặc khi tick đến trễ quá 1 phút (máy ngủ), đồng hồ chờ bấm ([ADR 0042](adr/0042-auto-advance-one-set.md)). Cài đặt > Pomodoro trên Mac cho bật lại quá giờ (tối đa 5–30 phút): đồng hồ đếm lên `+0:01`, nút `Tạm dừng` đổi thành `Nghỉ`, hết hạn bù thì nghỉ tự bắt đầu; và cho tắt tự chạy vòng kế (hết nghỉ thì chờ bấm `Tiếp tục`).
- **Bắt đầu phiên trên điện thoại ([ADR 0015](adr/0015-focus-mode-chosen-at-start.md)):** chạm vòng tròn để đưa task vào `Đang làm`, rồi **chạm** nút nổi để chạy Pomodoro 25 phút, **nhấn giữ** để chạy Timer đếm lên; không còn công tắc chế độ trong header. Đang chạy mà muốn đổi thì chạm nhãn chế độ trên màn Focus: thời gian đã làm được mang sang đồng hồ kia (Timer 7 phút → Pomodoro còn 18 phút). Trong giờ nghỉ thì lõi từ chối, nhãn không bấm được.
- **Không gộp:** đổi nguồn chỉ đổi danh sách đang hiện; task của hai nguồn không bao giờ trộn.
- **Lịch sử focus đi một chiều về Mac:** khi điện thoại nối lại, phần lịch sử của nguồn `Điện thoại` chưa gửi đi theo một lệnh `focus.importHistory`; `ack` ok thì điện thoại dời watermark. Gửi lại sau khi rớt mạng là vô hại, host khử trùng. Task thì vẫn không trộn ([ADR 0013](adr/0013-local-analytics.md)).

## 10. App Mac ([ADR 0011](adr/0011-macos-admin-window.md))

- **Mở app:** cửa sổ chính, trang Hôm nay. Chưa có task thì hiện hướng dẫn "Thêm task…"; chân sidebar báo trạng thái điện thoại khi đã ghép ít nhất một máy, bấm vào sang trang Thiết bị.
- **Chuyển trang:** sidebar có Hôm nay, Nguồn, Cài đặt. Hôm nay có nút chuyển Hôm nay / Tuần / Danh sách; Nguồn có nút chuyển Nguồn / Jira khi đã nối Jira; Cài đặt › Trang khác mở Dự án & thói quen, Thống kê, Âm thanh, Thiết bị, Hoạt động, mỗi trang có nút quay lại ([ADR 0043](adr/0043-three-item-sidebar.md)).
- **Focus theo dự án ([ADR 0034](adr/0034-focus-by-project.md)):** bấm `Focus` ở dòng dự án trong Hôm nay, không cần chọn việc. Cửa sổ Focus liệt kê việc hôm nay của dự án: bấm một việc để đồng hồ chạy cho riêng nó, `Cả dự án` hoặc `Xong` để quay ra; vòng đang chạy không bị ngắt.
- **Ghi giờ dự án vào việc:** giờ chạy ở mức dự án chờ trong sheet `Chốt giờ`, theo dự án và ngày. Lúc nào tiện (thường là cuối ngày) thì chọn việc, ghi hết hoặc một phần; việc đó hiện ngay bên dưới để ghi lên ADO.
- **Focus theo việc:** tick task → chọn Pomodoro/Timer trên thẻ phiên ở đầu Hôm nay, hoặc trên toolbar của Tuần và Danh sách (đổi được cả khi đang chạy, trừ lúc nghỉ) → Bắt đầu focus → mở cửa sổ Focus; menu bar hiện pha và giờ còn lại. Điện thoại đã ghép thấy cùng phiên.
- **Phiên đang chạy:** thẻ phiên ở đầu Hôm nay hiện đồng hồ và việc đang làm, có `Tạm dừng` và `Mở Focus`; ở các trang khác, đồng hồ và nút tạm dừng nằm ở chân sidebar, bấm vào để về Hôm nay.
- **Cài đặt:** trang `Cài đặt` trong sidebar, không có cửa sổ riêng; ⌘, và mục `Cài đặt…` trên menu bar đều chuyển cửa sổ chính sang trang này.
- **Chỉ thanh menu:** Cài đặt › Hiển thị › `Chỉ thanh menu` ẩn icon Dock và không mở cửa sổ chính lúc khởi động. Mở cửa sổ, Focus và Cài đặt từ icon trên thanh menu; icon này luôn có ở cả hai chế độ.
- **Thêm task:** ⌘N (File › Task mới) đưa con trỏ vào ô "Thêm task…", Return để thêm.
- **Hôm nay** ([ADR 0030](adr/0030-areas-today-and-office-hours.md)): `Đang làm` (task trong phiên focus, nhắc khi quá 3 việc), rồi mỗi dự án một dòng (số việc chờ, số việc trễ, giờ chưa ghi vào việc), bấm để mở danh sách việc của hôm nay và việc trễ; chỉ hiện task lá, tên task cha là nhãn. Bấm vòng tròn để đưa việc vào hoặc trả về hàng chờ; đang focus thì `Chuyển sang` đổi việc mà không dừng đồng hồ. Task thêm ở đây nhận ngày hôm nay.
- **Nhắc ở đầu trang Hôm nay:** hết giờ văn phòng còn việc thì `Dời sang` ngày làm việc sau; có việc trễ thì `Xếp lại` (chia đều, nhận hết hôm nay, bỏ khỏi tuần); ADO gợi ý một dự án chưa có thì `Tạo dự án`.
- **Tuần:** lưới dự án × ngày, cột đầu là **Chưa xếp**. Kéo thẻ sang cột khác để đổi ngày, sang hàng khác để đổi dự án. Nút ‹ › và `Tuần này` đổi tuần, `Cuối tuần` thêm T7 và CN. Không kéo được (bàn phím, VoiceOver) thì chuột phải thẻ › `Chuyển sang`, hoặc đổi `Ngày dự kiến` và `Dự án` trong inspector. Bỏ một task con khỏi tuần khi task cha có ngày thì ngày đó chuyển xuống các con còn lại. Agent xếp cả tuần một lượt bằng `batch` ([agent](agent.md)).
- **Bộ lọc nơi làm** (Hôm nay và Tuần): tự chọn Văn phòng hoặc Ở nhà theo giờ văn phòng, đổi tay có hiệu lực tới lần chuyển khung kế tiếp. Task chưa có dự án hiện ở cả hai.
- **Thói quen** ([ADR 0031](adr/0031-habits.md)): một dòng trong Hôm nay vào ngày có buổi, đánh dấu xong, `+1` nếu tính theo số lượng, hoặc `Focus` để chạy đồng hồ mà không cần task. Lỡ buổi của thói quen không hàng ngày thì ngày nghỉ kế tiếp trong tuần mời bù, `Bỏ qua` để thôi.
- **Trang Dự án & thói quen:** thêm, sửa, tạm dừng dự án; đặt thói quen và giờ văn phòng.
- **Tìm task:** ô tìm trên toolbar lọc Hôm nay, Tuần và Danh sách; khớp chuỗi con, bỏ dấu và hoa thường ("viec nha" ra "Việc nhà"), `#12` tìm theo id. Task con khớp thì giữ cả thẻ cha.
- **Sửa task:** chọn dòng → inspector (tên, ưu tiên, parent, ghi chú, ước lượng theo pomodoro; chữ gửi khi rời ô); chuột phải: Sửa, Thêm task con, Hoàn thành/Mở lại, Xoá.
- **Xoá task:** ⌘⌫ (Edit › Xoá task) hoặc nút thùng rác. Task không có con xoá ngay, ⌘Z thêm lại (id mới, không giữ trạng thái chọn); task có con hỏi "Xoá cả task con" / "Giữ lại".
- **Ghép điện thoại:** Thiết bị → Ghép điện thoại → sheet QR đếm ngược 2 phút → điện thoại quét → hộp xác nhận native → sheet tự đóng, máy mới hiện "Đang nối".
- **Lệnh tầng cao từ điện thoại** (xoá task): hộp xác nhận native trên Mac; kết quả vào trang Hoạt động.
- **Thu hồi:** Thiết bị → `Quên…` ở dòng của máy → Quên thiết bị → xác nhận; phiên bị ngắt ngay.
- **Kiểm toán:** Hoạt động nhóm theo ngày, tên lệnh tiếng Việt (di chuột thấy `module.action`); lọc "Không thành công" để xem lệnh bị từ chối hoặc hết hạn, "Tổng hợp" để đếm số lần mỗi lệnh và thấy lệnh chưa ai dùng. Nối và ngắt kết nối cũng vào đây.
- **Thống kê:** trang Thống kê gộp lịch sử focus ngay trên máy — hôm nay, 14 ngày, theo giờ, tỷ lệ hoàn thành vòng, điểm bỏ dở, Pomodoro/Timer, Mac/điện thoại, thời gian thật so với ước lượng, tổng theo dự án. Chỉ tính lại khi trang đang mở.
- **Nguồn:** Mac này (đang dùng, số task, `rev`, lưu lần cuối, thư mục); Azure DevOps tạm dừng; điện thoại nào đang nhận cập nhật.
- **Cập nhật khi điện thoại sửa:** host phát `StateChanged {module}`, Mac đọc lại snapshot.
