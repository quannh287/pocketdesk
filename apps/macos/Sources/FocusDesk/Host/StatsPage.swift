#if os(macOS)
import Charts
import SwiftUI

/// What `FocusModule::query("stats")` returns; see core/crates/focus/src/history.rs.
struct FocusStats: Codable {
    struct Split: Codable { var pomodoro = 0, timer = 0 }
    struct Source: Codable { var host = 0, device = 0 }
    struct Task: Codable, Identifiable {
        var taskId: Int, areaId: Int?, ms: Int, title: String, estimate: Double?
        /// A habit or a whole project has no task: its `taskId` is 0 and `areaId` names it.
        var id: String { "\(taskId)/\(areaId ?? 0)" }
    }

    struct Area: Codable, Identifiable {
        var areaId: Int, name: String, ms: Int
        var id: Int { areaId }
    }

    var todayMs = 0, weekMs = 0, totalMs = 0, streakDays = 0
    var perDay: [Int] = [], perHour: [Int] = []
    var roundsStarted = 0, roundsDone = 0, abandonedAvgMs = 0
    var modeMs = Split()
    var bySource = Source()
    var perTask: [Task] = []
    var perArea: [Area] = []

    var completion: Double { roundsStarted == 0 ? 0 : Double(roundsDone) / Double(roundsStarted) }
}

