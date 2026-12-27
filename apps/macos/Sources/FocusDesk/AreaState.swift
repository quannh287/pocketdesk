import Foundation

enum Place: String, Codable, CaseIterable, Identifiable, Sendable {
    case office, home
    var id: Self { self }
    var title: String { self == .office ? String(localized: "Văn phòng") : String(localized: "Ở nhà") }
}

/// A habit's rhythm; `days` are ISO weekdays, Monday = 1 (ADR 0031).
struct Habit: Codable, Hashable, Sendable {
    enum Unit: String, Codable, Sendable { case time, count }
    var days: [Int]
    var unit: Unit
    var target: Int
    var noun: String?
    /// Trained in the Attention window; `HabitDay.count` then holds the lapses noticed (ADR 0040).
    var attention: Bool?

    var isDaily: Bool { days.count == 7 }

    func amount(_ n: Int) -> String {
        switch (unit, noun) {
        case (.time, _): String(localized: "\(n) phút")
        case (.count, let noun?): "\(n) \(noun)"
        case (.count, nil): String(localized: "\(n) lần")
        }
    }
}

struct HabitDay: Codable, Hashable, Sendable {
    var ms: Int64 = 0
    var count = 0
    var done = false
    var skip = false
    /// The part of `ms` spent on a whole project that no task has been given yet (ADR 0034).
    var looseMs: Int64?
    /// Longest stretch without a lapse in the day's attention sessions.
    var bestMs: Int64?
}

/// A project or a habit, and where it happens (ADR 0030).
struct PArea: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    var name: String
    var place: Place
    var paused = false
    var match: String?
    var habit: Habit?
    var log: [String: HabitDay]?

    func day(_ key: String) -> HabitDay { log?[key] ?? HabitDay() }

    /// How far into the target `key` is, in the habit's own unit.
    func got(_ key: String) -> Int { habit?.unit == .count ? day(key).count : Int(day(key).ms / 60_000) }

    /// Finished sessions in the week, made-up ones included; never more than were planned.
    func score(week: Date) -> Int {
        min(habit?.days.count ?? 0, (1...7).count { day(WeekDay.key($0, week)).done })
    }

    /// The missed session of this week that `today` could make up. A daily habit has no free day
    /// to move it to, and a session already done on a free day pays the oldest miss.
    func owed(today: Date) -> String? {
        guard let habit, !habit.isDaily else { return nil }
        let week = PlannedDay.weekStart(of: today)
        let now = WeekDay.iso(today)
        guard !habit.days.contains(now) else { return nil }
        let missed = habit.days.sorted().filter { $0 < now }.map { WeekDay.key($0, week) }.filter { !day($0).done && !day($0).skip }
        let madeUp = (1...7).count { !habit.days.contains($0) && day(WeekDay.key($0, week)).done }
        return missed.dropFirst(madeUp).first
    }

    /// One line on how today's session stands.
    func status(_ today: Date) -> String {
        guard let habit else { return "" }
        let key = PlannedDay.key(today)
        if day(key).done { return String(localized: "Đã xong hôm nay") }
        if got(key) > 0 { return String(localized: "\(got(key)) trên \(habit.amount(habit.target))") }
        if let missed = PlannedDay.date(owed(today: today)), let name = TaskDay(rawValue: WeekDay.iso(missed) - 1)?.title {
            return String(localized: "Lỡ buổi \(name), bù hôm nay: \(habit.amount(habit.target))")
        }
        return String(localized: "\(habit.amount(habit.target)) hôm nay")
    }

    /// Whether Today has a row for the habit: a session is planned, done or owed.
    func isDue(_ today: Date) -> Bool {
        guard let habit else { return false }
        return habit.days.contains(WeekDay.iso(today)) || day(PlannedDay.key(today)).done || owed(today: today) != nil
    }
}

/// Attention training (ADR 0040). Read from the log alone, so raising the target restarts the count.
extension PArea {
    static let attentionCap = 13

    /// Days of the last seven that met the target, and how many earn a longer session: five, or every planned one.
    func attentionStreak(today: Date) -> (full: Int, need: Int) {
        guard let habit else { return (0, 0) }
        let full = (0..<7).count { i in
            Calendar.current.date(byAdding: .day, value: -i, to: today).map { got(PlannedDay.key($0)) >= habit.target } ?? false
        }
        return (full, min(5, habit.days.count))
    }

