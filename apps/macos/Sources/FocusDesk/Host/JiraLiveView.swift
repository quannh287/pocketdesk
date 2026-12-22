#if os(macOS)
import SwiftUI
import PocketHostFFI

extension JiraProgress {
    static let idle = JiraProgress(running: false, kind: nil, startedMs: 0, phase: .connecting,
                                   done: 0, total: 0, current: "", matched: 0, lines: [])
}

/// Which step a scan or a write is on, how far, and which issue: the run page and the import sheet share it.
struct JiraProgressBar: View {
    let progress: JiraProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(step).font(.callout.weight(.medium))
                Spacer()
                if progress.startedMs > 0 {
                    Text(Date(timeIntervalSince1970: Double(progress.startedMs) / 1000), style: .timer)
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("Thời gian đã chạy")
                }
            }
            if progress.phase == .connecting {
                ProgressView().progressViewStyle(.linear)
            } else {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                HStack {
                    Text("\(progress.done)/\(progress.total) issue").monospacedDigit()
                    if !progress.current.isEmpty { Text(verbatim: "· \(progress.current)") }
                    Spacer()
                    if progress.phase == .comparing {
                        Text("\(progress.lines.count) khác ADO · \(progress.matched) đã khớp").monospacedDigit()
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var step: LocalizedStringKey {
        switch progress.phase {
        case .connecting: "Đang kết nối và đọc issue từ Jira…"
        case .comparing: "Đang so từng issue với ADO…"
        case .writing: "Đang ghi lên ADO…"
        }
    }
}

/// The run in flight, issue by issue, newest on top.
struct JiraLiveView: View {
    @Environment(HostModel.self) private var host
    let progress: JiraProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Đang chạy \(JiraText.kind(progress.kind))").font(.title3.weight(.semibold))
                Spacer()
                Button("Dừng", systemImage: "stop.fill") { host.jiraCancel() }
            }
            .padding(16)
            JiraProgressBar(progress: progress)
                .padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            if progress.lines.isEmpty {
                ContentUnavailableView("Chưa thấy issue nào khác ADO", systemImage: "magnifyingglass",
                                       description: Text("Issue cần ghi sẽ hiện ở đây ngay khi so xong."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(Array(progress.lines.enumerated().reversed()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline) {
                        JiraOutcomeBadge(outcome: line.outcome, planned: progress.phase != .writing)
                        Text(line.title).lineLimit(1)
                        Spacer()
                        Text(line.jiraKey).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct JiraOutcomeBadge: View {
    let outcome: JiraOutcome
    /// Nothing was sent: a dry run, or an issue only compared so far.
    let planned: Bool

    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
            .frame(width: 84, alignment: .leading)
    }

    private var text: LocalizedStringKey {
        switch outcome {
        case .created: planned ? "Sẽ tạo" : "Tạo"
        case .updated: planned ? "Sẽ cập nhật" : "Cập nhật"
        case .skipped: "Bỏ qua"
        case .failed: "Hỏng"
        }
    }

    private var color: Color {
        switch outcome {
        case .created, .updated: .positive
        case .skipped: .fg3
        case .failed: .accent
        }
    }
}
#endif
