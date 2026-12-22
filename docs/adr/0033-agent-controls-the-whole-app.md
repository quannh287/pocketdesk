# ADR 0033 — Agent điều khiển mọi phần của app, người chỉ duyệt thứ rời khỏi Mac

**Trạng thái:** Accepted. **Ngày:** 2026-12-22. Mở rộng [ADR 0006](0006-agent-control-surface.md), sửa phần duyệt lệnh xoá của agent trong [ADR 0004](0004-security-pairing-and-secrets.md).

## Bối cảnh

- Agent mới điều khiển được module `focus`. ADO, Jira, thiết bị, âm thanh, cài đặt và điều hướng chỉ có trên UI Mac.
- `App::dispatch` giữ khoá `App` trong lúc chờ người duyệt, nên một hộp thoại của agent làm đứng đồng hồ, điện thoại và cả UI Mac tới 30 giây.
- Hộp thoại chỉ ghi tên lệnh, không ghi lệnh đó đụng vào cái gì.

## Quyết định

- **Lease mở toàn bộ app.** Có lease thì agent chạy ngay mọi lệnh Low và High, gồm cả xoá task. Bỏ công tắc "Cho xoá task không hỏi lại".
- **Xoá chỉ là xoá bản trong PocketDesk.** Không có gì được gửi lên ADO hay Jira; item còn trong sprint sẽ về lại ở lần đồng bộ sau.
- **Top hỏi từng lần, không có cách tắt:** ghi lên ADO, nhập Jira thật, đổi hoặc xoá kết nối, đổi mapping, gỡ thiết bị, khoá mới, thêm Kindle. Tiêu chí: rời khỏi Mac này, hoặc không hoàn tác được.
- **Agent không có đường tới:** PAT và token (đọc lẫn ghi), `host` của ADO và `site` của Jira (đổi được là gửi token đã lưu sang máy chủ khác), lease của chính nó, `applySync`/`applyPush`, `importHistory`/`markExported` (làm giả lịch sử).
- **Hai đường trong host.** `focus` và `sound` vẫn qua module. Phần còn lại ở `agent_ops`: cùng cổng quyền và nhật ký, nhưng không đăng ký vào `App`, nên điện thoại không gọi được.
- **App tự trả lời phần của app.** Cài đặt, trang, mix nhạc và ghim cửa sổ sống ở Swift; host gửi `HostEvent::AppRequested {id, action, args}` và chờ `answer_app` tối đa 10 giây.
- **Chờ duyệt không giữ khoá** (`dispatch_shared`, `permit`). Quyền được đọc lại sau khi người trả lời, nên khoá lease trong lúc hộp thoại mở thì bấm "Cho phép" cũng vô hiệu.
- **Hộp thoại ghi rõ đối tượng** (tên task, dòng ADO, thay đổi cấu hình), và Return là "Từ chối" vì hộp thoại giành focus của chỗ đang gõ.
- **Lệnh quá 20 giây thành job:** trả `{job, running}`, đọc tiếp bằng `agent.job`.

## Phương án đã loại

- **Mỗi lệnh một tool MCP:** vài chục tool chiếm ngữ cảnh của agent ngay cả khi không dùng.
- **Đăng ký module rỗng cho ADO, thiết bị, app:** điện thoại có quyền Low trên mọi module nên sẽ gọi được.
- **Để agent bấm UI qua Trợ năng:** không qua nhật ký và không phân tầng rủi ro được.

## Hệ quả

- Lease giờ rộng hơn hẳn: agent bị lừa trong một giờ đó xoá được mọi task cục bộ mà không ai được hỏi.
- `ado.push` lấy `rev` và số giờ đo từ host; agent chỉ chọn dòng và giá trị muốn ghi.
- Tiêu đề và ghi chú trả về là dữ liệu của người khác; mô tả tool nhắc agent điều đó, nhưng không ngăn được prompt injection.
- Chưa có quyền theo từng agent, và nhãn agent vẫn do nó tự khai.
