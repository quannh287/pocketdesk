#if os(iOS)
import SwiftUI

/// Today and Week (ADR 0032); a search looks through every task from either.
struct PocketTodoView: View {
    @Environment(PocketModel.self) private var model
    let showHost: () -> Void
    enum Page: String { case today, week }
    /// What Week shows: one day, the tasks with none, or everything as a tree.
    enum Span: Equatable { case day(String), undated, all }

    // POCKET_PAGE=today|week|undated|all and POCKET_TAB=add|edit open that state for screenshots.
    @State private var page: Page = ["week", "undated", "all"].contains(Self.env("POCKET_PAGE")) ? .week : .today
    /// nil is today, so a phone left open overnight moves on with the date.
    @State private var span: Span? = Self.env("POCKET_PAGE") == "undated" ? .undated : Self.env("POCKET_PAGE") == "all" ? .all : nil
    @State private var weeks = 0
    @State private var collapsed: Set<Int> = []
    /// Projects shown task by task on Today; the rest are one row each.
    @State private var opened: Set<Int> = []
    @State private var searching = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    /// One sheet for add (`task == nil`) and edit: two `.sheet` modifiers on one view do not both present.
    struct Sheet: Identifiable { let task: PTask?; var newDay: String?; var id: Int { task?.id ?? -1 } }
    @State private var sheet: Sheet? = Self.demoSheet()
    @State private var addingChildTo: PTask?
    @State private var childDraft = ""
    @State private var showsDone = false
    @State private var startTick = 0

    private static func env(_ name: String) -> String { ProcessInfo.processInfo.environment[name] ?? "" }
    private static func demoSheet() -> Sheet? {
        switch env("POCKET_TAB") {
        case "add": Sheet(task: nil)
        case "edit": Sheet(task: PocketModel.sampleTasks()[2])
        default: nil
        }
    }

    var body: some View {
        // Days and office hours move on without a snapshot.
        TimelineView(.everyMinute) { ctx in
            TabView(selection: $page) {
                Tab("Hôm nay", systemImage: "sun.max", value: Page.today) { screen(.today, ctx.date) }
                Tab("Tuần", systemImage: "calendar", value: Page.week) { screen(.week, ctx.date) }
            }
        }
        .sheet(item: $sheet) { EditSheet(task: $0.task, newDay: $0.newDay).environment(model) }
        .alert("Thêm task con", isPresented: Binding(get: { addingChildTo != nil }, set: { if !$0 { addingChildTo = nil } })) {
            TextField("Tên task", text: $childDraft).accessibilityIdentifier("dialog.field")
            Button("Thêm") {
                if let p = addingChildTo, !childDraft.isEmpty { model.send("addTask", ["title": childDraft, "parentId": p.id]) }
                childDraft = ""
            }
            Button("Huỷ", role: .cancel) { childDraft = "" }
        } message: { Text(addingChildTo?.title ?? "") }
        .disabled(!model.canSend && model.link != .lost)
        .opacity(model.link == .lost ? 0.5 : 1)
    }

