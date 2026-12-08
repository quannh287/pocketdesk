#if os(macOS)
import SwiftUI

/// Weekday columns on the Tasks board. The day comes from the task's priority (P1–P4 = Mon–Thu),
/// so no new field is needed; the rest of the week has nothing to map and takes no drops.
enum TaskDay: Int, CaseIterable, Identifiable {
    case mon, tue, wed, thu, fri, sat, sun
    var id: Self { self }

    var title: String {
        switch self {
        case .mon: String(localized: "Thứ 2")
        case .tue: String(localized: "Thứ 3")
        case .wed: String(localized: "Thứ 4")
        case .thu: String(localized: "Thứ 5")
        case .fri: String(localized: "Thứ 6")
        case .sat: String(localized: "Thứ 7")
        case .sun: String(localized: "Chủ nhật")
        }
    }

    var short: String {
        switch self {
        case .mon: String(localized: "T2")
        case .tue: String(localized: "T3")
        case .wed: String(localized: "T4")
        case .thu: String(localized: "T5")
        case .fri: String(localized: "T6")
        case .sat: String(localized: "T7")
        case .sun: String(localized: "CN")
        }
    }

    var priority: Int? { rawValue < 4 ? rawValue + 1 : nil }
    var isWeekend: Bool { self == .sat || self == .sun }

    /// Monday-based, so `.mon` is 0 whatever the calendar's first weekday is.
    static var today: TaskDay {
        TaskDay(rawValue: (Calendar.current.component(.weekday, from: .now) + 5) % 7) ?? .mon
    }

    /// This day in the current week; the board has no other week, priorities carry no date.
    var date: Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: rawValue - TaskDay.today.rawValue, to: cal.startOfDay(for: .now)) ?? .now
    }
}

enum BoardScope: String, CaseIterable, Identifiable {
    case weekday, all
    var id: Self { self }
    var title: String { self == .weekday ? String(localized: "Trong tuần") : String(localized: "Cả tuần") }
    var days: [TaskDay] { TaskDay.allCases.filter { self == .all || !$0.isWeekend } }
}

/// Tasks as day columns under a Calendar-style week header: drag a card to another column to move it to that day (its priority).
struct TasksBoard: View {
    @Environment(HostModel.self) private var host
    let scope: BoardScope
    let query: String
    @Binding var picked: Int?
    let menu: (PTask) -> AnyView

