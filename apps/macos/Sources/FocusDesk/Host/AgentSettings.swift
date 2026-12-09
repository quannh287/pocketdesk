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
                LabeledContent("Quyền") {
                    if minutesLeft > 0 {
                        Label("Cho phép ra lệnh · còn \(minutesLeft) phút", systemImage: "bolt.circle.fill")
                            .foregroundStyle(Color.positive)
                    } else {
                        Label("Chỉ đọc", systemImage: "eye").foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Cho phép 1 giờ") { host.setAgentLease(minutes: 60) }
                    .disabled(minutesLeft > 0)
                Button("Khoá lại") { host.setAgentLease(minutes: 0) }
                    .disabled(minutesLeft <= 0)
            }
            Toggle("Cho xoá task không hỏi lại", isOn: Binding(
                get: { host.agentDeleteAllowed },
                set: { host.setAgentDelete($0) }
            ))
            .disabled(minutesLeft <= 0)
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
            Text("Agent đọc task và nhật ký bất cứ lúc nào. Thêm, sửa hay chạy Pomodoro thì cần cho phép ở đây; xoá task hỏi lại từng lần trừ khi bật công tắc trên, và công tắc tự tắt khi hết quyền. Cài xong phải khởi động lại agent thì nó mới thấy PocketDesk.")
        }
        .task { agents = Agent.list() }
    }

    private var minutesLeft: Int {
        Int((Double(host.agentLeaseUntil) / 1000 - Date.now.timeIntervalSince1970) / 60) + 1
    }

    private func run(_ command: String, _ key: String) {
        let result = Agent.run(command, key)
        if result == nil || result?.status != 0 {
            host.error = String(localized: "deskctl \(command) \(key) thất bại: \(result?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? String(localized: "không tìm thấy deskctl trong app bundle"))")
        }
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
        (run("status")?.output ?? "").split(separator: "\n").compactMap {
            let f = $0.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 4 else { return nil }
            return Entry(key: String(f[0]), label: String(f[1]), state: String(f[3]))
        }
    }

    /// `nil` only when `deskctl` is not in the bundle or would not launch; a non-zero `status` is
    /// a failed command and its message is on stderr, so both streams share one pipe.
    @discardableResult static func run(_ command: String, _ argument: String? = nil) -> (output: String, status: Int32)? {
        guard let tool else { return nil }
        let task = Process()
        task.executableURL = tool
        task.arguments = [command] + (argument.map { [$0] } ?? [])
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        guard (try? task.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (String(decoding: data, as: UTF8.self), task.terminationStatus)
    }
}
#endif
