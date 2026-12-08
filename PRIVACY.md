# Privacy

Pocketdesk không gửi dữ liệu của bạn đi đâu cả.

## Kết nối ra ngoài

**Không có.** App không gọi máy chủ nào của chúng tôi, không có analytics SDK, không có crash reporter, không có relay đám mây ([ADR 0003](docs/adr/0003-connection-roles-and-transports.md)).

Kết nối duy nhất app tạo ra là giữa Mac và điện thoại **của bạn**, trong mạng nội bộ hoặc qua cáp USB, mã hoá TLS 1.3 mutual với chứng chỉ ghim vân tay ([ADR 0004](docs/adr/0004-security-pairing-and-secrets.md)). Không có bước nào đi qua Internet.

Khi bật đồng bộ ADO (hiện đang tạm bỏ, [ADR 0008](docs/adr/0008-local-todo-instead-of-ado-sync.md)) app sẽ gọi tổ chức Azure DevOps bạn tự nhập. Mục này sẽ được cập nhật khi tính năng đó quay lại.

## Dữ liệu lưu ở đâu

Trên Mac, trong `~/Library/Application Support/PocketDesk/`:

| File | Nội dung |
|---|---|
| `focus.json` | Task, lựa chọn, và lịch sử focus (xem dưới) |
| `audit.jsonl` | Một dòng cho mỗi lệnh và mỗi lần nối/ngắt: thời điểm, ai gọi, lệnh gì, kết quả. **Không bao giờ chứa tham số của lệnh.** |
| `devices.json` | Điện thoại đã ghép: id, vân tay chứng chỉ, tên |
| `identity.json` | Chứng chỉ TLS của Mac này (quyền `600`) |

Trên điện thoại, cùng cấu trúc trong thư mục dữ liệu riêng của app.

PAT của Azure DevOps nằm trong Keychain, không bao giờ ghi ra file hay log.

## Thống kê

Trang **Thống kê** trên Mac đọc `focus.json` và `audit.jsonl` ngay trên máy ([ADR 0013](docs/adr/0013-local-analytics.md)). Không có số nào rời khỏi máy.

Điện thoại chạy độc lập giữ lịch sử của riêng nó và chỉ đẩy sang Mac **đã ghép của bạn** khi nối lại, trên cùng kênh mã hoá đó.

## Xoá

Xoá thư mục dữ liệu ở trên là xoá sạch. Xoá riêng `focus.json` thì mất task và lịch sử; xoá riêng `audit.jsonl` thì mất nhật ký.
