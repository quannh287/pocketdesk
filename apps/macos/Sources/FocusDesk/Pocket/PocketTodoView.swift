#if os(iOS)
import SwiftUI

struct PocketTodoView: View {
    @Environment(PocketModel.self) private var model
    let showHost: () -> Void
    @State private var draft = ""
    @State private var collapsed: Set<Int> = []
    @State private var editing: PTask?
    @State private var addingChildTo: PTask?
    @State private var childDraft = ""
    @State private var showsDone = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.focus.tasks.isEmpty {
                empty
            } else {
                list
            }
        }
        .background(Color.graphite)
        .safeAreaInset(edge: .bottom) { startBar }
        .sheet(item: $editing) { EditSheet(task: $0).environment(model).presentationDetents([.height(300)]) }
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
                Text(verbatim: "\(model.openTasks.count) việc · \(model.focus.selected.count) đã chọn").accessibilityIdentifier("tasks.summary")
                    .font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg2)
                HStack {
                    Text("Task của tôi").font(.app(26, .semibold)).foregroundStyle(Color.fg)
                    Spacer()
                    Button(action: showHost) {
                        HStack(spacing: 6) {
                            Circle().fill(model.link == .connected ? Color.sage : Color.amber).frame(width: 7, height: 7)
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
            HStack(spacing: 10) {
                Image(systemName: "plus").foregroundStyle(Color.fg3)
                TextField("Thêm task…", text: $draft)
                    .font(.app(14)).foregroundStyle(Color.fg).focused($fieldFocused)
                    .accessibilityIdentifier("tasks.add.field")
                    .submitLabel(.done).onSubmit(add)
                if !draft.isEmpty {
                    Button("Thêm", action: add).font(.app(13, .semibold)).foregroundStyle(Color.amber).accessibilityIdentifier("tasks.add.submit")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Color.raise, in: .rect(cornerRadius: 12))
            PocketModeTabs()
            Text(model.focus.isPomodoro ? "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" : "Đếm lên, dừng khi bạn muốn")
                .font(.app(11.5)).foregroundStyle(Color.fg2)
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 6)
    }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        model.send("addTask", ["title": t])
        draft = ""
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 38, weight: .light)).foregroundStyle(Color.fg3)
            Text("Chưa có task nào").font(.app(15, .medium)).foregroundStyle(Color.fg2)
            Text("Gõ vào ô phía trên để thêm việc đầu tiên.").font(.app(12)).foregroundStyle(Color.fg3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onTapGesture { fieldFocused = true }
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
                                Button { model.send("completeTask", ["taskId": t.id, "on": false]) } label: { Check(value: .on) }.buttonStyle(.plain)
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
                            Text(verbatim: "Đã xong · \(model.doneTasks.count)")
                        }
                        .font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("tasks.done.toggle").accessibilityValue(showsDone ? "expanded" : "collapsed")
                }
            }
        }
        .listStyle(.plain)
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
                            .font(.app(11)).foregroundStyle(Color.amber)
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
            Button { model.send("completeTask", ["taskId": task.id, "on": true]) } label: { Label("Xong", systemImage: "checkmark") }.tint(Color.sage)
        }
        .swipeActions(edge: .trailing) { deleteButton(task) }
        .contextMenu { menu(task) }
    }

    private func deleteButton(_ task: PTask) -> some View {
        Button(role: .destructive) { model.send("deleteTask", ["taskId": task.id]) } label: { Label("Xoá", systemImage: "trash") }
    }

    @ViewBuilder private func menu(_ task: PTask) -> some View {
        Button("Sửa", systemImage: "pencil") { editing = task }.accessibilityIdentifier("tasks.menu.edit")
        Button("Thêm task con", systemImage: "text.badge.plus") { addingChildTo = task }.accessibilityIdentifier("tasks.menu.addChild")
        Button("Hoàn thành", systemImage: "checkmark.circle") { model.send("completeTask", ["taskId": task.id, "on": true]) }.accessibilityIdentifier("tasks.menu.complete")
        Button("Xoá (Mac xác nhận)", systemImage: "trash", role: .destructive) { model.send("deleteTask", ["taskId": task.id]) }
    }

    private var startBar: some View {
        let n = model.focusTasks.count
        return VStack(spacing: 10) {
            Button { model.send("startFocus") } label: {
                HStack {
                    Text(n == 0 ? "Chọn ít nhất 1 task" : "Bắt đầu focus").fontWeight(.semibold)
                    Spacer()
                    if n > 0 { Text(verbatim: "\(n) task · \(model.focus.isPomodoro ? "25:00" : "00:00 ↑")").font(.app(12)).opacity(0.65) }
                }
                .padding(.vertical, 6).padding(.horizontal, 4).frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true).tint(.white).foregroundStyle(.black)
            .controlSize(.extraLarge)
            .disabled(n == 0 || !model.canSend)
            .accessibilityIdentifier("tasks.start").accessibilityLabel("Bắt đầu focus")
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Color.graphite)
    }
}

struct EditSheet: View {
    @Environment(PocketModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let task: PTask
    @State private var title = ""
    @State private var priority = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sửa task").font(.app(18, .semibold)).foregroundStyle(Color.fg)
            TextField("Tên task", text: $title).accessibilityIdentifier("dialog.field").font(.app(15)).padding(12).background(Color.raise, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 6) {
                Text("Ưu tiên").font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg3)
                Picker("Ưu tiên", selection: $priority) { ForEach(1...4, id: \.self) { Text(verbatim: "P\($0)").tag($0) } }.pickerStyle(.segmented)
            }
            HStack {
                Button("Huỷ") { dismiss() }.foregroundStyle(Color.fg2).accessibilityIdentifier("dialog.cancel")
                Spacer()
                Button("Lưu") {
                    model.send("editTask", ["taskId": task.id, "title": title, "priority": priority]); dismiss()
                }
                .font(.app(14, .semibold)).foregroundStyle(Color.amber).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("dialog.confirm")
            }
        }
        .padding(24)
        .background(Color.graphite)
        .preferredColorScheme(.dark)
        .onAppear { title = task.title; priority = task.priority }
    }
}
#endif
