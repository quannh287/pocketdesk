# Privacy

Pocketdesk không gửi dữ liệu của bạn đi đâu, trừ những nơi chính bạn bật dưới đây.

## Kết nối ra ngoài

**Không có máy chủ nào của chúng tôi.** Không analytics SDK, không crash reporter, không relay đám mây ([ADR 0003](docs/adr/0003-connection-roles-and-transports.md)).

Kết nối giữa Mac và điện thoại **của bạn** đi trong mạng nội bộ hoặc qua cáp USB, mã hoá TLS 1.3 mutual với chứng chỉ ghim vân tay ([ADR 0004](docs/adr/0004-security-pairing-and-secrets.md)). Không bước nào qua Internet.

**Một ngoại lệ, do bạn bật:** nếu bạn nhập tổ chức Azure DevOps và một PAT ở trang Nguồn, app gọi thẳng tổ chức đó ([ADR 0021](docs/adr/0021-ado-sync-with-a-pat.md)) — chỉ nơi bạn nhập, không qua trung gian nào. Chưa nhập thì app không mở kết nối Internet nào cả.

App đọc sprint hiện tại của bạn, và **chỉ ghi lên ADO khi bạn bấm xác nhận trên bảng chốt cuối ngày** — không có đường nào ghi tự động. Bản Android không có phần này: engine trên điện thoại không kèm tầng ADO.

**Ngoại lệ thứ hai, cũng do bạn bật:** nếu bạn nhập site Atlassian, email và một API token ở trang Nguồn, app gọi thẳng site Jira đó để tìm issue của bạn ([ADR 0024](docs/adr/0024-jira-to-ado-ingest.md)) — chỉ nơi bạn nhập. App chỉ dựng bản xem trước (tạo/cập nhật gì trên ADO); **chỉ ghi lên ADO khi bạn bấm xác nhận trên sheet "Nhập từ Jira"**, không có đường ghi tự động.

**Ngoại lệ thứ ba, cũng do bạn bật:** nếu bạn bật "Dùng chung task với các Mac khác" ở trang Nguồn, app ghi `Pocketdesk/focus.json` vào iCloud Drive của bạn và macOS tải nó lên tài khoản Apple đó ([ADR 0038](docs/adr/0038-icloud-drive-handoff.md)). File chứa task (gồm tiêu đề và ghi chú của task ADO), dự án, thói quen, lịch sử focus và tên các Mac; app không mã hoá thêm. Token, khoá và thiết bị đã ghép không nằm trong đó. Tắt đi thì app ngừng đọc ghi nhưng không xoá file; muốn xoá, xoá thư mục Pocketdesk trên iCloud Drive.

## Dữ liệu lưu ở đâu

Trên Mac, trong `~/Library/Application Support/PocketDesk/`:

| File | Nội dung |
|---|---|
| `focus.json` | Task, lựa chọn, và lịch sử focus (xem dưới) |
| `audit.jsonl` | Một dòng cho mỗi lệnh và mỗi lần nối/ngắt: thời điểm, ai gọi, lệnh gì, kết quả. **Không bao giờ chứa tham số của lệnh.** |
| `devices.json` | Điện thoại đã ghép: id, vân tay chứng chỉ, tên |
| `identity.json` | Chứng chỉ TLS của Mac này (quyền `600`) |
| `ado.json` | Tổ chức/project/team ADO bạn nhập (quyền `600`). **Trên Mac không chứa PAT.** |
| `ado-pending.json` | Chỉ tồn tại trong lúc đang ghi lên ADO; xoá khi xong (quyền `600`) |
| `jira.json` | Site/email Jira, JQL thêm, field khoá, area path/sprint root bạn nhập (quyền `600`). **Trên Mac không chứa token.** |
| `jira-rules.json` | Mapping issue type/status/priority → ADO, sửa được qua màn Mappings ([ADR 0027](docs/adr/0027-jira-sync-depth.md)) hoặc tự tạo file, ghi đè mặc định biên dịch sẵn |
| `jira-runs.json` | Lịch sử tối đa 50 lần "Nhập từ Jira" gần nhất: issue nào tạo/cập nhật/hỏng, cộng toàn bộ request/response HTTP đã gọi cho từng ticket ([ADR 0027](docs/adr/0027-jira-sync-depth.md)). Không phải secret, nhưng chứa nguyên văn summary/field issue — chỉ nằm trên máy này. |
| `jira-comments.json` | Map comment Jira đã đồng bộ sang comment ADO nào, để lần sau sửa thay vì tạo trùng (chỉ ghi khi bật "Đồng bộ comment") |
| `icloud.json` | Đã bật dùng chung qua iCloud chưa, và phiên bản cuối máy này đã thấy |
| `backups/` | Bản task bạn không chọn khi hai Mac sửa khác nhau; app không tự xoá |
| `ado-writes.json` | Rev nào của work item nào do chính host này ghi ra — dùng để Item History phân biệt sync/thủ công, không phải secret |

Trên điện thoại, cùng cấu trúc trong thư mục dữ liệu riêng của app.

PAT của Azure DevOps nằm trong Keychain (`dev.pocketdesk.mac`, mục `ado-pat`), không bao giờ ghi ra file hay log, và **không bao giờ gửi sang điện thoại** — nó nằm ngoài mọi snapshot mà điện thoại nhận được. Token API của Jira nằm cạnh đó trong Keychain (mục `jira-token`), cùng quy tắc. Xoá kết nối ở trang Nguồn là xoá nó khỏi Keychain.

## Thống kê

Trang **Thống kê** trên Mac đọc `focus.json` và `audit.jsonl` ngay trên máy ([ADR 0013](docs/adr/0013-local-analytics.md)). Không có số nào rời khỏi máy, trừ lịch sử trong `focus.json` khi bạn bật dùng chung qua iCloud.

Điện thoại chạy độc lập giữ lịch sử của riêng nó và chỉ đẩy sang Mac **đã ghép của bạn** khi nối lại, trên cùng kênh mã hoá đó.

## Xoá

Xoá thư mục dữ liệu ở trên là xoá sạch. Xoá riêng `focus.json` thì mất task và lịch sử; xoá riêng `audit.jsonl` thì mất nhật ký.
