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

    var priority: Int? { rawValue < 4 ? rawValue + 1 : nil }
    var isWeekend: Bool { self == .sat || self == .sun }

    /// Monday-based, so `.mon` is 0 whatever the calendar's first weekday is.
    static var today: TaskDay {
        TaskDay(rawValue: (Calendar.current.component(.weekday, from: .now) + 5) % 7) ?? .mon
    }
}

enum BoardScope: String, CaseIterable, Identifiable {
    case weekday, all
    var id: Self { self }
    var title: String { self == .weekday ? String(localized: "Trong tuần") : String(localized: "Cả tuần") }
    var days: [TaskDay] { TaskDay.allCases.filter { self == .all || !$0.isWeekend } }
}

/// Tasks as day columns: drag a card to another column to move it to that day (its priority).
struct TasksBoard: View {
    @Environment(HostModel.self) private var host
    @Binding var scope: BoardScope
    @Binding var picked: Int?
    let menu: (PTask) -> AnyView

    /// Narrowest a shared column may get before the board goes back to fixed columns and scrolling.
    private static let minColumn: CGFloat = 150
    private static let scrollColumn: CGFloat = 250

    var body: some View {
        GeometryReader { geo in
            // Columns share the width when they fit; below that they keep 250 pt and scroll.
            let gutters = 28 + 12 * CGFloat(scope.days.count - 1)
            let fits = (geo.size.width - gutters) / CGFloat(scope.days.count) >= Self.minColumn
            ScrollView([.vertical, fits ? [] : .horizontal]) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(scope.days) { day in
                        column(day).frame(minWidth: fits ? Self.minColumn : Self.scrollColumn,
                                          maxWidth: fits ? .infinity : Self.scrollColumn)
                    }
                }
                .padding(14)
                .frame(minHeight: geo.size.height, alignment: .top)
            }
        }
        .background(.background)
        // In the board, not the toolbar: it filters the columns, and the toolbar is already full.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Picker("Phạm vi", selection: $scope) {
                    ForEach(BoardScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                // The board inset inherits the window accent; the toolbar pickers stay neutral, so match them.
                .tint(Color.secondary)
                .help("Trong tuần: T2–T6 · Cả tuần: thêm T7 và Chủ nhật")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.bar)
        }
    }

    private func column(_ day: TaskDay) -> some View {
        let f = host.focus
        let roots = day.priority.map { p in f.roots.filter { $0.priority == p } } ?? []
        return VStack(alignment: .leading, spacing: 8) {
            header(day, count: roots.count, minutes: minutes(roots))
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(10)
        .background(day == .today ? AnyShapeStyle(Color.accent.opacity(0.07)) : AnyShapeStyle(.quaternary.opacity(0.25)), in: .rect(cornerRadius: 10))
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

    private func header(_ day: TaskDay, count: Int, minutes: Int) -> some View {
        HStack(spacing: 6) {
            Text(day.title).font(.subheadline).fontWeight(.semibold)
            if day == .today {
                Text("hôm nay").font(.caption).foregroundStyle(Color.accent)
            }
            if let p = day.priority {
                Text(verbatim: "P\(p)").font(.caption).foregroundStyle(Color.accent)
            } else {
                Image(systemName: "lock").font(.caption).foregroundStyle(.tertiary)
                    .help("Chỉ P1–P4 xếp được ngày, nên ngày này chưa nhận task")
                    .accessibilityLabel("Khoá, ngày này chưa nhận task")
            }
            Spacer(minLength: 0)
            Text(minutes > 0 ? "\(count) · \(minutes) phút" : "\(count)")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                .accessibilityLabel(minutes > 0 ? "\(count) task, \(minutes) phút" : "\(count) task")
        }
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
