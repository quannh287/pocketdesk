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
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    tile("Hôm nay", hm(s.todayMs), "clock")
                    tile("7 ngày", hm(s.weekMs), "calendar")
                    tile("Chuỗi ngày", "\(s.streakDays)", "flame")
                    tile("Vòng xong", "\(s.roundsDone)/\(s.roundsStarted)", "checkmark.circle")
                }
                chart("14 ngày gần nhất", days(s.perDay))
                chart("Theo giờ trong ngày · toàn bộ lịch sử", hours(s.perHour))
                if !s.perArea.isEmpty { areas(s) }
                detail(s)
            }
            .padding(20)
        }
        .background(.background)
        .overlay {
            if s.totalMs == 0 {
                ContentUnavailableView("Chưa có phiên focus nào", systemImage: "chart.bar",
                                       description: Text("Chạy một phiên focus rồi quay lại; số liệu chỉ nằm trên máy này."))
                    .background(.background)
            }
        }
        .navigationTitle("Thống kê")
        .navigationSubtitle(s.totalMs == 0 ? "Chưa có phiên nào" : "Tổng \(hm(s.totalMs))")
        .toolbar { Button("Làm mới", systemImage: "arrow.clockwise") { Task { await host.reloadStats() } } }
        .task { await host.reloadStats() }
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

    private func chart(_ title: LocalizedStringKey, _ bars: [Bar]) -> some View {
        card(title) {
            Chart(bars) { b in
                BarMark(x: .value("Khi nào", b.label), y: .value("Phút", Double(b.ms) / 60_000))
                    .foregroundStyle(Color.accent)
                    .cornerRadius(3)
            }
            .chartYAxisLabel("phút")
            .frame(height: 150)
        }
    }

    /// A project's own time plus that of the tasks in it.
    private func areas(_ s: FocusStats) -> some View {
        card("Theo dự án") {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                ForEach(s.perArea.sorted { $0.ms > $1.ms }) { line($0.name, hm($0.ms)) }
            }
        }
    }

    private func detail(_ s: FocusStats) -> some View {
        card("Chi tiết") {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 10) {
                line(String(localized: "Hoàn thành vòng"), s.roundsStarted == 0 ? "—" : s.completion.formatted(.percent.precision(.fractionLength(0))))
                line(String(localized: "Bỏ dở trung bình ở"), s.abandonedAvgMs == 0 ? "—" : hm(s.abandonedAvgMs))
                line("Pomodoro / Timer", "\(hm(s.modeMs.pomodoro)) / \(hm(s.modeMs.timer))")
                line(String(localized: "Mac / Điện thoại"), "\(hm(s.bySource.host)) / \(hm(s.bySource.device))")
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(s.perTask.sorted { $0.ms > $1.ms }.prefix(8)) { t in
                    line(t.title.isEmpty ? "Task \(t.taskId)" : t.title, estimate(t))
                }
            }
        }
    }

    /// Actual against estimate is the number that says whether the `estimate` field earns its place.
    private func estimate(_ t: FocusStats.Task) -> String {
        guard let e = t.estimate, e > 0 else { return hm(t.ms) }
        return String(localized: "\(hm(t.ms)) / ước \(e.formatted(.number.precision(.fractionLength(0...1))))h")
    }

    private func line(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.fg2)
            Text(value).monospacedDigit().foregroundStyle(Color.fg)
        }
    }

    private func tile(_ label: LocalizedStringKey, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(Color.fg2)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Color.fg)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.raise, in: .rect(cornerRadius: 10))
    }

    private func card(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Color.fg2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.raise, in: .rect(cornerRadius: 10))
    }

    private func hm(_ ms: Int) -> String {
        let m = ms / 60_000
        return m < 60 ? "\(m)p" : "\(m / 60)g\(m % 60 == 0 ? "" : String(format: "%02d", m % 60))"
    }
}
#endif