    /// Narrowest a shared column may get before the board goes back to fixed columns and scrolling.
    private static let minColumn: CGFloat = 180
    private static let scrollColumn: CGFloat = 250
    // ponytail: the hours are a ruler only; tasks have no start time, so cards stack as before.
    private static let hours = Array(8...20)
    private static let hourHeight: CGFloat = 48
    private static let gutter: CGFloat = 56
    /// Gap above the first hour line so its label is not cut by the pinned header.
    private static let rulerTop: CGFloat = 10
    @State private var headerHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            // Columns share the width when they fit; below that they keep 250 pt and scroll.
            let fits = (geo.size.width - Self.gutter) / CGFloat(scope.days.count) >= Self.minColumn
            let ruler = Self.rulerTop + CGFloat(Self.hours.count - 1) * Self.hourHeight + Self.rulerTop
            ScrollView([.vertical, fits ? [] : .horizontal]) {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        row(fits, gutter: hourLabels) { column($0) }
                            .background(alignment: .topLeading) { hourLines }
                            // Minus the pinned header, or the board always scrolls by that much.
                            .frame(minHeight: max(ruler, geo.size.height - headerHeight), alignment: .top)
                    } header: {
                        row(fits, gutter: monthCorner) { header($0) }
                            .background(.background)
                            .overlay(alignment: .bottom) { Divider() }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    }
                }
            }
        }
        .background(.background)
        .safeAreaInset(edge: .top, spacing: 0) { weekTitle }
    }

    /// Header and columns share this so their widths and dividers line up.
    private func row<Gutter: View, Cell: View>(_ fits: Bool, gutter: Gutter, @ViewBuilder _ cell: @escaping (TaskDay) -> Cell) -> some View {
        HStack(alignment: .top, spacing: 0) {
            gutter.frame(width: Self.gutter)
            ForEach(scope.days) { day in
                cell(day)
                    .frame(minWidth: fits ? Self.minColumn : Self.scrollColumn,
                           maxWidth: fits ? .infinity : Self.scrollColumn, maxHeight: .infinity, alignment: .top)
                    // Divider in an overlay draws horizontally, so the column rule is a 1 pt rectangle.
                    .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
            }
        }
    }

    private var monthCorner: some View {
        Text("Thg \(Calendar.current.component(.month, from: .now))")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 8).padding(.bottom, 8)
    }

    private var hourLabels: some View {
        ZStack(alignment: .topTrailing) {
            ForEach(Array(Self.hours.enumerated()), id: \.element) { i, h in
                Text(verbatim: String(format: "%02d:00", h))
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    .offset(y: Self.rulerTop + CGFloat(i) * Self.hourHeight - 7)
            }
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .accessibilityHidden(true)
    }

    private var hourLines: some View {
        Canvas { ctx, size in
            for i in Self.hours.indices {
                let y = Self.rulerTop + CGFloat(i) * Self.hourHeight
                ctx.fill(Path(CGRect(x: Self.gutter, y: y, width: size.width - Self.gutter, height: 1)), with: .style(.separator))
            }
        }
        .accessibilityHidden(true)
    }

    private var weekTitle: some View {
        let now = Date.now
        let month = Calendar.current.component(.month, from: now)
        let week = Calendar(identifier: .iso8601).component(.weekOfYear, from: now)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Tháng \(month)").fontWeight(.bold)
                Text(verbatim: String(Calendar.current.component(.year, from: now))).fontWeight(.light).foregroundStyle(.secondary)
            }
            .font(.largeTitle)
            Text("Tuần \(week)").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 12)
        .background(.background)
    }

    private func column(_ day: TaskDay) -> some View {
        let roots = roots(day)
        return VStack(alignment: .leading, spacing: 8) {
            if roots.isEmpty {
                Text(day.priority == nil ? "Không xếp được task vào ngày này" : "Kéo task vào đây")
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
            }
            ForEach(roots) { root in
                card(root)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(day == .today ? Color.accent.opacity(0.07) : .clear)
        .opacity(day.priority == nil ? 0.6 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(day == .today ? String(localized: "\(day.title), hôm nay") : day.title)
        // Int is not Transferable, so a card carries its id as text.
        .dropDestination(for: String.self) { items, _ in
            guard let p = day.priority else { return false }
            let ids = items.compactMap(Int.init)
            for id in ids where host.focus.tasks.contains(where: { $0.id == id && $0.priority != p }) {
                host.send("editTask", ["taskId": id, "priority": p])
            }
            return !ids.isEmpty
        }
    }

    private func header(_ day: TaskDay) -> some View {
        let roots = roots(day)
        let minutes = minutes(roots)
        let isToday = day == .today
        return HStack(spacing: 6) {
            Group {
                Text(day.short)
                Text(verbatim: String(Calendar.current.component(.day, from: day.date)))
                    .monospacedDigit()
                    .padding(.horizontal, 6).frame(minWidth: 26, minHeight: 26)
                    .foregroundStyle(isToday ? Color.onAccent : .primary)
                    .background(isToday ? Color.accent : .clear, in: .capsule)
            }
            .font(.title3).fontWeight(isToday ? .semibold : .regular)
            .foregroundStyle(isToday ? Color.accent : .primary)
            .fixedSize()
            Spacer(minLength: 0)
            Group {
                if let p = day.priority {
                    Text(verbatim: "P\(p)").foregroundStyle(Color.accent)
                    Text(minutes > 0 ? "\(roots.count) · \(minutes) phút" : "\(roots.count)")
                        .foregroundStyle(.secondary).monospacedDigit()
                        .accessibilityLabel(minutes > 0 ? "\(roots.count) task, \(minutes) phút" : "\(roots.count) task")
                } else {
                    Image(systemName: "lock").foregroundStyle(.tertiary)
                        .help("Chỉ P1–P4 xếp được ngày, nên ngày này chưa nhận task")
                        .accessibilityLabel("Khoá, ngày này chưa nhận task")
                }
            }
            .font(.caption).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func roots(_ day: TaskDay) -> [PTask] {
        day.priority.map { p in host.focus.roots(matching: query).filter { $0.priority == p } } ?? []
    }

    private func card(_ root: PTask) -> some View {
        let f = host.focus
        let kids = f.children(of: root.id)
        return VStack(alignment: .leading, spacing: 6) {
            TaskLine(task: root, kids: kids)
            ForEach(kids) { kid in
                TaskLine(task: kid).font(.caption).padding(.leading, 14)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(picked == root.id ? AnyShapeStyle(.selection) : AnyShapeStyle(.background.secondary), in: .rect(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.separator))
        .contentShape(.rect)
        .onTapGesture { picked = root.id }
        .contextMenu {
            menu(root)
            Divider()
            // The only other way to change the day is dragging, which VoiceOver and the keyboard cannot do.
            Menu("Chuyển sang") {
                ForEach(TaskDay.allCases.filter { $0.priority != nil }) { day in
                    Button(day.title) { host.send("editTask", ["taskId": root.id, "priority": day.priority!]) }
                        .disabled(day.priority == root.priority)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(root.title)
        .accessibilityAction(named: "Mở chi tiết") { picked = root.id }
        .draggable(String(root.id)) {
            Text(root.title).font(.caption).padding(6).background(.regularMaterial, in: .rect(cornerRadius: 6))
        }
    }

    private func minutes(_ tasks: [PTask]) -> Int {
        let f = host.focus
        return tasks.reduce(0) { sum, t in
            let kids = f.children(of: t.id)
            let hours = kids.isEmpty ? (t.estimate ?? 0) : kids.reduce(0) { $0 + ($1.estimate ?? 0) }
            return sum + Int((hours * 60).rounded())
        }
    }
}
#endif