    private func screen(_ page: Page, _ now: Date) -> some View {
        VStack(spacing: 0) {
            header(page, now)
            if model.focus.tasks.isEmpty, model.focus.allAreas.isEmpty {
                empty.transition(.opacity)
            } else if !query.trimmed.isEmpty {
                list { tree(now) }
            } else if page == .today {
                if !model.focus.allAreas.isEmpty { placePicker(now) }
                list { today(now) }
            } else {
                weekPicker(now)
                list { week(now) }
            }
        }
        .background(Color.graphite)
        // safeAreaInset, not overlay: the List insets itself so the button never covers the last row.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .trailing, spacing: 10) {
                if !model.focus.doing.isEmpty { startButton }
                if let undo = model.undo { undoBar(undo) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 16).padding(.bottom, 10)
            .moves(with: model.undo?.id)
            .moves(with: model.focus.doing.isEmpty)
        }
    }

    // MARK: Header

    private func header(_ page: Page, _ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if searching {
                    TextField("Tìm task", text: $query).focused($searchFocused).font(.app(15)).foregroundStyle(Color.fg)
                        .submitLabel(.search).autocorrectionDisabled()
                        .padding(.horizontal, 14).frame(height: 44).background(Color.raise, in: .capsule)
                        .accessibilityIdentifier("tasks.search")
                    iconButton("xmark", "Đóng ô tìm", "tasks.search.close") { searching = false; query = "" }
                } else {
                    Text(page == .today ? "Hôm nay" : "Tuần").font(.app(26, .semibold)).foregroundStyle(Color.fg).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    iconButton("magnifyingglass", "Tìm task", "tasks.search.open") { searching = true; searchFocused = true }
                    iconButton("plus", "Thêm task", "tasks.add") { sheet = Sheet(task: nil, newDay: newDay(page, now)) }.disabled(!model.canSend)
                    iconButton("gearshape", "Cài đặt", "tasks.settings", action: showHost)
                }
            }
            if !searching {
                Button(action: showHost) {
                    HStack(spacing: 6) {
                        Circle().fill(model.link == .connected ? Color.positive : Color.accent).frame(width: 7, height: 7)
                        Text(verbatim: "\(model.host.name) · \(page == .today ? viToday(now) : weekText(now))").lineLimit(1)
                    }
                    .font(.app(12)).foregroundStyle(Color.fg2).padding(.vertical, 4).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tasks.host").accessibilityLabel(model.host.name).accessibilityValue("link=\(String(describing: model.link))")
            }
        }
        .padding(.leading, 20).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 6)
    }

    private func iconButton(_ icon: String, _ label: LocalizedStringKey, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.fg2).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func newDay(_ page: Page, _ now: Date) -> String? {
        if page == .today { return PlannedDay.key(now) }
        if case .day(let day) = shownSpan(now) { return day }
        return nil
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 38, weight: .light)).foregroundStyle(Color.fg3)
            Text("Chưa có task nào").font(.app(15, .medium)).foregroundStyle(Color.fg2)
            Text("Bấm + để thêm, hoặc lấy task từ Mac.").font(.app(12)).foregroundStyle(Color.fg3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        List { rows() }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .moves(with: model.focus.tasks)
            .moves(with: model.focus.selected)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
    }

    // MARK: Today

    private func placePicker(_ now: Date) -> some View {
        Picker("Nơi làm", selection: Binding(get: { model.place(at: now) }, set: { model.pickPlace($0, at: now) })) {
            Text("Tất cả").tag(Place?.none)
            ForEach(Place.allCases) { Text(verbatim: $0.title).tag(Place?.some($0)) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .padding(.horizontal, 20).padding(.bottom, 6)
        .accessibilityIdentifier("today.place")
    }

    @ViewBuilder private func today(_ now: Date) -> some View {
        let f = model.focus
        let key = PlannedDay.key(now)
        let place = model.place(at: now)
        let queue = f.queue(today: key)
        let shown = queue.filter { f.shows(f.area(of: $0), in: place) }
        let folds = f.shownAreas(in: place).contains { $0.habit == nil }
        let all = f.lanes(shown, place: place, today: now, projects: true)
        // Without projects there is nothing to fold: the list stays flat.
        let projects = folds ? all.filter { $0.area?.habit == nil } : []
        let lanes = folds ? all.filter { $0.area?.habit != nil } : all
        let hidden = queue.count { f.shows(f.area(of: $0), in: nil) } - shown.count
        let left = f.leftAtOffice(at: now)
        // A list that knows no areas has tasks that were never given a day; they must not vanish.
        let undated = f.allAreas.isEmpty ? f.leaves.filter { f.day(of: $0) == nil && !f.selected.contains($0.id) } : []

        if hidden > 0 {
            HStack {
                Text("Đang ẩn \(hidden) việc ở nơi khác.").foregroundStyle(Color.fg2)
                Button("Xem") { model.pickPlace(nil, at: now) }.buttonStyle(.plain).foregroundStyle(Color.accent).accessibilityIdentifier("today.hidden.show")
            }
            .font(.app(12)).padding(.top, 8).plainRow()
        }
        if !left.isEmpty {
            let next = f.hours.nextWorkday(after: now)
            HStack(spacing: 10) {
                Image(systemName: "moon").foregroundStyle(Color.accent)
                Text("Hết giờ văn phòng, còn \(left.count) việc chưa xong.").foregroundStyle(Color.fg)
                Spacer(minLength: 0)
                Button("Dời sang \(viDate(next))") { model.putOff(left, to: next) }.buttonStyle(.plain).foregroundStyle(Color.accent).accessibilityIdentifier("today.officeOver.defer")
            }
            .font(.app(12)).padding(12).background(Color.raise, in: .rect(cornerRadius: 12)).plainRow()
        }
        laneHeader(Text("Đang làm \(f.doing.count)/\(FocusSnapshot.doingLimit)"), f.doing.count > FocusSnapshot.doingLimit ? Text("Hơi nhiều").foregroundStyle(Color.accent) : nil)
        if f.doing.isEmpty { note(folds ? "Focus cả dự án, hoặc mở dự án rồi chạm vòng tròn nét đứt để chọn từng việc." : "Chạm vòng tròn nét đứt ở một việc để đưa vào đây.") }
        ForEach(f.doing) { row($0, now) }
        if !f.doing.isEmpty { note("Nút 25:00: chạm chạy Pomodoro, giữ chạy Timer") }
        if folds { laneHeader(Text("Dự án"), nil) }
        ForEach(projects) { lane in
            let open = opened.contains(lane.id)
            PocketProjectRow(lane: lane, open: open, now: now) { withAnimation(.snappy) { opened.formSymmetricDifference([lane.id]) } }.plainRow()
            if open { ForEach(lane.tasks) { row($0, now) } }
        }
        ForEach(lanes) { lane in
            if let area = lane.area, let habit = area.habit, area.isDue(now) {
                laneHeader(Text(verbatim: area.name), Text("Tuần này \(area.score(week: PlannedDay.weekStart(of: now)))/\(habit.days.count) buổi"))
                PocketHabitRow(area: area, habit: habit, now: now).plainRow()
            } else {
                laneHeader(lane.area.map { Text(verbatim: $0.name) } ?? (f.allAreas.isEmpty ? Text("Hàng chờ") : Text("Chưa có dự án")), Text(verbatim: "\(lane.tasks.count)"))
            }
            ForEach(lane.tasks) { row($0, now) }
        }
        if !undated.isEmpty {
            laneHeader(Text("Chưa xếp"), Text(verbatim: "\(undated.count)"))
            ForEach(undated) { row($0, now) }
        }
        if lanes.isEmpty, undated.isEmpty, !folds { note("Hàng chờ hôm nay trống. Xếp việc vào ngày ở mục Tuần.") }
    }

    // MARK: Week

    private func shownSpan(_ now: Date) -> Span { span ?? .day(PlannedDay.key(now)) }
    private func monday(_ now: Date) -> Date { Calendar.current.date(byAdding: .day, value: 7 * weeks, to: PlannedDay.weekStart(of: now)) ?? now }

    private func weekText(_ now: Date) -> String {
        let from = monday(now)
        let to = TaskDay.sun.date(in: from)
        let c = Calendar.current
        return "\(c.component(.day, from: from))/\(c.component(.month, from: from))–\(c.component(.day, from: to))/\(c.component(.month, from: to))"
    }

    private func pick(_ new: Span, _ now: Date) { span = new == .day(PlannedDay.key(now)) ? nil : new }

    private func turn(_ by: Int, _ now: Date) {
        let from: Date = if case .day(let key) = shownSpan(now), let d = PlannedDay.date(key) { d } else { monday(now) }
        weeks += by
        pick(.day(PlannedDay.key(Calendar.current.date(byAdding: .day, value: 7 * by, to: from) ?? from)), now)
    }

    /// Tasks of the week's lanes; a paused area is only in the tree and the search.
    private func planned(_ day: String?) -> [PTask] {
        let f = model.focus
        return f.leaves.filter { f.day(of: $0) == day && f.shows(f.area(of: $0), in: nil) }
    }

    private func weekPicker(_ now: Date) -> some View {
        let start = monday(now)
        let shown = shownSpan(now)
        return VStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(TaskDay.allCases) { d in
                    let date = d.date(in: start)
                    let key = PlannedDay.key(date)
                    let on = shown == .day(key)
                    let n = planned(key).count
                    Button { pick(.day(key), now) } label: {
                        VStack(spacing: 2) {
                            Text(verbatim: d.short).font(.app(11))
                            Text(verbatim: "\(Calendar.current.component(.day, from: date))").font(.app(15, .medium))
                                .foregroundStyle(on ? Color.onAccent : key == PlannedDay.key(now) ? Color.accent : Color.fg)
                            Text(verbatim: n > 0 ? "\(n)" : " ").font(.app(11))
                        }
                        .foregroundStyle(on ? Color.onAccent : Color.fg2)
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(on ? Color.accent : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(d.title), \(n) việc").accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("week.day.\(d.rawValue + 1)")
                }
            }
            HStack(spacing: 8) {
                chip("Chưa xếp \(planned(nil).count)", shown == .undated, "week.undated") { pick(.undated, now) }
                chip("Tất cả", shown == .all, "week.all") { pick(.all, now) }
                Spacer(minLength: 0)
                iconButton("chevron.left", "Tuần trước", "week.previous") { turn(-1, now) }
                iconButton("chevron.right", "Tuần sau", "week.next") { turn(1, now) }
            }
            .padding(.leading, 4)
        }
        .padding(.horizontal, 16)
    }

    private func chip(_ text: LocalizedStringKey, _ on: Bool, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.app(13, .medium)).foregroundStyle(on ? Color.onAccent : Color.fg2)
                .padding(.horizontal, 14).frame(height: 34).background(on ? Color.accent : Color.raise, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier(id)
    }

    @ViewBuilder private func week(_ now: Date) -> some View {
        switch shownSpan(now) {
        case .all: tree(now)
        case .undated: day(nil, now)
        case .day(let key): day(key, now)
        }
    }

    @ViewBuilder private func day(_ key: String?, _ now: Date) -> some View {
        let f = model.focus
        let tasks = planned(key).sorted { ($0.priority, $0.id) < ($1.priority, $1.id) }
        let by = Dictionary(grouping: tasks) { f.area(of: $0)?.id ?? 0 }
        if tasks.isEmpty { note("Chưa có việc nào ở đây.") }
        ForEach(f.allAreas.filter { by[$0.id] != nil }) { area in
            laneHeader(Text(verbatim: area.name), Text(verbatim: "\(by[area.id]?.count ?? 0)"))
            ForEach(by[area.id] ?? []) { row($0, now) }
        }
        if let rest = by[0] {
            // Without areas there is one lane, and naming it says nothing.
            if !f.allAreas.isEmpty { laneHeader(Text("Chưa có dự án"), Text(verbatim: "\(rest.count)")) }
            ForEach(rest) { row($0, now) }
        }
    }

    // MARK: Tree

    @ViewBuilder private func tree(_ now: Date) -> some View {
        let f = model.focus
        let doneTasks = f.doneTasks.filter { $0.matches(query) }
        ForEach(f.roots(matching: query)) { root in
            let kids = f.children(of: root.id)
            if kids.isEmpty {
                row(root, now, tree: true)
            } else {
                parentRow(root, kids)
                if !collapsed.contains(root.id) { ForEach(kids) { row($0, now, tree: true, isChild: true) } }
            }
        }
        if !doneTasks.isEmpty {
            Button { showsDone.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down").rotationEffect(.degrees(showsDone ? 0 : -90))
                    Text("Đã xong · \(doneTasks.count)")
                }
                .font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg2).padding(.vertical, 8).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityIdentifier("tasks.done.toggle").accessibilityValue(showsDone ? "expanded" : "collapsed").plainRow()
            if showsDone {
                ForEach(doneTasks) { t in
                    HStack(spacing: 12) {
                        Button { model.send("completeTask", ["taskId": t.id, "on": false, "rev": t.rev ?? 0]) } label: { Check(value: .on) }.buttonStyle(.plain)
                            .accessibilityIdentifier("tasks.done.\(t.id)").accessibilityLabel(t.title)
                        Text(t.title).strikethrough().font(.app(13)).foregroundStyle(Color.fg2)
                        Spacer()
                    }
                    .plainRow()
                }
            }
        }
    }

    // MARK: Rows

    private func laneHeader(_ name: Text, _ trailing: Text?) -> some View {
        HStack {
            name.font(.app(12, .medium))
            Spacer()
            trailing?.font(.app(11))
        }
        .foregroundStyle(Color.fg2).padding(.top, 16).padding(.bottom, 4).accessibilityAddTraits(.isHeader).plainRow()
    }

    private func note(_ text: LocalizedStringKey) -> some View { Text(text).font(.app(12)).foregroundStyle(Color.fg2).plainRow() }

    /// Dashed, not an empty circle: that one means "mark done", as on a habit.
    private func doingMark(_ value: Check.Value, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: value == .on ? "target" : value == .mixed ? "circle.lefthalf.filled" : "circle.dashed")
                .font(.system(size: 19)).foregroundStyle(value == .off ? Color.fg2 : Color.accent)
                .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value == .on ? "Bỏ khỏi phiên focus" : "Đưa vào phiên focus")
    }

    private func meta(_ t: PTask, isParent: Bool) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: isParent ? "PBI" : "TASK").font(.app(9.5, .medium))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.fg3))
            Text(verbatim: "#\(t.id)")
            Text(verbatim: t.state).foregroundStyle(t.state == "Active" ? Color.fg : Color.fg2)
            Text(verbatim: "P\(t.priority)")
            if let n = model.focus.pomodoros[String(t.id)], n > 0 { Text(verbatim: String(repeating: "●", count: min(n, 8))) }
            let worked = t.completedWork ?? 0
            if worked > 0 || t.estimate != nil {
                Text(verbatim: PocketFormat.duration(worked) + (t.estimate.map { " / " + PocketFormat.duration($0) } ?? ""))
            }
        }
        .font(.app(11)).foregroundStyle(Color.fg2).lineLimit(1)
    }

    /// Under a lane the area is already named, so this says what is left: how late, and under which parent.
    private func planMeta(_ t: PTask, _ now: Date) -> some View {
        let f = model.focus
        let worked = t.completedWork ?? 0
        let hours = worked > 0 || t.estimate != nil ? PocketFormat.duration(worked) + (t.estimate.map { " / " + PocketFormat.duration($0) } ?? "") : nil
        return HStack(spacing: 8) {
            if let day = f.day(of: t), day < PlannedDay.key(now), let late = PlannedDay.date(day) {
                Text("Trễ từ \(viDate(late))").font(.app(11, .medium)).foregroundStyle(Color.accent)
            }
            Text(verbatim: ["#\(t.id)", f.parent(of: t)?.title, hours].compactMap(\.self).joined(separator: " · "))
        }
        .font(.app(11)).foregroundStyle(Color.fg2).lineLimit(1)
    }

    private func parentRow(_ task: PTask, _ kids: [PTask]) -> some View {
        let picked = kids.count { model.focus.selected.contains($0.id) }
        let open = !collapsed.contains(task.id)
        return HStack(alignment: .top, spacing: 0) {
            doingMark(picked == 0 ? .off : picked == kids.count ? .on : .mixed) { model.send("toggleGroup", ["groupId": task.id]) }
                .accessibilityIdentifier("tasks.group.\(task.id).doing")
            Button { sheet = Sheet(task: task) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.app(15, .semibold)).foregroundStyle(Color.fg).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        meta(task, isParent: true)
                        Text(verbatim: "\(picked)/\(kids.count)").font(.app(11)).foregroundStyle(picked > 0 ? Color.fg : Color.fg2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 11).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tasks.group.\(task.id)").accessibilityLabel(task.title).accessibilityValue("\(picked)/\(kids.count) selected")
            Button {
                withAnimation(.snappy) { if open { collapsed.insert(task.id) } else { collapsed.remove(task.id) } }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.fg2)
                    .rotationEffect(.degrees(open ? 0 : -90)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tasks.group.\(task.id).toggle").accessibilityLabel("Thu gọn").accessibilityValue(open ? "expanded" : "collapsed")
        }
        .plainRow()
        // No swipe to another day on a parent: its children may each have their own.
        .swipeActions(edge: .leading) { completeButton(task) }
        .contextMenu { menu(task) }
    }

    private func row(_ task: PTask, _ now: Date, tree: Bool = false, isChild: Bool = false) -> some View {
        let on = model.focus.selected.contains(task.id)
        let waiting = model.awaitingHost.contains("deleteTask:\(task.id)")
        let next = model.focus.deferDay(of: task, now: now)
        return HStack(alignment: .top, spacing: 0) {
            doingMark(on ? .on : .off) { model.send("toggleSelected", ["taskId": task.id]) }
                .accessibilityIdentifier("tasks.row.\(task.id).doing")
            Button { sheet = Sheet(task: task) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.app(isChild ? 13 : 14, .medium)).foregroundStyle(waiting ? Color.fg3 : Color.fg)
                        .multilineTextAlignment(.leading)
                    if waiting {
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Xác nhận trên Mac…") }
                            .font(.app(11)).foregroundStyle(Color.accent)
                    } else if tree {
                        meta(task, isParent: false)
                    } else {
                        planMeta(task, now)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12).padding(.trailing, 10).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tasks.row.\(task.id)").accessibilityLabel(task.title).accessibilityValue(on ? "selected" : "not selected")
        }
        .background(on ? Color.raise : .clear, in: .rect(cornerRadius: 12))
        .padding(.leading, isChild ? 26 : 0)
        .overlay(alignment: .leading) {
            if isChild { Rectangle().fill(Color.fg3.opacity(0.6)).frame(width: 1).padding(.leading, 21).padding(.vertical, -1) }
        }
        .plainRow()
        .swipeActions(edge: .leading) { completeButton(task) }
        .swipeActions(edge: .trailing) {
            Button { model.putOff([task], to: next) } label: { Label("Dời sang \(viDate(next))", systemImage: "arrow.right") }.tint(Color.accent)
        }
        .contextMenu { menu(task) }
    }

    private func completeButton(_ task: PTask) -> some View {
        Button { model.complete(task) } label: { Label("Xong", systemImage: "checkmark") }.tint(Color.positive)
    }

    @ViewBuilder private func menu(_ task: PTask) -> some View {
        Button("Sửa", systemImage: "pencil") { sheet = Sheet(task: task) }.accessibilityIdentifier("tasks.menu.edit")
        Button("Thêm task con", systemImage: "text.badge.plus") { addingChildTo = task }.accessibilityIdentifier("tasks.menu.addChild")
        Button("Hoàn thành", systemImage: "checkmark.circle") { model.complete(task) }.accessibilityIdentifier("tasks.menu.complete")
        Button("Xoá (Mac xác nhận)", systemImage: "trash", role: .destructive) { model.send("deleteTask", ["taskId": task.id, "rev": task.rev ?? 0]) }
    }

    // MARK: Bottom

    private func undoBar(_ undo: PocketUndo) -> some View {
        HStack {
            Text(verbatim: undo.text).lineLimit(1)
            Spacer(minLength: 12)
            Button("Hoàn tác") { model.undoLast() }.buttonStyle(.plain).fontWeight(.semibold).accessibilityIdentifier("tasks.undo")
        }
        .font(.app(13)).foregroundStyle(Color.graphite)
        .padding(.horizontal, 16).frame(height: 48).background(Color.fg, in: .rect(cornerRadius: 12))
        .transition(.opacity)
    }

    /// Tap runs a 25-minute Pomodoro, a long press the open-ended stopwatch (ADR 0015).
    private var startButton: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill").font(.system(size: 14))
            Text(verbatim: "25:00").font(.app(15, .semibold))
        }
        .foregroundStyle(Color.onAccent)
        .padding(.horizontal, 20).frame(height: 52)
        .background(Color.accent, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { start("pomodoro") }
        .onLongPressGesture { start("timer") }
        .sensoryFeedback(.impact(weight: .light), trigger: startTick)
        .transition(.scale.combined(with: .opacity))
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("Bắt đầu focus").accessibilityIdentifier("tasks.start")
        .accessibilityAction { start("pomodoro") }
        .accessibilityAction(named: "Chạy Timer") { start("timer") }
    }

    private func start(_ mode: String) {
        startTick += 1
        model.send("selectMode", ["mode": mode])
        model.send("startFocus")
    }
}

