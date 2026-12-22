#if os(macOS)
import SwiftUI

/// Weekday columns of the Week page. A column is a real date, so every weekday takes a drop and
/// any week can be planned (ADR 0019).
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

    func date(in week: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: rawValue, to: week) ?? week
    }
}

/// The week as areas × days (ADR 0030): drag a card to another day to replan it, to another row to
/// change its area, or to the first column to take it off the week.
struct TasksBoard: View {
    @Environment(HostModel.self) private var host
    let place: Place?
    let query: String
    let now: Date
    @Binding var picked: Int?
    let menu: (PTask) -> AnyView

    /// Narrowest a shared column may get before the grid goes back to fixed columns and scrolling.
    private static let minColumn: CGFloat = 128
    private static let scrollColumn: CGFloat = 180
    private static let gutter: CGFloat = 116
    @AppStorage("tasksBoardWeekend") private var showsWeekend = false
    @State private var weekStart = PlannedDay.weekStart(of: .now)
    /// Lets a card travel to its new cell instead of vanishing from one and appearing in another.
    @Namespace private var cards

    private var days: [TaskDay] { TaskDay.allCases.filter { showsWeekend || !$0.isWeekend } }

    var body: some View {
        let f = host.focus
        let tasks = f.leaves.filter { t in t.matches(query) || f.parent(of: t)?.matches(query) == true }
        let byArea = Dictionary(grouping: tasks) { f.area(of: $0)?.id ?? 0 }
        let rows = f.shownAreas(in: place)
        GeometryReader { geo in
            let columns = CGFloat(days.count + 1)
            let fits = (geo.size.width - Self.gutter) / columns >= Self.minColumn
            ScrollView([.vertical, fits ? [] : .horizontal]) {
                LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(rows) { a in areaRow(a, byArea[a.id] ?? [], fits) }
                        // Always reachable: a task in no area must not vanish from the week.
                        if rows.isEmpty || byArea[0] != nil { areaRow(nil, byArea[0] ?? [], fits) }
                    } header: {
                        row(fits) { Color.clear } cell: { header($0, shown(tasks)) }
                            .background(.background)
                            .overlay(alignment: .bottom) { Divider() }
                    }
                }
                .frame(minHeight: geo.size.height, alignment: .top)
                .moves(with: tasks.map { [$0.id, f.area(of: $0)?.id ?? 0, f.day(of: $0).hashValue] })
                .moves(with: rows.map(\.id))
                .moves(with: showsWeekend)
            }
        }
        .background(.background)
        .safeAreaInset(edge: .top, spacing: 0) { weekTitle }
    }

    private func shown(_ tasks: [PTask]) -> [PTask] {
        tasks.filter { host.focus.shows(host.focus.area(of: $0), in: place) }
    }

    /// Header and rows share this so their widths and dividers line up; a nil day is `Chưa xếp`.
    private func row<Gutter: View, Cell: View>(_ fits: Bool, @ViewBuilder gutter: () -> Gutter, @ViewBuilder cell: @escaping (TaskDay?) -> Cell) -> some View {
        HStack(alignment: .top, spacing: 0) {
            gutter().frame(width: Self.gutter)
            ForEach([nil] + days.map(Optional.some), id: \.self) { day in
                cell(day)
                    .frame(minWidth: fits ? Self.minColumn : Self.scrollColumn,
                           maxWidth: fits ? .infinity : Self.scrollColumn, maxHeight: .infinity, alignment: .top)
                    .background(day.map { isToday($0.date(in: weekStart)) } == true ? Color.accent.opacity(0.07) : .clear)
                    // Divider in an overlay draws horizontally, so the column rule is a 1 pt rectangle.
                    .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func areaRow(_ area: PArea?, _ tasks: [PTask], _ fits: Bool) -> some View {
        row(fits) {
            VStack(alignment: .leading, spacing: 2) {
                Text(area?.name ?? String(localized: "Chưa có dự án")).fontWeight(.semibold).lineLimit(2)
                if let area, let habit = area.habit {
                    Text("\(area.score(week: weekStart))/\(habit.days.count) buổi").font(.caption).foregroundStyle(.secondary)
                }
                if !tasks.isEmpty { Text("\(tasks.count) việc").font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(10)
        } cell: { day in
            let key = day.map { PlannedDay.key($0.date(in: weekStart)) }
            VStack(alignment: .leading, spacing: 6) {
                if let day, let area, area.habit != nil { HabitCell(area: area, date: day.date(in: weekStart), now: now) }
                ForEach(tasks.filter { host.focus.day(of: $0) == key }) { card($0) }
            }
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 52, maxHeight: .infinity, alignment: .top)
            .contentShape(.rect)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(area?.name ?? String(localized: "Chưa có dự án")), \(day?.title ?? String(localized: "Chưa xếp"))")
            // Int is not Transferable, so a card carries its id as text.
            .dropDestination(for: String.self) { items, _ in return drop(items, on: key, in: area) }
        }
        .overlay(alignment: .bottom) { Divider() }
    }

    private var weekTitle: some View {
        let month = Calendar.current.component(.month, from: weekStart)
        let week = Calendar(identifier: .iso8601).component(.weekOfYear, from: weekStart)
        return HStack(alignment: .firstTextBaseline) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Tuần \(week)").fontWeight(.bold)
                Text("Tháng \(month)").fontWeight(.light).foregroundStyle(.secondary)
            }
            .font(.title)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Toggle("Cuối tuần", isOn: $showsWeekend).toggleStyle(.checkbox).fixedSize().padding(.trailing, 8)
                Button { move(weeks: -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Tuần trước")
                Button("Tuần này") { weekStart = PlannedDay.weekStart(of: now) }
                    .disabled(weekStart == PlannedDay.weekStart(of: now))
                Button { move(weeks: 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Tuần sau")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.background)
    }

    private func move(weeks: Int) {
        withAnimation(.snappy) {
            weekStart = Calendar.current.date(byAdding: .day, value: 7 * weeks, to: weekStart) ?? weekStart
        }
    }

    /// A drop on the row the task is already in changes only its day, so it stays automatic.
    private func drop(_ items: [String], on key: String?, in area: PArea?) -> Bool {
        let ids = items.compactMap(Int.init)
        host.plan(ids.map { DayMove(id: $0, day: key) })
        if let area {
            for t in host.focus.tasks where ids.contains(t.id) && host.focus.area(of: t)?.id != area.id {
                host.send("editTask", ["taskId": t.id, "area": area.id])
            }
        }
        return !ids.isEmpty
    }

    private func isToday(_ date: Date) -> Bool { Calendar.current.isDate(date, inSameDayAs: now) }

    @ViewBuilder private func header(_ day: TaskDay?, _ tasks: [PTask]) -> some View {
        let date = day?.date(in: weekStart)
        let key = date.map(PlannedDay.key)
        let mine = tasks.filter { host.focus.day(of: $0) == key }
        let minutes = Int((mine.reduce(0) { $0 + ($1.estimate ?? 0) } * 60).rounded())
        let today = date.map(isToday) == true
        VStack(alignment: .leading, spacing: 2) {
            if let day, let date {
                Text(verbatim: "\(day.short) \(Calendar.current.component(.day, from: date))")
                    .fontWeight(today ? .bold : .regular)
                    .foregroundStyle(today ? Color.accent : .primary)
            } else {
                Text("Chưa xếp")
            }
            Text(minutes > 0 ? "\(mine.count) · \(minutes) phút" : "\(mine.count)")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                .accessibilityLabel(minutes > 0 ? "\(mine.count) task, \(minutes) phút" : "\(mine.count) task")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func card(_ task: PTask) -> some View {
        let f = host.focus
        return VStack(alignment: .leading, spacing: 2) {
            if let parent = f.parent(of: task) {
                Text(parent.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(task.title).font(.callout).lineLimit(3)
            HStack(spacing: 6) {
                Text(verbatim: "P\(task.priority)")
                if let e = task.estimate { Text("\(Int((e * 60).rounded())) phút") }
                if f.doing.contains(where: { $0.id == task.id }) {
                    Image(systemName: "target").foregroundStyle(Color.accent).accessibilityLabel("Đang làm")
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(picked == task.id ? AnyShapeStyle(.selection) : AnyShapeStyle(.background.secondary), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.separator))
        .matchedGeometryEffect(id: task.id, in: cards)
        .contentShape(.rect)
        .onTapGesture { picked = task.id }
        .contextMenu {
            menu(task)
            Divider()
            moveMenu(task)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { picked = task.id }
        .draggable(String(task.id)) {
            Text(task.title).font(.caption).padding(6).background(.regularMaterial, in: .rect(cornerRadius: 6))
        }
    }

    /// The only way to change the day without dragging, which VoiceOver and the keyboard cannot do.
    @ViewBuilder private func moveMenu(_ task: PTask) -> some View {
        let at = host.focus.day(of: task)
        Menu("Chuyển sang") {
            ForEach(days) { day in
                let key = PlannedDay.key(day.date(in: weekStart))
                Button(day.title) { host.plan([DayMove(id: task.id, day: key)]) }.disabled(at == key)
            }
            Divider()
            Button("Bỏ khỏi tuần") { host.plan([DayMove(id: task.id, day: nil)]) }.disabled(at == nil)
        }
    }
}

/// One day of a habit on the week grid; a click marks it done or takes that back.
private struct HabitCell: View {
    @Environment(HostModel.self) private var host
    let area: PArea
    let date: Date
    let now: Date

    var body: some View {
        let key = PlannedDay.key(date)
        let day = area.day(key)
        let planned = area.habit?.days.contains(WeekDay.iso(date)) == true
        let today = PlannedDay.key(now)
        if planned || day.done {
            Button { host.send("logHabit", ["areaId": area.id, "day": key, "done": !day.done]) } label: {
                Label {
                    Text(verbatim: label(day, past: key < today)).lineLimit(1)
                } icon: {
                    Image(systemName: day.done ? "checkmark.circle.fill" : "circle").contentTransition(.symbolEffect(.replace))
                }
                .font(.caption)
                .foregroundStyle(day.done ? AnyShapeStyle(Color.positive) : AnyShapeStyle(.secondary))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(key > today)
            .moves(with: day)
            .accessibilityLabel("\(area.name): \(label(day, past: key < today))")
        }
    }

    private func label(_ day: HabitDay, past: Bool) -> String {
        if day.done { return String(localized: "Xong") }
        if day.skip { return String(localized: "Bỏ qua") }
        if past { return String(localized: "Lỡ") }
        return area.habit.map { $0.amount($0.target) } ?? ""
    }
}
#endif