    /// The session length after this one; nil at the cap.
    var attentionStep: Int? {
        guard let habit, habit.attention == true, habit.target < Self.attentionCap else { return nil }
        return min(habit.target + 3, Self.attentionCap)
    }

    /// A longer session to offer once the current one is a routine.
    func nextAttentionTarget(today: Date) -> Int? {
        let streak = attentionStreak(today: today)
        return streak.full >= streak.need ? attentionStep : nil
    }

    /// Longest stretch in the days a snapshot carries, so a recent record rather than an all-time one.
    var recordMs: Int64 { (log ?? [:]).values.compactMap(\.bestMs).max() ?? 0 }

    /// The latest trained day before `key`.
    func lastTrained(before key: String) -> HabitDay? {
        (log ?? [:]).filter { $0.key < key && $0.value.ms > 0 }.max { $0.key < $1.key }?.value
    }
}

/// How attention training goes over time. Only days with a measured stretch count.
struct AttentionReport {
    struct Day: Identifiable, Equatable {
        let date: Date
        let bestMs: Int64
        var id: Date { date }
    }

    struct Week: Equatable {
        var days = 0
        /// Mean of each day's longest stretch.
        var bestMs: Int64 = 0
        var lapsesPerMinute = 0.0
    }

    /// The last 30 days, oldest first; 0 where nothing was trained.
    let days: [Day]
    let week: Week
    let weekBefore: Week
    let recordMs: Int64

    init?(_ area: PArea, today: Date) {
        guard area.habit?.attention == true, area.recordMs > 0 else { return nil }
        let cal = Calendar.current
        let end = cal.startOfDay(for: today)
        func date(_ ago: Int) -> Date { cal.date(byAdding: .day, value: -ago, to: end) ?? end }
        func week(_ ago: Range<Int>) -> Week {
            let logs = ago.map { area.day(PlannedDay.key(date($0))) }.filter { ($0.bestMs ?? 0) > 0 && $0.ms > 0 }
            guard !logs.isEmpty else { return Week() }
            return Week(days: logs.count, bestMs: logs.reduce(0) { $0 + ($1.bestMs ?? 0) } / Int64(logs.count),
                        lapsesPerMinute: Double(logs.reduce(0) { $0 + $1.count }) * 60_000 / Double(logs.reduce(0) { $0 + $1.ms }))
        }
        days = (0..<30).reversed().map { Day(date: date($0), bestMs: area.day(PlannedDay.key(date($0))).bestMs ?? 0) }
        self.week = week(0..<7)
        weekBefore = week(7..<14)
        recordMs = area.recordMs
    }
}

/// One finished attention session, in seconds from its start.
struct AttentionTrace: Equatable {
    let lapses: [Double]
    let length: Double

    /// The unbroken stretches between lapses, in order.
    var stretches: [ClosedRange<Double>] {
        let cuts = [0] + lapses.map { min(max($0, 0), length) }.sorted() + [length]
        return zip(cuts, cuts.dropFirst()).map { $0...$1 }
    }

    var longest: ClosedRange<Double> {
        stretches.max { $0.upperBound - $0.lowerBound < $1.upperBound - $1.lowerBound } ?? 0...0
    }
}

enum WeekDay {
    /// Monday = 1, as the core counts them.
    static func iso(_ date: Date) -> Int { (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1 }

    static func key(_ iso: Int, _ week: Date) -> String {
        PlannedDay.key(Calendar.current.date(byAdding: .day, value: iso - 1, to: week) ?? week)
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
        return cal.date(byAdding: .day, value: 1 - WeekDay.iso(start), to: start) ?? start
    }
}

/// When the person is at the office; every other hour is home. Read on the viewer's clock.
struct OfficeHours: Codable, Hashable, Sendable {
    var days = [1, 2, 3, 4, 5]
    var from = "08:00"
    var to = "17:30"

    static func time(_ hhmm: String, on day: Date) -> Date {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: p.first ?? 0, minute: p.count > 1 ? p[1] : 0, second: 0, of: day) ?? day
    }

    func isWorkday(_ date: Date) -> Bool { days.contains(WeekDay.iso(date)) }

    func place(at now: Date) -> Place {
        isWorkday(now) && now >= Self.time(from, on: now) && now < Self.time(to, on: now) ? .office : .home
    }

