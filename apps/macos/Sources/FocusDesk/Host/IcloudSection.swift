#if os(macOS)
import PocketHostFFI
import SwiftUI

/// Sharing this Mac's tasks with the person's other Macs through iCloud Drive (ADR 0038).
struct IcloudSection: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        Section {
            Toggle("Dùng chung task với các Mac khác của bạn", isOn: Binding(get: { host.icloudOn }, set: { host.setIcloud($0) }))
                .disabled(!host.isReady)
            if host.icloudOn { status }
        } header: {
            Label("iCloud Drive", systemImage: "icloud")
        } footer: {
            Text("Task, dự án, thói quen và lịch sử nằm trong thư mục Pocketdesk trên iCloud Drive của bạn, gồm cả tiêu đề và ghi chú task từ ADO. Token và thiết bị đã ghép không được đưa lên. Dùng mỗi lúc một Mac: sửa trên cả hai khi chưa đồng bộ thì bạn phải chọn giữ một bản.")
        }
    }

    @ViewBuilder private var status: some View {
        switch host.icloud {
        case .off:
            LabeledContent("Trạng thái", value: String(localized: "Đang kiểm tra…"))
        case .synced(let at):
            LabeledContent("Trạng thái") { Label("Đã khớp với iCloud", systemImage: "checkmark.circle.fill").foregroundStyle(Color.positive) }
            if let at { LabeledContent("Bản trên iCloud", value: viDateTime(HostModel.date(at))) }
        case .waiting:
            Label("Có bản mới từ Mac khác, sẽ nhận khi phiên focus kết thúc.", systemImage: "clock")
        case .unavailable:
            Label("iCloud Drive chưa bật trên Mac này. Bật trong Cài đặt Hệ thống, mục tài khoản Apple.", systemImage: "exclamationmark.icloud")
                .foregroundStyle(Color.accent)
        case .needsUpdate:
            Label("Bản trên iCloud do một phiên bản PocketDesk mới hơn ghi. Cập nhật app trên Mac này.", systemImage: "arrow.down.circle")
                .foregroundStyle(Color.accent)
        case .failed(let detail):
            ConnectionError(message: String(localized: "Không đọc hoặc ghi được bản trên iCloud Drive"), detail: detail)
        case .conflict(let mine, let theirs):
            Label("Hai Mac đã sửa khác nhau. Chọn một bản để giữ; bản kia được sao lưu trên Mac này.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Color.accent)
            side("Mac này", mine, button: "Giữ bản này", keepMine: true)
            side("\(theirs.device) (iCloud)", theirs, button: "Lấy bản này", keepMine: false)
        }
    }

    private func side(_ title: LocalizedStringKey, _ side: IcloudSide, button: LocalizedStringKey, keepMine: Bool) -> some View {
        LabeledContent {
            Button(button) { host.resolveIcloud(keepMine: keepMine) }
                // Taking the other copy would pull the task from under a running clock.
                .disabled(!keepMine && host.focus.isFocusing)
        } label: {
            Text(title)
            Text(HostModel.describe(side))
        }
    }
}
#endif