private extension View {
    func plainRow() -> some View {
        listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 1, leading: 16, bottom: 1, trailing: 16))
    }
}

/// One project on Today: how much waits, and a clock for all of it (ADR 0034).
struct PocketProjectRow: View {
    @Environment(PocketModel.self) private var model
    let lane: TodayLane
    let open: Bool
    let now: Date
    let toggle: () -> Void

    var body: some View {
        let f = model.focus
        let key = PlannedDay.key(now)
        let late = lane.tasks.count { (f.day(of: $0) ?? key) < key }
        let loose = f.looseTimes.filter { $0.area.id == lane.area?.id }.reduce(0) { $0 + $1.ms }
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 0) {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.fg2)
                        .rotationEffect(.degrees(open ? 90 : 0)).opacity(lane.tasks.isEmpty ? 0 : 1).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: lane.area?.name ?? String(localized: "Chưa có dự án")).font(.app(14, .medium)).foregroundStyle(Color.fg)
                        HStack(spacing: 8) {
                            if lane.tasks.isEmpty { Text("Không có việc chờ hôm nay") } else { Text("\(lane.tasks.count) việc chờ") }
                            if late > 0 { Text("\(late) trễ").foregroundStyle(Color.accent) }
                            if loose > 0 { Text("\(Int(loose / 60_000)) phút chưa ghi vào việc") }
                        }
                        .font(.app(12)).foregroundStyle(Color.fg2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).allowsHitTesting(!lane.tasks.isEmpty)
            .accessibilityValue(open ? Text("Đang mở") : Text("Đang thu gọn")).accessibilityIdentifier("project.\(lane.id)")
            if let area = lane.area {
                Button("Focus", systemImage: "play.fill") {
                    // As for tasks: the mode of the last session must not decide this one (ADR 0015).
                    model.send("selectMode", ["mode": "pomodoro"])
                    model.send("startArea", ["areaId": area.id, "day": key])
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color.fg).font(.app(13, .medium))
                .accessibilityLabel("Focus cả \(area.name)").accessibilityIdentifier("project.\(area.id).focus")
            }
        }
        .padding(.vertical, 4)
    }
}

