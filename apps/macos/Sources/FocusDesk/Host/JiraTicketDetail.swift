#if os(macOS)
import SwiftUI
import PocketHostFFI

/// The Jira page's inspector: what one issue writes, why anything was left out, and the calls behind it.
struct JiraTicketDetail: View {
    @Environment(HostModel.self) private var host
    let ticket: JiraTicket
    let planned: Bool
    let showHistory: (UInt64) -> Void

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "\(JiraText.outcome(ticket.outcome, planned: planned)) · \(ticket.workItemType)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(ticket.title.isEmpty ? ticket.jiraKey : ticket.title)
                        .font(.title3.weight(.semibold)).textSelection(.enabled)
                }
                HStack(spacing: 14) {
                    if let url = JiraText.jiraURL(site: host.jira.site, key: ticket.jiraKey) {
                        Link(ticket.jiraKey, destination: url).help("Mở \(ticket.jiraKey) trên Jira")
                    }
                    if let id = ticket.adoId {
                        if let url = JiraText.adoURL(host.ado, id: id) {
                            Link(destination: url) { Text(verbatim: "#\(id)") }.help("Mở #\(String(id)) trên ADO")
                        }
                        Button("Lịch sử") { showHistory(id) }.help("Xem lịch sử #\(String(id))")
                    }
                }
                .buttonStyle(.plain).foregroundStyle(Color.accent)
            }
            if ticket.error != nil || !ticket.notes.isEmpty {
                Section {
                    if let e = ticket.error {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(HostErrors.text(e))
                                if let d = ticket.detail, !d.isEmpty {
                                    Text(d).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(6).textSelection(.enabled)
                                }
                            }
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.accent)
                        }
                    }
                    ForEach(Array(ticket.notes.enumerated()), id: \.offset) { _, n in
                        Label {
                            Text(JiraText.note(n))
                        } icon: {
                            Image(systemName: n.code == "commentsFailed" ? "exclamationmark.triangle.fill" : "info.circle")
                                .foregroundStyle(n.code == "commentsFailed" ? Color.accent : Color.fg2)
                        }
                    }
                }
            }
            if !ticket.changes.isEmpty {
                Section(changesTitle) {
                    ForEach(ticket.changes, id: \.name) { c in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(JiraText.field(c.name)).font(.caption).foregroundStyle(.secondary)
                            JiraChangeText(change: c)
                        }
                    }
                }
            }
            if !ticket.calls.isEmpty {
                Section {
                    DisclosureGroup("\(ticket.calls.count) lời gọi HTTP") {
                        ForEach(Array(ticket.calls.enumerated()), id: \.offset) { _, call in callRow(call) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var changesTitle: LocalizedStringKey {
        switch ticket.outcome {
        case .failed: "Chưa ghi được"
        case .skipped: "Khác nhau, không ghi"
        case .created, .updated: planned ? "Sẽ ghi lên ADO" : "Đã ghi"
        }
    }

    private func callRow(_ call: JiraCall) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(verbatim: "\(call.method) \(call.url)").font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                    .help(call.url)
                Spacer()
                Text(call.status.map(String.init) ?? String(localized: "không gửi")).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(call.durationMs) ms · \(call.retries) lần thử lại").font(.caption).foregroundStyle(.secondary)
            if let error = call.error {
                Text(error).font(.caption).foregroundStyle(Color.accent).lineLimit(3)
            }
            if call.request != nil || call.response != nil {
                DisclosureGroup("Nội dung gửi và nhận") {
                    if let request = call.request {
                        Text("Gửi").font(.caption.weight(.semibold))
                        Text(request).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    if let response = call.response {
                        Text("Nhận").font(.caption.weight(.semibold))
                        Text(response).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                .font(.caption)
            }
        }
    }
}

/// "In Progress → Done", or just the new value when ADO had none.
struct JiraChangeText: View {
    let change: JiraFieldDiff

    var body: some View {
        let to = JiraText.display(change.name, change.to)
        if change.from.isEmpty {
            Text(to).textSelection(.enabled)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(JiraText.display(change.name, change.from)).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary).accessibilityLabel("thành")
                Text(to)
            }
        }
    }
}
#endif
