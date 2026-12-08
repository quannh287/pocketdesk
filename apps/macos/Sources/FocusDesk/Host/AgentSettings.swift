#if os(macOS)
import SwiftUI

/// Agents on this Mac (Claude Code, Codex) reach the host through a local socket. Reading is
/// always theirs; running commands needs a lease granted here, and high-risk ones still ask.
struct AgentSection: View {
    @Environment(HostModel.self) private var host
    @State private var agents: [Agent.Entry] = []

    var body: some View {
        Section {
            // The lease runs out on its own, so the row has to re-read the clock, not an event.
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                let left = Int((Double(host.agentLeaseUntil) / 1000 - Date.now.timeIntervalSince1970) / 60) + 1
                LabeledContent("Quyền") {
                    if left > 0 {
                        Label("Cho phép ra lệnh · còn \(left) phút", systemImage: "bolt.circle.fill")
                            .foregroundStyle(Color.positive)
                    } else {
                        Label("Chỉ đọc", systemImage: "eye").foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Cho phép 1 giờ") { host.setAgentLease(minutes: 60) }
                Button("Khoá lại") { host.setAgentLease(minutes: 0) }
            }
            ForEach(agents) { a in
                LabeledContent {
                    HStack(spacing: 10) {
                        switch a.state {
                        case "installed": Label("Đã cài", systemImage: "checkmark.circle.fill").foregroundStyle(Color.positive)
                        case "absent": Label("Chưa cài", systemImage: "circle.dashed").foregroundStyle(.secondary)
                        default: Label("Chưa dùng trên máy này", systemImage: "minus.circle").foregroundStyle(Color.fg3)
                        }
                        if a.state == "installed" {
                            Button("Gỡ") { run("uninstall", a.key) }
                        } else {
                            Button("Cài") { run("install", a.key) }.disabled(a.state == "missing")
                        }
                    }
                } label: {
                    Text(verbatim: a.label)
                }
            }
            if agents.isEmpty {
                Text("Mục này cần bản cài trong /Applications (scripts/macos-app.sh).").foregroundStyle(.secondary)
            }
        } header: {
            Text("Agent")
        } footer: {
            Text("Agent đọc task và nhật ký bất cứ lúc nào. Thêm, sửa hay chạy Pomodoro thì cần cho phép ở đây; xoá task vẫn hỏi lại từng lần. Cài xong phải khởi động lại agent thì nó mới thấy PocketDesk.")
        }
        .task { agents = Agent.list() }
    }

    private func run(_ command: String, _ key: String) {
        Agent.run(command, key)
        agents = Agent.list()
    }
}

/// `deskctl` ships inside the app bundle, so Settings can register it without a Rust toolchain.
enum Agent {
    struct Entry: Identifiable {
        let key: String, label: String, state: String
        var id: String { key }
    }

    /// Only the copy inside the bundle: a `cargo install` on PATH can be an older build whose
    /// output this parser no longer understands.
    static var tool: URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/deskctl")
        return FileManager.default.isExecutableFile(atPath: bundled.path) ? bundled : nil
    }

    /// `deskctl status` prints one tab-separated line per agent: key, name, path, state.
    static func list() -> [Entry] {
        (run("status") ?? "").split(separator: "\n").compactMap {
            let f = $0.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 4 else { return nil }
            return Entry(key: String(f[0]), label: String(f[1]), state: String(f[3]))
        }
    }

    @discardableResult static func run(_ command: String, _ argument: String? = nil) -> String? {
        guard let tool else { return nil }
        let task = Process()
        task.executableURL = tool
        task.arguments = [command] + (argument.map { [$0] } ?? [])
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        guard (try? task.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
