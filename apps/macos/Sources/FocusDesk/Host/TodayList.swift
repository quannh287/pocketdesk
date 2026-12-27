#if os(macOS)
import SwiftUI

/// Today (ADR 0030): what is in the session, then what is queued, area by area.
struct TodayList: View {
    @Environment(HostModel.self) private var host
    let place: Place?
    let only: Int?
    let query: String
    let now: Date
    @Binding var picked: Int?
    let menu: (PTask) -> AnyView
    /// Ids of the projects shown task by task; the rest are one row each.
    @AppStorage("todayOpenAreas") private var opened = ""

    var body: some View {
        let f = host.focus
        let today = PlannedDay.key(now)
        let queue = f.queue(today: today).filter { t in t.matches(query) || f.parent(of: t)?.matches(query) == true }
        let shown = queue.filter { f.shows(f.area(of: $0), in: place) }
        let lanes = f.lanes(shown, place: place, today: now, projects: query.isEmpty)
            .filter { only == nil || ($0.area?.id ?? 0) == only }
        List(selection: $picked) {
            doing(today)
            Section {
                ForEach(lanes.filter { $0.area?.habit == nil }) { lane in
                    // A search is for tasks, so a hit is never left folded away.
                    let open = !query.isEmpty || isOpen(lane.id)
                    ProjectRow(lane: lane, open: open, now: now) { toggle(lane.id) }.selectionDisabled()
                    if open { ForEach(lane.tasks) { queued($0, today) } }
                }
            } header: { if lanes.contains(where: { $0.area?.habit == nil }) { Text("Dự án") } }
            ForEach(lanes.filter { $0.area?.habit != nil }) { lane in
                Section {
                    if let area = lane.area, area.isDue(now) { HabitRow(area: area, now: now).selectionDisabled() }
                    ForEach(lane.tasks) { row($0, today) }
                } header: {
                    HStack {
                        Text(verbatim: lane.area?.name ?? "")
                        if place == nil, let area = lane.area { Text(area.place.title).foregroundStyle(.secondary) }
                    }
                }
            }
            footer(lanes, all: queue)
        }
        // Above the list, not in it: as a conditional section it made NSTableView warn of a reentrant update.
        .safeAreaInset(edge: .top, spacing: 0) { notices(shown, today) }
        // Rows slide between the session and the queue; -1 keeps the two lists apart.
        .moves(with: f.doing.map(\.id) + [-1] + lanes.flatMap { [$0.id] + $0.tasks.map(\.id) })
        .moves(with: opened)
    }

    private func isOpen(_ id: Int) -> Bool { opened.split(separator: ",").contains("\(id)") }

    private func toggle(_ id: Int) {
        let rest = opened.split(separator: ",").map(String.init).filter { $0 != "\(id)" }
        opened = (isOpen(id) ? rest : rest + ["\(id)"]).joined(separator: ",")
    }