    /// The day's office hours are over; the time to put what is left on another day.
    func isOver(at now: Date) -> Bool { isWorkday(now) && now >= Self.time(to, on: now) }

    /// The next moment `place` changes; a hand-picked filter lasts until then.
    func nextSwitch(after now: Date) -> Date {
        for i in 0...7 {
            guard let day = Calendar.current.date(byAdding: .day, value: i, to: now), isWorkday(day) else { continue }
            if let t = [from, to].map({ Self.time($0, on: day) }).first(where: { $0 > now }) { return t }
        }
        return .distantFuture
    }

    func nextWorkday(after now: Date) -> Date {
        let ahead = (1...7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }
        return ahead.first(where: isWorkday) ?? ahead[0]
    }
}

/// Today's queue for one area; `area` is nil for the tasks that are in none.
struct TodayLane: Identifiable {
    let area: PArea?
    let tasks: [PTask]
    var id: Int { area?.id ?? 0 }
}

/// Focus time on a whole project, one day, still waiting for a task to carry it to ADO.
struct LooseTime: Identifiable, Equatable {
    let area: PArea
    let day: String
    let ms: Int64
    var id: String { "\(area.id)/\(day)" }
}

/// Tasks ADO filed under a project that no area claims yet.
struct AreaSuggestion: Identifiable, Equatable {
    let name: String
    let count: Int
    var id: String { name }
}

/// One `editTask` of a replan; a nil `day` takes the task off the week.
struct DayMove: Equatable {
    let id: Int
    let day: String?
}

/// Areas, days and lanes on top of the snapshot (ADR 0030). Pure: `today` comes in as a key.
extension FocusSnapshot {
    /// A nudge, never a limit the app enforces.
    static let doingLimit = 3

    var allAreas: [PArea] { areas ?? [] }
    var hours: OfficeHours { officeHours ?? OfficeHours() }

    func area(of task: PTask) -> PArea? {
        taskAreas?[String(task.id)].flatMap { id in allAreas.first { $0.id == id } }
    }

    /// Open tasks with no open children: the things one can actually sit down and do.
    var leaves: [PTask] {
        let parents = Set(openTasks.compactMap(\.parentId))
        return openTasks.filter { !parents.contains($0.id) }
    }

    func parent(of task: PTask) -> PTask? { task.parentId.flatMap { id in tasks.first { $0.id == id } } }

    /// A child without a day of its own follows its parent (ADR 0019).
    func day(of task: PTask) -> String? { task.plannedOn ?? parent(of: task)?.plannedOn }

    /// In the focus session and not finished in it yet.
    var doing: [PTask] { focusTasks.filter { !done.contains($0.id) } }

    /// `place` nil shows both. Paused areas are out; a task in no area belongs to every place.
    func shows(_ area: PArea?, in place: Place?) -> Bool {
        guard let area else { return true }
        return !area.paused && (place == nil || area.place == place)
    }

    func shownAreas(in place: Place?) -> [PArea] { allAreas.filter { shows($0, in: place) } }

    /// Planned for today or earlier, not in the session, most urgent first.
    func queue(today: String) -> [PTask] {
        let busy = Set(doing.map(\.id))
        return leaves
            .filter { !busy.contains($0.id) && !done.contains($0.id) && (day(of: $0) ?? "9999") <= today }
            .sorted { ($0.priority, day(of: $0) ?? "", $0.id) < ($1.priority, day(of: $1) ?? "", $1.id) }
    }

    /// Office work due by today and still open once the day's office hours are over.
    func leftAtOffice(at now: Date) -> [PTask] {
        guard hours.isOver(at: now) else { return [] }
        let today = PlannedDay.key(now)
        return leaves.filter { t in !done.contains(t.id) && (day(of: t) ?? "9999") <= today && area(of: t).map { $0.place == .office && !$0.paused } == true }
    }

    /// Where a swipe puts a task off to: past today and past its own day, on a workday for office work (ADR 0032).
    func deferDay(of task: PTask, now: Date) -> Date {
        let from = max(PlannedDay.date(day(of: task)) ?? now, Calendar.current.startOfDay(for: now))
        if area(of: task)?.place == .office { return hours.nextWorkday(after: from) }
        return Calendar.current.date(byAdding: .day, value: 1, to: from) ?? from
    }

