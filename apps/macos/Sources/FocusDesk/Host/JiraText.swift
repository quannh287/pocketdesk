import Foundation
#if os(macOS)
import PocketHostFFI

/// Words for the codes the core sends with a Jira preview or run (ADR 0025): field ids, notes,
/// and the two links a row can open.
enum JiraText {
    /// `nil` is a preview, which has no kind of its own.
    static func kind(_ k: JiraRunKind?) -> String {
        switch k {
        case .sync: String(localized: "Ghi lên ADO")
        case .dryRun: String(localized: "Quét")
        case .retry: String(localized: "Thử lại")
        case nil: String(localized: "Xem trước")
        }
    }

    static func field(_ id: String) -> String {
        switch id {
        case "type": String(localized: "Loại")
        case "title": String(localized: "Tiêu đề")
        case "state": String(localized: "Trạng thái")
        case "priority": String(localized: "Priority")
        case "iteration": String(localized: "Sprint")
        case "description": String(localized: "Mô tả")
        case "startDate": String(localized: "Ngày bắt đầu")
        case "targetDate": String(localized: "Ngày đích")
        case "originalEstimate": String(localized: "Ước lượng gốc")
        case "remainingWork": String(localized: "Còn lại")
        case "completedWork": String(localized: "Đã làm")
        case "parent": String(localized: "Cha")
        default: id
        }
    }

    static func outcome(_ o: JiraOutcome, planned: Bool) -> String {
        switch o {
        case .created: planned ? String(localized: "Sẽ tạo") : String(localized: "Đã tạo")
        case .updated: planned ? String(localized: "Sẽ cập nhật") : String(localized: "Đã cập nhật")
        case .skipped: String(localized: "Giữ nguyên")
        case .failed: String(localized: "Hỏng")
        }
    }