    private func queued(_ task: PTask, _ today: String) -> some View {
        HStack {
            row(task, today)
            Spacer(minLength: 0)
            if let area = host.focus.area(of: task) {
                Button("Focus việc này", systemImage: "play.fill") {
                    host.startArea(area.id, task: task.id, at: now)
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("Chỉ focus việc này")
            }
        }
        .padding(.leading, 20)
        .tag(task.id)
    }

    private func row(_ task: PTask, _ today: String) -> some View {
        let f = host.focus
        let day = f.day(of: task)
        return TaskLine(task: task, showsDay: false, parent: f.parent(of: task)?.title,
                        late: day.flatMap { $0 < today ? PlannedDay.date($0) : nil })
            .tag(task.id)
            .contextMenu { menu(task) }
    }

    // MARK: - Đang làm

    /// Everything in the session, whatever the place filter says: hiding it would hide what the clock runs on.
    @ViewBuilder private func doing(_ today: String) -> some View {
        let f = host.focus
        let doing = f.doing
        Section {
            if doing.isEmpty, f.sessionArea == nil {
                HStack(spacing: 4) {
                    Text("Focus cả dự án, hoặc mở dự án rồi bấm")
                    Image(systemName: "circle.dashed")
                    Text("để chọn từng việc.")
                }
                .foregroundStyle(.secondary).selectionDisabled()
            }
            ForEach(doing) { task in
                HStack {
                    row(task, today)
                    Spacer(minLength: 0)
                    if f.isFocusing, f.currentId != task.id {
                        Button("Chuyển sang") { host.send("selectTask", ["taskId": task.id]) }
                            .help("Cho đồng hồ chạy tiếp ở việc này")
                    }
                }
                .tag(task.id)
            }
        } header: {
            let over = doing.count - FocusSnapshot.doingLimit
            HStack {
                Text("Đang làm \(doing.count)/\(FocusSnapshot.doingLimit)").contentTransition(.numericText(value: Double(doing.count)))
                if over > 0 {
                    Text("Vượt \(over) việc, trả bớt về hàng chờ để tập trung").foregroundStyle(Color.accent)
                }
            }
        }
    }

    // MARK: - Nhắc

    @ViewBuilder private func notices(_ shown: [PTask], _ today: String) -> some View {
        let f = host.focus
        let left = f.leftAtOffice(at: now)
        let late = shown.filter { (f.day(of: $0) ?? today) < today }
        let hints = f.areaSuggestions
        if !left.isEmpty || !late.isEmpty || !hints.isEmpty {
            VStack(spacing: 8) {
                if !left.isEmpty {
                    let next = f.hours.nextWorkday(after: now)
                    notice("Hết giờ văn phòng, còn \(left.count) việc chưa xong.", "moon") {
                        Button("Dời sang \(viDate(next))") { postpone(left, to: next) }
                    }
                } else if !late.isEmpty {
                    notice("\(late.count) việc trễ từ những ngày trước.", "clock.badge.exclamationmark") {
                        Menu("Xếp lại") {
                            Button("Chia đều các ngày còn lại trong tuần") { host.plan(f.spread(late, today: now)) }
                            Button("Nhận hết hôm nay") { host.plan(late.map { DayMove(id: $0.id, day: today) }) }
                            Button("Bỏ khỏi tuần") { host.plan(late.map { DayMove(id: $0.id, day: nil) }) }
                        }
                        .fixedSize()
                    }
                }
                ForEach(hints) { hint in
                    notice("\(hint.count) task từ ADO thuộc \(hint.name), dự án chưa có ở đây.", "square.stack.3d.up") {
                        Button("Tạo dự án \(hint.name)") {
                            host.send("addArea", ["name": String(hint.name.prefix(AreaEditor.nameMax)), "place": Place.office.rawValue, "match": hint.name])
                        }
                    }
                }
            }
            .card(padding: 12)
            .padding(.horizontal, 18).padding(.bottom, 8)
            .background(Color.graphite)
            .transition(.opacity)
        }
    }

    private func notice<Action: View>(_ text: LocalizedStringKey, _ icon: String, @ViewBuilder action: () -> Action) -> some View {
        HStack {
            Label { Text(text) } icon: { Image(systemName: icon).foregroundStyle(Color.accent) }
            Spacer(minLength: 0)
            action()
        }
    }

    /// Off today and out of the session, unless the clock is still running on them.
    private func postpone(_ tasks: [PTask], to day: Date) {
        let f = host.focus
        host.plan(tasks.map { DayMove(id: $0.id, day: PlannedDay.key(day)) })
        guard !f.isFocusing else { return }
        for t in tasks where f.selected.contains(t.id) { host.send("toggleSelected", ["taskId": t.id]) }
    }

    // MARK: - Cuối trang

    @ViewBuilder private func footer(_ lanes: [TodayLane], all: [PTask]) -> some View {
        let f = host.focus
        let used = Set(lanes.compactMap { $0.area?.id })
        let idle = f.shownAreas(in: place).filter { !used.contains($0.id) }.map(\.name)
        let hidden = place == nil ? 0 : all.count { t in f.shows(f.area(of: t), in: nil) && !f.shows(f.area(of: t), in: place) }
        if lanes.isEmpty || !idle.isEmpty || hidden > 0 {
            Section {
                Group {
                    if lanes.isEmpty { Text("Hàng chờ hôm nay trống. Xếp việc vào ngày ở trang Tuần.") }
                    if !idle.isEmpty { Text("Hôm nay không có: \(idle.joined(separator: ", "))") }
                    if hidden > 0 {
                        HStack {
                            Text(place == .home ? "Đang ẩn \(hidden) việc ở văn phòng." : "Đang ẩn \(hidden) việc ở nhà.")
                            Button("Xem ngay") { host.pickPlace(nil, at: now) }.buttonStyle(.link)
                        }
                    }
                }
                .foregroundStyle(.secondary).selectionDisabled()
            }
        }
    }
}

/// One project on Today: how much waits, and a clock for all of it (ADR 0034).
struct ProjectRow: View {
    @Environment(HostModel.self) private var host
    let lane: TodayLane
    let open: Bool
    let now: Date
    let toggle: () -> Void

