#if os(iOS)
import SwiftUI

struct PocketTodoView: View {
    @Environment(PocketModel.self) private var model
    let showHost: () -> Void
    @State private var collapsed: Set<Int> = []
    /// One sheet for add (`task == nil`) and edit: two `.sheet` modifiers on one view do not both present.
    struct Sheet: Identifiable { let task: PTask?; var id: Int { task?.id ?? -1 } }
    // POCKET_TAB=add|edit opens the sheet for screenshots, like the other design-review scenarios.
    @State private var sheet: Sheet? = Self.demoSheet()

    private static func demoSheet() -> Sheet? {
        switch ProcessInfo.processInfo.environment["POCKET_TAB"] {
        case "add": Sheet(task: nil)
        case "edit": Sheet(task: PocketModel.sampleTasks()[2])
        default: nil
        }
    }
    @State private var addingChildTo: PTask?
    @State private var childDraft = ""
    @State private var showsDone = false

    @State private var startTick = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.focus.tasks.isEmpty {
                empty.transition(.opacity)
            } else {
                list.transition(.opacity)
            }
        }
        .animation(.snappy, value: model.focus.tasks.isEmpty)
        .background(Color.graphite)
        // safeAreaInset, not overlay: the List insets itself so the buttons never cover the last row.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(alignment: .bottom) { startPill; Spacer(minLength: 12); addButton }
        }
        .sheet(item: $sheet) { EditSheet(task: $0.task).environment(model) }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(model.openTasks.count) việc · \(model.focus.selected.count) đã chọn").accessibilityIdentifier("tasks.summary")
                    .font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg2)
                HStack {
                    Text("Task của tôi").font(.app(26, .semibold)).foregroundStyle(Color.fg)
                    Spacer()
                    Button(action: showHost) {
                        HStack(spacing: 6) {
                            Circle().fill(model.link == .connected ? Color.positive : Color.accent).frame(width: 7, height: 7)
                            Text(model.host.name).font(.app(12, .medium)).lineLimit(1)
                        }
                        .foregroundStyle(Color.fg2)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.raise, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tasks.host").accessibilityLabel(model.host.name).accessibilityValue("link=\(String(describing: model.link))")
                    Button(action: showHost) {
                        Image(systemName: "gearshape").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.fg2)
                            .frame(width: 34, height: 34).background(Color.raise, in: .circle)
                    }
                    .buttonStyle(.plain).accessibilityLabel("Cài đặt").accessibilityIdentifier("tasks.settings")
                }
            }
            PocketModeTabs()
            Text(model.focus.isPomodoro ? "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" : "Đếm lên, dừng khi bạn muốn")
                .font(.app(11.5)).foregroundStyle(Color.fg2)
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 6)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 38, weight: .light)).foregroundStyle(Color.fg3)
            Text("Chưa có task nào").font(.app(15, .medium)).foregroundStyle(Color.fg2)
            Text("Bấm + để thêm, hoặc lấy task từ Mac.").font(.app(12)).foregroundStyle(Color.fg3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List {
            ForEach(model.roots) { root in
                let kids = model.children(of: root.id)
                if kids.isEmpty {
                    row(root, isChild: false)
                } else {
                    parentRow(root, kids)
                    if !collapsed.contains(root.id) {
                        ForEach(kids) { row($0, isChild: true) }
                    }
                }
            }
            if !model.doneTasks.isEmpty {
                Section {
                    if showsDone {
                        ForEach(model.doneTasks) { t in
                            HStack(spacing: 12) {
                                Button { model.send("completeTask", ["taskId": t.id, "on": false, "rev": t.rev ?? 0]) } label: { Check(value: .on) }.buttonStyle(.plain)
                                    .accessibilityIdentifier("tasks.done.\(t.id)").accessibilityLabel(t.title)
                                Text(t.title).strikethrough().font(.app(13)).foregroundStyle(Color.fg3)
                                Spacer()
                            }
                            .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                    }
                } header: {
                    Button { withAnimation(.snappy) { showsDone.toggle() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.down").rotationEffect(.degrees(showsDone ? 0 : -90))
                            Text("Đã xong · \(model.doneTasks.count)")
                        }
                        .font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("tasks.done.toggle").accessibilityValue(showsDone ? "expanded" : "collapsed")
                }
            }
        }
        .listStyle(.plain)
        .animation(.snappy, value: model.focus.tasks.map(\.id))
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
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

    private func parentRow(_ task: PTask, _ kids: [PTask]) -> some View {
        let picked = kids.count { model.focus.selected.contains($0.id) }
        let open = !collapsed.contains(task.id)
        return HStack(alignment: .top, spacing: 12) {
            Button { model.send("toggleGroup", ["groupId": task.id]) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Check(value: picked == 0 ? .off : picked == kids.count ? .on : .mixed).padding(.top, 1)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(task.title).font(.app(15, .semibold)).foregroundStyle(Color.fg).multilineTextAlignment(.leading)
                        HStack(spacing: 8) {
                            meta(task, isParent: true)
                            Text(verbatim: "\(picked)/\(kids.count)").font(.app(11)).foregroundStyle(picked > 0 ? Color.fg : Color.fg2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tasks.group.\(task.id)").accessibilityLabel(task.title).accessibilityValue("\(picked)/\(kids.count) selected")
            Button {
                withAnimation(.snappy) { if open { collapsed.insert(task.id) } else { collapsed.remove(task.id) } }
            } label: {
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.fg2)
                    .rotationEffect(.degrees(open ? 0 : -90)).frame(width: 36, height: 36).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tasks.group.\(task.id).toggle").accessibilityLabel("Thu gọn").accessibilityValue(open ? "expanded" : "collapsed")
        }
        .padding(.top, 10)
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .swipeActions(edge: .trailing) { deleteButton(task) }
        .contextMenu { menu(task) }
    }

    private func row(_ task: PTask, isChild: Bool) -> some View {
        let on = model.focus.selected.contains(task.id)
        let waiting = model.awaitingHost.contains("deleteTask:\(task.id)")
        return Button { model.send("toggleSelected", ["taskId": task.id]) } label: {
            HStack(alignment: .top, spacing: 12) {
                Check(value: on ? .on : .off, size: isChild ? 16 : 18).padding(.top, 1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title).font(.app(isChild ? 13 : 14, .medium)).foregroundStyle(waiting ? Color.fg3 : Color.fg)
                        .multilineTextAlignment(.leading)
                    if waiting {
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Xác nhận trên Mac…") }
                            .font(.app(11)).foregroundStyle(Color.accent)
                    } else {
                        meta(task, isParent: false)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(isChild ? 8 : 10)
            .padding(.leading, isChild ? 22 : 0)
            .overlay(alignment: .leading) {
                if isChild { Rectangle().fill(Color.fg3.opacity(0.6)).frame(width: 1).padding(.leading, 19).padding(.vertical, -1) }
            }
            .background(on ? Color.raise : .clear, in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tasks.row.\(task.id)").accessibilityLabel(task.title).accessibilityValue(on ? "selected" : "not selected")
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: 1, leading: 12, bottom: 1, trailing: 12))
        .swipeActions(edge: .leading) {
            Button { model.send("completeTask", ["taskId": task.id, "on": true, "rev": task.rev ?? 0]) } label: { Label("Xong", systemImage: "checkmark") }.tint(Color.positive)
        }
        .swipeActions(edge: .trailing) {
            deleteButton(task)
            Button { sheet = Sheet(task: task) } label: { Label("Sửa", systemImage: "pencil") }.tint(Color.accent)
        }
        .contextMenu { menu(task) }
    }

    // Tasks mostly come from sources (ADR 0009); manual entry is one button, not a permanent field.
    private var addButton: some View {
        Button { sheet = Sheet(task: nil) } label: {
            Image(systemName: "plus").font(.system(size: 22, weight: .semibold)).foregroundStyle(Color.onAccent)
                .frame(width: 56, height: 56).background(Color.accent, in: .circle)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .buttonStyle(PillPress())
        .padding(.trailing, 20).padding(.bottom, 8)
        .disabled(!model.canSend)
        .accessibilityIdentifier("tasks.add").accessibilityLabel("Thêm task")
    }

    private func deleteButton(_ task: PTask) -> some View {
        Button(role: .destructive) { model.send("deleteTask", ["taskId": task.id, "rev": task.rev ?? 0]) } label: { Label("Xoá", systemImage: "trash") }
    }

    @ViewBuilder private func menu(_ task: PTask) -> some View {
        Button("Sửa", systemImage: "pencil") { sheet = Sheet(task: task) }.accessibilityIdentifier("tasks.menu.edit")
        Button("Thêm task con", systemImage: "text.badge.plus") { addingChildTo = task }.accessibilityIdentifier("tasks.menu.addChild")
        Button("Hoàn thành", systemImage: "checkmark.circle") { model.send("completeTask", ["taskId": task.id, "on": true, "rev": task.rev ?? 0]) }.accessibilityIdentifier("tasks.menu.complete")
        Button("Xoá (Mac xác nhận)", systemImage: "trash", role: .destructive) { model.send("deleteTask", ["taskId": task.id, "rev": task.rev ?? 0]) }
    }

    private var startPill: some View {
        let enabled = !model.focusTasks.isEmpty && model.canSend
        return Button { startTick += 1; model.send("startFocus") } label: {
            HStack(spacing: 8) {
                Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(enabled ? Color.accent : Color.fg3)
                Text(verbatim: model.focus.isPomodoro ? "25:00" : "0:00↑").font(.app(13, .semibold))
            }
            .foregroundStyle(enabled ? Color.fg : Color.fg3)
            .padding(.horizontal, 18).frame(height: 44)
            .background(Color.graphite, in: .capsule)
            .overlay(Capsule().strokeBorder(enabled ? Color.accent : Color.fg3, lineWidth: 1.5))
        }
        .buttonStyle(PillPress())
        .sensoryFeedback(.impact(weight: .light), trigger: startTick)
        .disabled(!enabled)
        .animation(.easeOut(duration: 0.2), value: enabled)
        .padding(.leading, 20).padding(.bottom, 14)
        .accessibilityIdentifier("tasks.start").accessibilityLabel("Bắt đầu focus")
    }
}

private struct PillPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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
    @State private var pomodoros = 0
    @FocusState private var titleFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Tên task", text: $title).focused($titleFocused).accessibilityIdentifier("edit.title")
                    TextField("Ghi chú", text: $notes, axis: .vertical).lineLimit(3...6).accessibilityIdentifier("edit.notes")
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
            title = task?.title ?? ""; notes = task?.notes ?? ""; priority = task?.priority ?? 2
            pomodoros = Int(((task?.estimate ?? 0) / PocketFormat.pomodoroHours).rounded())
        }
        // Focusing in onAppear cancels the sheet when it presents at launch.
        .task { if task == nil { try? await Task.sleep(for: .milliseconds(400)); titleFocused = true } }
    }

    private func save() {
        var args: [String: Any] = ["title": title.trimmingCharacters(in: .whitespaces), "notes": notes.trimmingCharacters(in: .whitespacesAndNewlines),
                                   "priority": priority, "estimate": pomodoros == 0 ? NSNull() : Double(pomodoros) * PocketFormat.pomodoroHours]
        if let task { args["taskId"] = task.id; args["rev"] = task.rev ?? 0 }
        model.send(task == nil ? "addTask" : "editTask", args)
        dismiss()
    }
}
#endif
