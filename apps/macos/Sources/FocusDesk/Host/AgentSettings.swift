#if os(macOS)
import SwiftUI

/// Agents on this Mac (Claude Code, Codex) reach the host through a local socket. Reading is
/// always theirs; running commands needs a lease granted here, and high-risk ones still ask.
struct AgentSection: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        Section {
            // The lease runs out on its own, so the row has to re-read the clock, not an event.
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                let left = Int((Double(host.agentLeaseUntil) / 1000 - Date.now.timeIntervalSince1970) / 60) + 1
                LabeledContent("Trạng thái") {
                    if left > 0 {
                        Label("Cho phép ra lệnh · còn \(left) phút", systemImage: "bolt.circle.fill")
                            .foregroundStyle(Color.positive)
                    } else {
                        Label("Chỉ đọc", systemImage: "eye")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Cho phép 1 giờ") { host.setAgentLease(minutes: 60) }
                Button("Khoá lại") { host.setAgentLease(minutes: 0) }
            }
        } header: {
            Text("Agent")
        } footer: {
            Text("Agent đọc task và nhật ký bất cứ lúc nào. Thêm, sửa hay chạy Pomodoro thì cần cho phép ở đây; xoá task vẫn hỏi lại từng lần. Cài bằng `deskctl install`.")
        }
    }
}
#endif