    var body: some View {
        let f = host.focus
        let today = PlannedDay.key(now)
        let late = lane.tasks.count { (f.day(of: $0) ?? today) < today }
        let loose = f.looseTimes.filter { $0.area.id == lane.area?.id }.reduce(0) { $0 + $1.ms }
        let live = f.isFocusing && lane.area != nil && f.sessionArea?.id == lane.area?.id
        HStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .opacity(lane.tasks.isEmpty ? 0 : 1)
                        .frame(width: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lane.area?.name ?? String(localized: "Chưa có dự án")).fontWeight(.medium)
                        HStack(spacing: 6) {
                            if lane.tasks.isEmpty { Text("Không có việc chờ hôm nay") } else { Text("\(lane.tasks.count) việc chờ") }
                            if late > 0 { Text("\(late) trễ").foregroundStyle(Color.accent) }
                            if loose > 0 { Text("\(Int(loose / 60_000)) phút chưa ghi vào việc") }
                            if live { Label("Đang focus", systemImage: "timer").foregroundStyle(Color.accent) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // Not `disabled`: that dims the name of a project that can still be focused.
            .allowsHitTesting(!lane.tasks.isEmpty)
            .accessibilityValue(open ? Text("Đang mở") : Text("Đang thu gọn"))
            if let area = lane.area, !live || f.currentId != nil {
                Button(live ? "Cả dự án" : "Focus", systemImage: "play.fill") { host.startArea(area.id, at: now) }
                    .help("Chạy đồng hồ cho cả dự án, không cần chọn việc")
            }
        }
        .padding(.vertical, 4)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .moves(with: live)
    }
}

/// Today's session of a habit: how far along, the week so far, and the ways to move it on.
struct HabitRow: View {
    @Environment(HostModel.self) private var host
    let area: PArea
    let now: Date

    var body: some View {
        if let habit = area.habit {
            let key = PlannedDay.key(now)
            let day = area.day(key)
            let owed = day.done ? nil : area.owed(today: now)
            let live = host.focus.currentHabit == area.id
            HStack(spacing: 10) {
                Button { log(key, ["done": !day.done]) } label: {
                    Image(systemName: day.done ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(day.done ? AnyShapeStyle(Color.positive) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .help(day.done ? "Bỏ đánh dấu" : "Xong hôm nay")
                .accessibilityLabel(day.done ? "Bỏ đánh dấu xong" : "Đánh dấu xong hôm nay")
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: area.status(now)).contentTransition(.numericText(value: Double(area.got(key))))
                    HStack(spacing: 6) {
                        WeekDots(area: area, now: now)
                        if habit.unit == .count, day.ms >= 60_000 { Text("Đã focus \(Int(day.ms / 60_000)) phút") }
                        if live { Label("Đang focus", systemImage: "timer").foregroundStyle(Color.accent) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let owed { Button("Bỏ qua") { log(owed, ["skip": true]) }.help("Không bù buổi đã lỡ") }
                if habit.unit == .count {
                    if day.count > 0 {
                        Button { log(key, ["add": -1]) } label: { Text(verbatim: "−1") }.accessibilityLabel("Bớt 1")
                    }
                    Button("+\(habit.amount(1))") { log(key, ["add": 1]) }
                }
                if habit.attention == true {
                    if !day.done, !live {
                        Button("Tập", systemImage: "eye") { host.startAttention(area.id) }
                            .disabled(host.focus.isFocusing)
                            .help("Nhìn một điểm trong \(habit.target) phút")
                    }
                } else if !day.done, !live {
                    Button("Focus", systemImage: "play.fill") { host.send("startHabit", ["areaId": area.id, "day": key]) }
                }
            }
            .padding(.vertical, 4)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .moves(with: day)
            .moves(with: live)
        }
    }

    private func log(_ day: String, _ fields: [String: Any]) {
        host.send("logHabit", fields.merging(["areaId": area.id, "day": day]) { a, _ in a })
    }
}
#endif