/// Today's session of a habit: how far along, and the ways to move it on (ADR 0031).
struct PocketHabitRow: View {
    @Environment(PocketModel.self) private var model
    let area: PArea
    let habit: Habit
    let now: Date

    var body: some View {
        let key = PlannedDay.key(now)
        let day = area.day(key)
        HStack(alignment: .top, spacing: 0) {
            Button { log(key, ["done": !day.done]) } label: {
                Image(systemName: day.done ? "checkmark.circle.fill" : "circle").font(.system(size: 19))
                    .foregroundStyle(day.done ? Color.positive : Color.fg2)
                    .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(day.done ? "Bỏ đánh dấu xong" : "Đánh dấu xong hôm nay").accessibilityIdentifier("habit.\(area.id).done")
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: area.status(now)).font(.app(14, .medium)).foregroundStyle(Color.fg).padding(.top, 12)
                HStack(spacing: 8) {
                    if !day.done, let owed = area.owed(today: now) { Button("Bỏ qua") { log(owed, ["skip": true]) }.accessibilityIdentifier("habit.\(area.id).skip") }
                    if habit.unit == .count {
                        if day.count > 0 {
                            Button { log(key, ["add": -1]) } label: { Text(verbatim: "−1") }.accessibilityLabel("Bớt 1").accessibilityIdentifier("habit.\(area.id).less")
                        }
                        Button { log(key, ["add": 1]) } label: { Text(verbatim: "+\(habit.amount(1))") }.accessibilityIdentifier("habit.\(area.id).add")
                    }
                    if !day.done {
                        Button("Focus", systemImage: "play.fill") {
                            // As for tasks: the mode of the last session must not decide this one (ADR 0015).
                            model.send("selectMode", ["mode": "pomodoro"])
                            model.send("startHabit", ["areaId": area.id, "day": key])
                        }
                        .accessibilityIdentifier("habit.\(area.id).focus")
                    }
                }
                .buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color.fg).font(.app(13, .medium))
            }
            Spacer(minLength: 0)
        }
        .moves(with: day)
    }

    private func log(_ day: String, _ fields: [String: Any]) {
        model.send("logHabit", fields.merging(["areaId": area.id, "day": day]) { a, _ in a })
    }
}