    /// The project or habit the session is on, also while one of its tasks has the clock.
    var sessionArea: PArea? { (currentArea ?? currentHabit).flatMap { id in allAreas.first { $0.id == id } } }

    /// The session is on a whole project, so its tasks are a choice, not a list to work through.
    var isProjectSession: Bool { sessionArea.map { $0.habit == nil } ?? false }

    /// What the Focus window lists: the picked tasks, or the project's own for today.
    func sessionGroups(today: String) -> [FocusGroupView] {
        guard let area = sessionArea, isProjectSession else { return focusGroups }
        return groups { t in self.area(of: t)?.id == area.id && (selected.contains(t.id) || (day(of: t) ?? "9999") <= today) }
    }

    /// Under a minute is a start by mistake, not work to account for.
    var looseTimes: [LooseTime] {
        allAreas.flatMap { a in
            (a.log ?? [:]).compactMap { day, log in
                (log.looseMs ?? 0) >= 60_000 ? LooseTime(area: a, day: day, ms: log.looseMs ?? 0) : nil
            }
        }
        .sorted { ($0.day, $0.area.id) < ($1.day, $1.area.id) }
    }

    /// Tasks that can carry a project's time: its open ones, and those finished in the sprint ADO still returns.
    func carriers(of area: PArea, day: String) -> [PTask] {
        let parents = Set(tasks.compactMap(\.parentId))
        return tasks
            .filter { t in
                guard !parents.contains(t.id), self.area(of: t)?.id == area.id else { return false }
                return !t.isDone || t.plannedOn == day || t.ado.map { $0.lastSeen >= syncedAt ?? .max } == true
            }
            .sorted { ($0.plannedOn == day ? 0 : 1, $0.priority, $0.id) < ($1.plannedOn == day ? 0 : 1, $1.priority, $1.id) }
    }

    /// Areas with nothing queued are left out, except one whose habit is due and, with `projects`, every project.
    func lanes(_ tasks: [PTask], place: Place?, today: Date, projects: Bool = false) -> [TodayLane] {
        let by = Dictionary(grouping: tasks) { area(of: $0)?.id ?? 0 }
        let named = shownAreas(in: place)
            .filter { by[$0.id] != nil || $0.isDue(today) || (projects && $0.habit == nil) }
            .map { TodayLane(area: $0, tasks: by[$0.id] ?? []) }
        return named + (by[0].map { [TodayLane(area: nil, tasks: $0)] } ?? [])
    }

    var areaSuggestions: [AreaSuggestion] {
        // Only automatic tasks: 0 is a person saying "none", which is not a gap to fill.
        let hints = openTasks.filter { $0.area == nil && area(of: $0) == nil }.compactMap(\.ado?.areaHint)
        return Dictionary(grouping: hints) { $0.lowercased() }.values
            .map { AreaSuggestion(name: $0[0], count: $0.count) }
            .sorted { $0.name < $1.name }
    }

    /// Puts each task on its day. Taking a child off the week while its parent holds a day would
    /// hand it that day again, so the parent's day moves down to the other children first.
    func moves(_ wanted: [DayMove]) -> [DayMove] {
        var out: [Int: String?] = [:]
        for w in wanted where w.day == nil {
            guard let t = tasks.first(where: { $0.id == w.id }), let p = parent(of: t), let held = p.plannedOn else { continue }
            out[p.id] = .some(nil)
            for kid in tasks where kid.parentId == p.id && kid.plannedOn == nil && !kid.isDone { out[kid.id] = held }
        }
        for w in wanted { out[w.id] = w.day }
        return out
            .map { DayMove(id: $0.key, day: $0.value) }
            .filter { m in tasks.contains { $0.id == m.id && $0.plannedOn != m.day } }
            .sorted { $0.id < $1.id }
    }

    /// Late tasks dealt over the workdays left this week, today included, most urgent first.
    func spread(_ late: [PTask], today: Date) -> [DayMove] {
        let week = PlannedDay.weekStart(of: today)
        let left = hours.days.sorted().filter { $0 >= WeekDay.iso(today) }.map { WeekDay.key($0, week) }
        let days = left.isEmpty ? [PlannedDay.key(hours.nextWorkday(after: today))] : left
        return late.enumerated().map { DayMove(id: $1.id, day: days[$0 % days.count]) }
    }
}
