# Privacy

Pocketdesk không gửi dữ liệu của bạn đi đâu cả.

## Kết nối ra ngoài

**Không có máy chủ nào của chúng tôi.** Không analytics SDK, không crash reporter, không relay đám mây ([ADR 0003](docs/adr/0003-connection-roles-and-transports.md)).

Kết nối giữa Mac và điện thoại **của bạn** đi trong mạng nội bộ hoặc qua cáp USB, mã hoá TLS 1.3 mutual với chứng chỉ ghim vân tay ([ADR 0004](docs/adr/0004-security-pairing-and-secrets.md)). Không bước nào qua Internet.

**Một ngoại lệ, do bạn bật:** nếu bạn nhập tổ chức Azure DevOps và một PAT ở trang Nguồn, app gọi thẳng tổ chức đó ([ADR 0021](docs/adr/0021-ado-sync-with-a-pat.md)) — chỉ nơi bạn nhập, không qua trung gian nào. Chưa nhập thì app không mở kết nối Internet nào cả.

App đọc sprint hiện tại của bạn, và **chỉ ghi lên ADO khi bạn bấm xác nhận trên bảng chốt cuối ngày** — không có đường nào ghi tự động. Bản Android không có phần này: engine trên điện thoại không kèm tầng ADO.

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

Trên điện thoại, cùng cấu trúc trong thư mục dữ liệu riêng của app.

PAT của Azure DevOps nằm trong Keychain (`dev.pocketdesk.mac`, mục `ado-pat`), không bao giờ ghi ra file hay log, và **không bao giờ gửi sang điện thoại** — nó nằm ngoài mọi snapshot mà điện thoại nhận được. Xoá kết nối ở trang Nguồn là xoá nó khỏi Keychain.

## Thống kê

Trang **Thống kê** trên Mac đọc `focus.json` và `audit.jsonl` ngay trên máy ([ADR 0013](docs/adr/0013-local-analytics.md)). Không có số nào rời khỏi máy.

Điện thoại chạy độc lập giữ lịch sử của riêng nó và chỉ đẩy sang Mac **đã ghép của bạn** khi nối lại, trên cùng kênh mã hoá đó.

## Xoá

Xoá thư mục dữ liệu ở trên là xoá sạch. Xoá riêng `focus.json` thì mất task và lịch sử; xoá riêng `audit.jsonl` thì mất nhật ký.
