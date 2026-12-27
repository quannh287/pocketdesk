#if os(macOS)
import SwiftUI

/// Areas, habits and office hours: the settings behind Today and Week (ADR 0030, ADR 0031).
struct AreasPage: View {
    @Environment(HostModel.self) private var host
    @State private var editing: Draft?

    /// What the sheet edits; `area` nil makes a new one in `place`.
    struct Draft: Identifiable {
        var area: PArea?
        var place: Place
        var id: Int { area?.id ?? 0 }
    }

    var body: some View {
        let f = host.focus
        Form {
            ForEach(Place.allCases) { place in
                Section(place.title) {
                    let areas = f.allAreas.filter { $0.place == place }
                    ForEach(areas) { row($0) }
                    Button(place == .office ? "Thêm dự án…" : "Thêm thói quen…", systemImage: "plus") { editing = Draft(place: place) }
                }
            }
            Section {
                OfficeHoursForm(hours: f.hours)
            } header: {
                Text("Giờ văn phòng")
            } footer: {
                Text("Trong khung giờ này, Hôm nay và Tuần hiện việc ở văn phòng; ngoài khung hiện việc ở nhà. Đổi tay lúc nào cũng được.")
            }
        }
        .formStyle(.grouped)
        .moves(with: f.allAreas.map { [$0.id, $0.place == .office ? 0 : 1, $0.paused ? 1 : 0] })
        .navigationTitle("Dự án & thói quen")
        .sheet(item: $editing) { AreaEditor(draft: $0).sheetSurface() }
        .task(id: host.demoSheet) {
            if host.demoSheet == "area", let a = host.focus.allAreas.first(where: { $0.habit?.unit == .count }) { editing = Draft(area: a, place: a.place) }
        }
    }

    private func row(_ area: PArea) -> some View {
        let count = host.focus.leaves.count { host.focus.area(of: $0)?.id == area.id }
        return LabeledContent {
            HStack(spacing: 12) {
                if !area.paused { WeekDots(area: area, now: HostModel.now()).padding(.trailing, 6) }
                Toggle("Đang theo dõi", isOn: Binding(get: { !area.paused }, set: { host.send("editArea", ["areaId": area.id, "paused": !$0]) }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("Tắt để tạm dừng: ẩn mục này và task của nó khỏi Hôm nay và Tuần")
                Button("Sửa") { editing = Draft(area: area, place: area.place) }
            }
        } label: {
            Text(area.name).foregroundStyle(area.paused ? .secondary : .primary)
            Text(verbatim: detail(area, count))
        }
    }

    private func detail(_ area: PArea, _ count: Int) -> String {
        var parts: [String] = []
        if area.paused { parts.append(String(localized: "Tạm dừng")) }
        if let h = area.habit {
            parts.append(h.isDaily ? String(localized: "\(h.amount(h.target)) hàng ngày") : String(localized: "\(h.amount(h.target)), \(h.days.count) buổi mỗi tuần"))
        }
        if count > 0 || area.habit == nil { parts.append(String(localized: "\(count) việc")) }
        if let m = area.match { parts.append(String(localized: "tự nhận từ ADO: \(m)")) }
        return parts.joined(separator: " · ")
    }
}

private struct OfficeHoursForm: View {
    @Environment(HostModel.self) private var host
    let hours: OfficeHours

    var body: some View {
        LabeledContent("Ngày làm việc") { DayPicker(days: Binding(get: { hours.days }, set: { save(\.days, $0) })) }
        time("Bắt đầu", \.from)
        time("Kết thúc", \.to)
    }

    private func time(_ title: LocalizedStringKey, _ key: WritableKeyPath<OfficeHours, String>) -> some View {
        DatePicker(title, selection: Binding(
            get: { OfficeHours.time(hours[keyPath: key], on: .now) },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                save(key, String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0))
            }), displayedComponents: .hourAndMinute)
    }

    private func save<V>(_ key: WritableKeyPath<OfficeHours, V>, _ value: V) {
        var h = hours
        h[keyPath: key] = value
        // Passing through an empty range while typing a time is normal; the core would refuse it aloud.
        guard h.from < h.to, h != hours else { return }
        host.send("setOfficeHours", ["days": h.days, "from": h.from, "to": h.to])
    }
}

/// T2…CN as toggles; ISO weekdays, Monday = 1.
struct DayPicker: View {
    @Binding var days: [Int]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TaskDay.allCases) { day in
                let iso = day.rawValue + 1
                Toggle(day.short, isOn: Binding(
                    get: { days.contains(iso) },
                    set: { days = ($0 ? days + [iso] : days.filter { $0 != iso }).sorted() }))
                    .toggleStyle(.button)
                    .accessibilityLabel(day.title)
            }
        }
    }
}