/// Adds a task (`task == nil`) or edits one; a native Form like Settings.
struct EditSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: PTask?
    @State private var title = ""
    @State private var notes = ""
    @State private var priority = 2
    /// The day a new task lands on: the one being looked at, or it would vanish from the list it was added to.
    var newDay: String?
    @State private var pomodoros = 0
    /// The day the task counts under, its own or its parent's; only a change is sent.
    @State private var day: String?
    @State private var area: Int?
    @FocusState private var titleFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Tên task", text: $title).focused($titleFocused).accessibilityIdentifier("edit.title")
                    TextField("Ghi chú", text: $notes, axis: .vertical).lineLimit(3...6).accessibilityIdentifier("edit.notes")
                }
                Section {
                    Toggle("Có ngày dự định", isOn: Binding(get: { day != nil }, set: { day = $0 ? oldDay ?? PlannedDay.key(.now) : nil }))
                        .accessibilityIdentifier("edit.hasDay")
                    if let shown = PlannedDay.date(day) {
                        DatePicker("Ngày dự định", selection: Binding(get: { shown }, set: { day = PlannedDay.key($0) }), displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .environment(\.locale, Locale(identifier: "vi_VN")).accessibilityIdentifier("edit.day")
                    }
                    if !model.focus.allAreas.isEmpty {
                        Picker("Dự án", selection: $area) {
                            Text("Tự động").tag(Int?.none)
                            ForEach(model.focus.allAreas.filter { !$0.paused || $0.id == area }) { Text(verbatim: $0.name).tag(Int?.some($0.id)) }
                            Text("Không có dự án").tag(Int?.some(0))
                        }
                        .accessibilityIdentifier("edit.area")
                    }
                } footer: {
                    if let task, task.plannedOn == nil, day != nil, day == oldDay { Text("Ngày này theo task cha.") }
                }
                Section("Ưu tiên") {
                    Picker("Ưu tiên", selection: $priority) { ForEach(1...4, id: \.self) { Text(verbatim: "P\($0)").tag($0) } }
                        .pickerStyle(.segmented).accessibilityIdentifier("edit.priority")
                }
                Section {
                    Stepper(value: $pomodoros, in: 0...99) {
                        LabeledContent("Ước lượng", value: pomodoros == 0 ? String(localized: "Chưa đặt") : String(localized: "\(pomodoros) pomodoro · \(PocketFormat.duration(Double(pomodoros) * PocketFormat.pomodoroHours))"))
                    }
                    .accessibilityIdentifier("edit.estimate")
                    if let task { LabeledContent("Đã làm", value: PocketFormat.duration(task.completedWork ?? 0)) }
                }
                if let task {
                    Button("Xoá (Mac xác nhận)", role: .destructive) {
                        model.send("deleteTask", ["taskId": task.id, "rev": task.rev ?? 0])
                        dismiss()
                    }
                    .accessibilityIdentifier("edit.delete")
                }
            }
            .font(.app(15))
            .foregroundStyle(Color.fg)
            .scrollContentBackground(.hidden)
            .background(Color.graphite)
            .navigationTitle(task == nil ? "Thêm task" : "Sửa task").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() }.accessibilityIdentifier("dialog.cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button(task == nil ? "Thêm" : "Lưu", action: save).tint(Color.accent)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("dialog.confirm")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.app)
        .onAppear {
            day = oldDay; area = task?.area
            title = task?.title ?? ""; notes = task?.notes ?? ""; priority = task?.priority ?? 2
            pomodoros = Int(((task?.estimate ?? 0) / PocketFormat.pomodoroHours).rounded())
        }
        // Focusing in onAppear cancels the sheet when it presents at launch.
        .task { if task == nil { try? await Task.sleep(for: .milliseconds(400)); titleFocused = true } }
    }

    private var oldDay: String? { task.map { model.focus.day(of: $0) } ?? newDay }

    private func save() {
        var args: [String: Any] = ["title": title.trimmingCharacters(in: .whitespaces), "notes": notes.trimmingCharacters(in: .whitespacesAndNewlines),
                                   "priority": priority, "estimate": pomodoros == 0 ? NSNull() : Double(pomodoros) * PocketFormat.pomodoroHours]
        if let day, task == nil || day != oldDay { args["plannedOn"] = day }
        if area != task?.area { args["area"] = area ?? NSNull() }
        if let task { args["taskId"] = task.id; args["rev"] = task.rev ?? 0 }
        model.send(task == nil ? "addTask" : "editTask", args)
        // Not a plain null: the task would take its parent's day right back (ADR 0030).
        if let task, day == nil, oldDay != nil { model.plan([DayMove(id: task.id, day: nil)]) }
        dismiss()
    }
}
#endif
