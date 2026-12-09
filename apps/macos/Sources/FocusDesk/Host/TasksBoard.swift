#if os(macOS)
import SwiftUI

/// Weekday columns on the Tasks board. A column is a real date, so every weekday takes a drop and
/// any week can be planned; the day a card sits in is the task's `plannedOn` (ADR 0019).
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

    var isWeekend: Bool { self == .sat || self == .sun }

    /// Monday-based, so `.mon` is 0 whatever the calendar's first weekday is.
    static func of(_ date: Date) -> TaskDay {
        TaskDay(rawValue: (Calendar.current.component(.weekday, from: date) + 5) % 7) ?? .mon
    }

    static var today: TaskDay { of(.now) }

    func date(in week: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: rawValue, to: week) ?? week
    }
}

enum PlannedDay {
    /// The one place `plannedOn` is parsed or written; POSIX locale so a Gregorian day stays a day.
    static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ date: Date) -> String { format.string(from: date) }
    static func date(_ key: String?) -> Date? { key.flatMap { format.date(from: $0) } }

    /// Monday 00:00 of the week `date` falls in.
    static func weekStart(of date: Date) -> Date {
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        return cal.date(byAdding: .day, value: -TaskDay.of(start).rawValue, to: start) ?? start
    }
}

enum BoardScope: String, CaseIterable, Identifiable {
    case weekday, all
    var id: Self { self }
    var title: String { self == .weekday ? String(localized: "Trong tuần") : String(localized: "Cả tuần") }
    var days: [TaskDay] { TaskDay.allCases.filter { self == .all || !$0.isWeekend } }
}

/// One card in a column: a root plus the children that belong to that day. A child carries its own
/// `plannedOn`, so one parent can show up on several days with different children under it.
struct DayCard: Identifiable {
    let root: PTask
    let kids: [PTask]
    var id: Int { root.id }
}