struct AreaEditor: View {
    static let nameMax = 60
    static let targetMax = 1000

    @Environment(HostModel.self) private var host
    @Environment(\.dismiss) private var dismiss
    private let area: PArea?
    @State private var name: String
    @State private var place: Place
    @State private var match: String
    @State private var isHabit: Bool
    @State private var days: [Int]
    @State private var unit: Habit.Unit
    @State private var target: Int?
    @State private var noun: String
    @State private var attention: Bool

    init(draft: AreasPage.Draft) {
        area = draft.area
        let habit = draft.area?.habit
        _name = State(initialValue: draft.area?.name ?? "")
        _place = State(initialValue: draft.place)
        _match = State(initialValue: draft.area?.match ?? "")
        _isHabit = State(initialValue: habit != nil || (draft.area == nil && draft.place == .home))
        _days = State(initialValue: habit?.days ?? Array(1...7))
        _unit = State(initialValue: habit?.unit ?? .time)
        // Empty on purpose: the app never suggests a personal target (ADR 0031).
        _target = State(initialValue: habit?.target)
        _noun = State(initialValue: habit?.noun ?? "")
        _attention = State(initialValue: habit?.attention ?? false)
    }

    private var clash: Bool {
        !match.trimmed.isEmpty && host.focus.allAreas.contains { $0.id != area?.id && $0.match?.lowercased() == match.trimmed.lowercased() }
    }

    private var isValid: Bool {
        let named = !name.trimmed.isEmpty && name.trimmed.count <= Self.nameMax
        return named && !clash && (!isHabit || (!days.isEmpty && (1...Self.targetMax).contains(target ?? 0)))
    }

    var body: some View {
        Form {
            Section {
                TextField("Tên", text: $name)
                Picker("Nơi làm", selection: $place) { ForEach(Place.allCases) { Text($0.title).tag($0) } }
                TextField("Tự nhận task từ ADO", text: $match, prompt: Text(verbatim: "KAI"))
                    .help("Khớp với đoạn cuối của Area Path, hoặc tiền tố [X] trong tên task")
                if clash { Text("Dự án khác đã nhận task có tên này.").font(.caption).foregroundStyle(Color.accent) }
            }
            Section {
                Toggle("Là thói quen", isOn: $isHabit)
                if isHabit {
                    LabeledContent("Ngày") { DayPicker(days: $days) }
                    Picker("Tính theo", selection: $unit) {
                        Text("Thời gian").tag(Habit.Unit.time)
                        Text("Số lượng").tag(Habit.Unit.count)
                    }
                    TextField(unit == .time ? "Số phút mỗi buổi" : "Số lượng mỗi buổi", value: $target, format: .number)
                    if unit == .count { TextField("Đơn vị", text: $noun, prompt: Text("bài, trang, km")) }
                    if unit == .time {
                        Toggle(isOn: $attention) {
                            Text("Bài tập chú ý")
                            Text("Nhìn một điểm trên màn hình trống, tự hết giờ. Nên bắt đầu từ 5 phút.")
                        }
                    }
                }
            } footer: {
                if isHabit { Text("Đổi đơn vị hoặc chỉ tiêu không làm thay đổi những ngày đã xong.") }
            }
        }
        .formStyle(.grouped)
        .moves(with: isHabit)
        .moves(with: unit)
        .frame(width: 460)
        .navigationTitle(isHabit ? (area == nil ? "Thêm thói quen" : "Sửa thói quen") : (area == nil ? "Thêm dự án" : "Sửa dự án"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Lưu", action: save).disabled(!isValid) }
        }
    }

    private func save() {
        var args: [String: Any] = ["name": name.trimmed, "place": place.rawValue,
                                   "match": match.trimmed.isEmpty ? NSNull() : match.trimmed]
        if isHabit, let target {
            var habit: [String: Any] = ["days": days, "unit": unit.rawValue, "target": target]
            if unit == .count, !noun.trimmed.isEmpty { habit["noun"] = noun.trimmed }
            if unit == .time, attention { habit["attention"] = true }
            args["habit"] = habit
        } else {
            args["habit"] = NSNull()
        }
        if let area { args["areaId"] = area.id }
        host.send(area == nil ? "addArea" : "editArea", args)
        dismiss()
    }
}
#endif