    static func symbol(_ o: JiraOutcome, planned: Bool) -> String {
        switch o {
        case .created: planned ? "plus.circle" : "checkmark"
        case .updated: planned ? "arrow.triangle.2.circlepath" : "checkmark"
        case .skipped: "lock"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    /// A whole run's failure, with the core's detail only where it names a path or a status.
    static func failure(_ e: JiraErrorKind, _ detail: String?) -> String {
        guard let detail, !detail.isEmpty else { return HostErrors.text(e) }
        switch e {
        case .notConfigured, .unauthorized, .adoNotConfigured, .adoUnauthorized, .denied, .busy: return HostErrors.text(e)
        default: return "\(HostErrors.text(e)): \(detail)"
        }
    }

    /// Whether the Sources page is where this failure gets fixed; the rest only need another try.
    static func fixedInSettings(_ e: JiraErrorKind) -> Bool {
        switch e {
        case .notConfigured, .unauthorized, .adoNotConfigured, .adoUnauthorized, .areaMissing, .iterationMissing: true
        case .network, .http, .adoNetwork, .adoHttp, .missing, .changed, .denied, .busy: false
        }
    }

    /// The one change a list row has room for: what moves the work forward comes before dates and text.
    static func headline(_ t: JiraTicket) -> JiraFieldDiff? {
        for name in ["state", "priority", "remainingWork", "completedWork", "targetDate", "title"] {
            if let c = t.changes.first(where: { $0.name == name }) { return c }
        }
        return t.changes.first
    }

    /// A note worth seeing without opening the issue; `nil` when the inspector is soon enough.
    static func brief(_ n: JiraNote) -> String? {
        switch n.code {
        case "unmappedStatus": String(localized: "Trạng thái chưa map")
        case "parentMissing": String(localized: "Chưa gắn được cha")
        case "keptAdo": String(localized: "Giữ một giá trị ADO")
        case "outsideSprint": String(localized: "Ngoài sprint này")
        case "doneHeld": String(localized: "Chưa đóng được")
        default: nil
        }
    }

    static func failedComments(_ t: JiraTicket) -> Int {
        t.notes.first { $0.code == "commentsFailed" }.flatMap { $0.args.first }.flatMap(Int.init) ?? 0
    }

    static func summary(_ tickets: [JiraTicket]) -> String {
        let n = { (o: JiraOutcome) in tickets.count { $0.outcome == o } }
        var parts: [String] = []
        if n(.created) > 0 { parts.append(String(localized: "\(n(.created)) tạo")) }
        if n(.updated) > 0 { parts.append(String(localized: "\(n(.updated)) cập nhật")) }
        if n(.skipped) > 0 { parts.append(String(localized: "\(n(.skipped)) giữ nguyên")) }
        if n(.failed) > 0 { parts.append(String(localized: "\(n(.failed)) hỏng")) }
        return parts.isEmpty ? String(localized: "Không có thay đổi") : parts.joined(separator: " · ")
    }

    /// What a field's value reads as: dates and hours in words, descriptions (HTML) as plain text.
    static func display(_ field: String, _ value: String) -> String {
        switch field {
        case "priority": return "P\(value)"
        case "startDate", "targetDate":
            guard let d = PlannedDay.date(String(value.prefix(10))) else { return value }
            let style = Date.FormatStyle(locale: Locale(identifier: "vi_VN")).day().month(.abbreviated)
            return d.formatted(Calendar.current.isDate(d, equalTo: .now, toGranularity: .year) ? style : style.year())
        case "originalEstimate", "remainingWork", "completedWork":
            guard let h = Double(value) else { return value }
            return String(localized: "\(h.formatted(.number.locale(Locale(identifier: "vi_VN")))) giờ")
        case "description": break
        default: return value
        }
        let text = value.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func note(_ n: JiraNote) -> String {
        let a = n.args
        func arg(_ i: Int) -> String { i < a.count ? a[i] : "" }
        switch n.code {
        case "doneOnAdo": return String(localized: "Đã \(arg(0)) trên ADO — không ghi đè, chỉ báo Jira có thay đổi")
        case "unmappedStatus": return String(localized: "Trạng thái Jira “\(arg(0))” chưa có mapping — giữ nguyên trạng thái ADO")
        case "outsideSprint": return String(localized: "Nằm ngoài sprint hiện tại: \(arg(0))")
        case "keptAdo": return String(localized: "Giữ giá trị ADO cho \(field(arg(0))): ADO \(display(arg(0), arg(1))) — Jira \(display(arg(0), arg(2)))")
        case "completedFromEstimate": return String(localized: "Giờ đã làm lấy từ ước lượng gốc (\(arg(0))h)")
        case "doneHeld": return String(localized: "Chưa đóng: chưa có giờ đã làm lẫn ước lượng — ghi giờ trong Jira")
        case "parentMissing": return String(localized: "Chưa thấy \(arg(0)) trên ADO nên chưa gắn cha")
        case "commentsFailed": return String(localized: "\(arg(0)) comment không đồng bộ được")
        case "upToDate": return String(localized: "ADO đã khớp, không ghi gì")
        default: return n.code
        }
    }

    /// One line of a run report: a ticket, or the header of a parent that is not in the run.
    enum Line {
        case ticket(JiraTicket, indented: Bool)
        case orphanParent(String)
    }

    /// Sub-tasks listed right under their parent; a parent the run did not touch gets a header.
    static func grouped(_ tickets: [JiraTicket]) -> [Line] {
        let inRun = Set(tickets.map(\.jiraKey))
        let children = Dictionary(grouping: tickets.filter { $0.parentKey != nil }, by: { $0.parentKey! })
        var out: [Line] = []
        var shownHeaders = Set<String>()
        for t in tickets {
            if let p = t.parentKey {
                if inRun.contains(p) { continue }
                if shownHeaders.insert(p).inserted {
                    out.append(.orphanParent(p))
                    out += (children[p] ?? []).map { .ticket($0, indented: true) }
                }
                continue
            }
            out.append(.ticket(t, indented: false))
            out += (children[t.jiraKey] ?? []).map { .ticket($0, indented: true) }
        }
        return out
    }

    static func jiraURL(site: String, key: String) -> URL? {
        guard !site.isEmpty, !key.isEmpty else { return nil }
        return URL(string: site.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/browse/" + key)
    }

    static func adoURL(_ ado: AdoConfig, id: UInt64) -> URL? {
        guard !ado.org.isEmpty, !ado.project.isEmpty else { return nil }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
        func seg(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        return URL(string: "\(ado.host)/\(seg(ado.org))/\(seg(ado.project))/_workitems/edit/\(id)")
    }
}
#endif

/// Mirrors the core's `sprint_number` + `iteration_path` so the form can preview the path an import targets.
func currentSprintPath(root: String, anchorSprint: Int, anchorDate: String, now: Date = Date()) -> String {
    var cal = Calendar(identifier: .iso8601)
    cal.timeZone = TimeZone(identifier: "UTC")!
    let f = DateFormatter()
    f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = "yyyy-MM-dd"
    var n = anchorSprint
    if let a = f.date(from: anchorDate),
       let w = cal.dateComponents([.weekOfYear], from: cal.dateInterval(of: .weekOfYear, for: a)!.start,
                                  to: cal.dateInterval(of: .weekOfYear, for: now)!.start).weekOfYear {
        n = max(0, anchorSprint + w)
    }
    return "\(root)\\Sprint \(n)"
}