struct StatsPage: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        let s = host.stats
        let now = HostModel.now()
        let trained = host.focus.allAreas.compactMap { a in AttentionReport(a, today: now).map { (area: a, report: $0) } }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if s.totalMs > 0 { focus(s) }
                ForEach(trained, id: \.area.id) { attention($0.area, $0.report) }
            }
            .padding(20)
        }
        .overlay {
            if s.totalMs == 0, trained.isEmpty {
                ContentUnavailableView("Chưa có phiên focus nào", systemImage: "chart.bar",
                                       description: Text("Chạy một phiên focus rồi quay lại; số liệu chỉ nằm trên máy này."))
            }
        }
        .navigationTitle("Thống kê")
        .navigationSubtitle(s.totalMs == 0 ? "Chưa có phiên nào" : "Tổng \(hm(s.totalMs))")
        .toolbar { Button("Làm mới", systemImage: "arrow.clockwise") { Task { await host.reloadStats() } } }
        .task { await host.reloadStats() }
    }

    @ViewBuilder private func focus(_ s: FocusStats) -> some View {
                HStack(spacing: 12) {
                    StatTile(title: "Hôm nay", value: hm(s.todayMs), tint: .accent)
                    StatTile(title: "7 ngày", value: hm(s.weekMs))
                    StatTile(title: "Chuỗi ngày", value: "\(s.streakDays)")
                    StatTile(title: "Vòng xong", value: "\(s.roundsDone)/\(s.roundsStarted)")
                }
                chart("14 ngày gần nhất", days(s.perDay), lit: s.perDay.count - 1)
                chart("Theo giờ trong ngày · toàn bộ lịch sử", hours(s.perHour), lit: s.perHour.indices.max { s.perHour[$0] < s.perHour[$1] }, every: 3)
                HStack(alignment: .top, spacing: 16) {
                    if !s.perArea.isEmpty {
                        section("Theo dự án") {
                            ForEach(s.perArea.sorted { $0.ms > $1.ms }) { share($0.name, hm($0.ms), $0.ms, of: s.perArea.map(\.ms).max()) }
                        }
                    }
                    section("Chi tiết") { detail(s) }
                }
                .fixedSize(horizontal: false, vertical: true)
                if !s.perTask.isEmpty {
                    section("Việc tốn nhiều giờ nhất") {
                        ForEach(s.perTask.sorted { $0.ms > $1.ms }.prefix(8)) { t in
                            share(t.title.isEmpty ? "Task \(t.taskId)" : t.title, estimate(t), t.ms, of: s.perTask.map(\.ms).max())
                        }
                    }
                }
    }

    // MARK: - Attention training (ADR 0040)

    private func attention(_ area: PArea, _ r: AttentionReport) -> some View {
        section("\(area.name) · đoạn chú ý liền mạch dài nhất mỗi ngày") {
            // Whole minutes on the axis, three lines at most.
            let step = Double(max(1, (r.recordMs / 60_000 + 3) / 3))
            Chart(r.days) { d in
                BarMark(x: .value("Khi nào", d.date, unit: .day), y: .value("Phút", Double(d.bestMs) / 60_000))
                    .foregroundStyle(Color.accent.opacity(d.bestMs == r.recordMs ? 1 : 0.45))
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 5)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.defaultDigits).locale(Locale(identifier: "vi_VN"))).foregroundStyle(Color.fg2)
                }
            }
            .chartYAxis {
                AxisMarks(values: .stride(by: step)) { v in
                    AxisGridLine().foregroundStyle(Color.fg.opacity(0.08))
                    AxisValueLabel { if let m = v.as(Double.self) { Text(verbatim: AttentionSession.clock(m * 60)).foregroundStyle(Color.fg2) } }
                }
            }
            .frame(height: 140)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("7 ngày qua").gridColumnAlignment(.trailing)
                    Text("7 ngày trước đó").gridColumnAlignment(.trailing)
                }
                .font(.caption).foregroundStyle(Color.fg2)
                compare("Đoạn dài nhất, trung bình", r) { AttentionSession.clock(Double($0.bestMs) / 1000) }
                compare("Lơ đãng mỗi phút", r) { $0.lapsesPerMinute.formatted(.number.precision(.fractionLength(1))) }
                compare("Số ngày tập", r) { "\($0.days)" }
            }
            Text("Lơ đãng tăng lúc mới tập thường là do bạn nhận ra nhiều hơn, không hẳn là kém đi.")
                .font(.caption).foregroundStyle(Color.fg2)
        }
    }

    private func compare(_ label: LocalizedStringKey, _ r: AttentionReport, _ value: (AttentionReport.Week) -> String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.fg2).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: r.week.days == 0 ? "—" : value(r.week)).monospacedDigit()
            Text(verbatim: r.weekBefore.days == 0 ? "—" : value(r.weekBefore)).monospacedDigit().foregroundStyle(Color.fg2)
        }
    }

    private struct Bar: Identifiable {
        let id: Int, label: String, ms: Int
    }

    private func days(_ per: [Int]) -> [Bar] {
        let cal = Calendar.current
        return per.enumerated().map { i, ms in
            let d = cal.date(byAdding: .day, value: i - (per.count - 1), to: Date()) ?? Date()
            return Bar(id: i, label: d.formatted(.dateTime.day().month(.defaultDigits).locale(Locale(identifier: "vi_VN"))), ms: ms)
        }
    }

    private func hours(_ per: [Int]) -> [Bar] {
        per.enumerated().map { Bar(id: $0.offset, label: String(format: "%02d", $0.offset), ms: $0.element) }
    }

    /// Only `lit` gets the full accent: today, or the hour that carries the most.
    private func chart(_ title: LocalizedStringKey, _ bars: [Bar], lit: Int?, every: Int = 1) -> some View {
        // Whole hours on the axis, three lines at most.
        let step = 60 * max(1, ((bars.map(\.ms).max() ?? 0) / 3_600_000 + 2) / 3)
        return section(title) {
            Chart(bars) { b in
                BarMark(x: .value("Khi nào", b.label), y: .value("Phút", Double(b.ms) / 60_000))
                    .foregroundStyle(Color.accent.opacity(b.id == lit ? 1 : 0.45))
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks(values: bars.filter { $0.id % every == 0 }.map(\.label)) { _ in AxisValueLabel().foregroundStyle(Color.fg2) }
            }
            .chartYAxis {
                AxisMarks(values: .stride(by: Double(step))) { v in
                    AxisGridLine().foregroundStyle(Color.fg.opacity(0.08))
                    AxisValueLabel { if let m = v.as(Double.self) { Text(verbatim: hm(Int(m) * 60_000)).foregroundStyle(Color.fg2) } }
                }
            }
            .frame(height: 140)
        }
    }

    private func detail(_ s: FocusStats) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
            line("Hoàn thành vòng", s.roundsStarted == 0 ? "—" : s.completion.formatted(.percent.precision(.fractionLength(0))))
            line("Bỏ dở trung bình ở", s.abandonedAvgMs == 0 ? "—" : hm(s.abandonedAvgMs))
            line("Pomodoro / Timer", "\(hm(s.modeMs.pomodoro)) / \(hm(s.modeMs.timer))")
            line("Mac / Điện thoại", "\(hm(s.bySource.host)) / \(hm(s.bySource.device))")
        }
    }

    /// Actual against estimate is the number that says whether the `estimate` field earns its place.
    private func estimate(_ t: FocusStats.Task) -> String {
        guard let e = t.estimate, e > 0 else { return hm(t.ms) }
        return String(localized: "\(hm(t.ms)) / ước \(e.formatted(.number.precision(.fractionLength(0...1))))h")
    }

    private func line(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.fg2)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// A name, its time, and a bar against the longest in the list.
    private func share(_ label: String, _ value: String, _ ms: Int, of longest: Int?) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(verbatim: label).lineLimit(1)
                Spacer(minLength: 12)
                Text(value).monospacedDigit().foregroundStyle(Color.fg2)
            }
            Capsule().fill(Color.fg.opacity(0.08)).frame(height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(Color.accent.opacity(0.7)).scaleEffect(x: Double(ms) / Double(max(1, longest ?? 1)), anchor: .leading)
                }
                .accessibilityHidden(true)
        }
    }

    private func section(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private func hm(_ ms: Int) -> String {
        let m = ms / 60_000
        return m < 60 ? "\(m)p" : "\(m / 60)g\(m % 60 == 0 ? "" : String(format: "%02d", m % 60))"
    }
}
#endif
