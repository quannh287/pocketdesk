#if os(macOS)
import SwiftUI
import PocketHostFFI

/// One audit row in full: the readable labels the table shows, plus the raw strings behind them.
///
/// There is deliberately nothing more to show. The host writes who, what and the outcome and
/// never the arguments (PRIVACY.md), so a log that looks thin here is the log doing its job —
/// the note at the bottom says so rather than leaving a reader hunting for a missing field.
struct AuditDetail: View {
    let entry: ActivityPage.Entry
    let who: String
    let command: String
    let outcome: String

    private var r: AuditRecord { entry.r }

    var body: some View {
        Form {
            Section {
                LabeledContent("Thời điểm") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(entry.date.formatted(Date.FormatStyle(date: .long, time: .standard).locale(Locale(identifier: "vi_VN"))))
                        Text(verbatim: "\(r.ts) ms").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                raw("Tác nhân", who, r.principal)
                raw("Lệnh", command, "\(r.module).\(r.action)")
                LabeledContent("Kết quả") {
                    Text(outcome).foregroundStyle(r.outcome == "Ok" ? Color.positive : Color.accent)
                }
            }
            Section {
                if let d = r.detail, !d.isEmpty {
                    Text(d).textSelection(.enabled).font(.callout)
                } else {
                    Text("Không có").foregroundStyle(.secondary)
                }
            } header: {
                Text("Chi tiết")
            } footer: {
                Text("Nhật ký ghi ai gọi lệnh gì và kết quả, không bao giờ ghi tham số của lệnh.")
            }
            Section {
                Button("Chép dòng nhật ký") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line, forType: .string)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The label a reader needs, with the string the host actually wrote underneath: one is for
    /// reading, the other is what you paste into a bug report or grep `audit.jsonl` for.
    @ViewBuilder private func raw(_ title: LocalizedStringKey, _ shown: String, _ raw: String) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(shown)
                if raw != shown {
                    Text(raw).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
    }

    /// Same shape as a line of `audit.jsonl`, so what you copy matches what you would grep for.
    private var line: String {
        var o: [String: Any] = ["ts": r.ts, "principal": r.principal, "module": r.module,
                                "action": r.action, "outcome": r.outcome]
        if let d = r.detail { o["detail"] = d }
        guard let data = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }
}
#endif