/// Tasks as day columns under a Calendar-style week header: drag a card to another column to plan it
/// for that day, or to the backlog on the left to take it out of the week.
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
    private static let backlogColumn: CGFloat = 220
    @State private var headerHeight: CGFloat = 0
    @State private var weekStart = PlannedDay.weekStart(of: .now)

    var body: some View {
        HStack(spacing: 0) {
            backlog
            Divider()
            week
        }
        .background(.background)
        .safeAreaInset(edge: .top, spacing: 0) { weekTitle }
    }

    private var week: some View {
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
    }

    /// Tasks with no planned day. It does not belong to the week on show, so it keeps its own header.
    private var backlog: some View {
        let cards = backlogCards
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Chưa xếp").font(.title3)
                Spacer(minLength: 0)
                Text(verbatim: String(cards.count)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if cards.isEmpty {
                        Text("Kéo task ra đây để bỏ khỏi tuần")
                            .font(.caption).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
                    }
                    ForEach(cards) { card($0) }
                }
                .padding(.horizontal, 8).padding(.bottom, 10)
            }
        }
        .frame(width: Self.backlogColumn)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.background.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chưa xếp")
        .dropDestination(for: String.self) { items, _ in plan(items, on: nil) }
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
        Text("Thg \(Calendar.current.component(.month, from: weekStart))")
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
        let month = Calendar.current.component(.month, from: weekStart)
        let week = Calendar(identifier: .iso8601).component(.weekOfYear, from: weekStart)
        let isThisWeek = weekStart == PlannedDay.weekStart(of: .now)
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Tháng \(month)").fontWeight(.bold)
                    Text(verbatim: String(Calendar.current.component(.year, from: weekStart))).fontWeight(.light).foregroundStyle(.secondary)
                }
                .font(.largeTitle)
                Text("Tuần \(week)").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button { move(weeks: -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Tuần trước")
                Button("Tuần này") { weekStart = PlannedDay.weekStart(of: .now) }
                    .disabled(isThisWeek)
                Button { move(weeks: 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Tuần sau")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 12)
        .background(.background)
    }

    private func move(weeks: Int) {
        withAnimation(.snappy) {
            weekStart = Calendar.current.date(byAdding: .day, value: 7 * weeks, to: weekStart) ?? weekStart
        }
    }

    /// `nil` takes the tasks out of the week. Returns whether anything was dropped.
    private func plan(_ items: [String], on date: Date?) -> Bool {
        let key = date.map(PlannedDay.key)
        let ids = items.compactMap(Int.init)
        for id in ids where host.focus.tasks.contains(where: { $0.id == id && $0.plannedOn != key }) {
            host.send("editTask", ["taskId": id, "plannedOn": key ?? NSNull()])
        }
        return !ids.isEmpty
    }

    private func column(_ day: TaskDay) -> some View {
        let date = day.date(in: weekStart)
        let cards = self.cards(day)
        return VStack(alignment: .leading, spacing: 8) {
            if cards.isEmpty {
                Text("Kéo task vào đây")
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
            }
            ForEach(cards) { card($0) }
        }
        .padding(.horizontal, 8).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(isToday(date) ? Color.accent.opacity(0.07) : .clear)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isToday(date) ? String(localized: "\(day.title), hôm nay") : day.title)
        // Int is not Transferable, so a card carries its id as text.
        .dropDestination(for: String.self) { items, _ in plan(items, on: date) }
    }

    private func isToday(_ date: Date) -> Bool { Calendar.current.isDateInToday(date) }

    private func header(_ day: TaskDay) -> some View {
        let date = day.date(in: weekStart)
        let cards = self.cards(day)
        let minutes = minutes(cards)
        let today = isToday(date)
        return HStack(spacing: 6) {
            Group {
                Text(day.short)
                Text(verbatim: String(Calendar.current.component(.day, from: date)))
                    .monospacedDigit()
                    .padding(.horizontal, 6).frame(minWidth: 26, minHeight: 26)
                    .foregroundStyle(today ? Color.onAccent : .primary)
                    .background(today ? Color.accent : .clear, in: .capsule)
            }
            .font(.title3).fontWeight(today ? .semibold : .regular)
            .foregroundStyle(today ? Color.accent : .primary)
            .fixedSize()
            Spacer(minLength: 0)
            Text(minutes > 0 ? "\(cards.count) · \(minutes) phút" : "\(cards.count)")
                .foregroundStyle(.secondary).monospacedDigit()
                .accessibilityLabel(minutes > 0 ? "\(cards.count) task, \(minutes) phút" : "\(cards.count) task")
                .font(.caption).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    /// A root lands on a day either by its own `plannedOn` — then it brings the children that have
    /// no day of their own — or because some of its children are planned there.
    private func cards(_ day: TaskDay) -> [DayCard] {
        let key = PlannedDay.key(day.date(in: weekStart))
        let f = host.focus
        return f.roots(matching: query).compactMap { root in
            let kids = f.children(of: root.id)
            let onDay = kids.filter { $0.plannedOn == key }
            if !onDay.isEmpty { return DayCard(root: root, kids: onDay) }
            guard root.plannedOn == key else { return nil }
            return DayCard(root: root, kids: kids.filter { $0.plannedOn == nil })
        }
    }

    /// Nothing planned at all: the root has no day, and neither has any of its children.
    private var backlogCards: [DayCard] {
        let f = host.focus
        return f.roots(matching: query).compactMap { root in
            guard root.plannedOn == nil else { return nil }
            let kids = f.children(of: root.id)
            let free = kids.filter { $0.plannedOn == nil }
            guard kids.isEmpty || !free.isEmpty else { return nil }
            return DayCard(root: root, kids: free)
        }
    }

    private func card(_ card: DayCard) -> some View {
        let root = card.root
        let kids = card.kids
        return VStack(alignment: .leading, spacing: 6) {
            TaskLine(task: root, kids: kids, showsDay: false)
            ForEach(kids) { kid in
                TaskLine(task: kid, showsDay: false)
                    .font(.caption).padding(.leading, 14)
                    .contentShape(.rect)
                    // A child drags on its own, so one parent can span several days.
                    .draggable(String(kid.id)) {
                        Text(kid.title).font(.caption).padding(6).background(.regularMaterial, in: .rect(cornerRadius: 6))
                    }
                    .contextMenu { moveMenu(kid) }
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
            moveMenu(root)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(root.title)
        .accessibilityAction(named: "Mở chi tiết") { picked = root.id }
        .draggable(String(root.id)) {
            Text(root.title).font(.caption).padding(6).background(.regularMaterial, in: .rect(cornerRadius: 6))
        }
    }

    /// The only way to change the day without dragging, which VoiceOver and the keyboard cannot do.
    @ViewBuilder private func moveMenu(_ task: PTask) -> some View {
        Menu("Chuyển sang") {
            ForEach(scope.days) { day in
                let date = day.date(in: weekStart)
                Button(day.title) { _ = plan([String(task.id)], on: date) }
                    .disabled(task.plannedOn == PlannedDay.key(date))
            }
            Divider()
            Button("Bỏ khỏi tuần") { _ = plan([String(task.id)], on: nil) }
                .disabled(task.plannedOn == nil)
        }
    }

    /// A card with children counts only the children on show; a leaf counts itself.
    private func minutes(_ cards: [DayCard]) -> Int {
        cards.reduce(0) { sum, c in
            let hours = c.kids.isEmpty ? (c.root.estimate ?? 0) : c.kids.reduce(0) { $0 + ($1.estimate ?? 0) }
            return sum + Int((hours * 60).rounded())
        }
    }
}
#endif
