import Foundation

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

/// "Hôm nay", "Ngày mai", else "7 thg 12", with the year once it is another one: a planned day, never a time.
func viDate(_ d: Date) -> String {
    let cal = Calendar.current
    if cal.isDateInToday(d) { return String(localized: "Hôm nay") }
    if cal.isDateInTomorrow(d) { return String(localized: "Ngày mai") }
    let style = Date.FormatStyle(locale: Locale(identifier: "vi_VN")).day().month(.abbreviated)
    return d.formatted(cal.isDate(d, equalTo: .now, toGranularity: .year) ? style : style.year())
}

/// "Thứ Ba, 22 tháng 12".
func viToday(_ d: Date) -> String {
    d.formatted(Date.FormatStyle(locale: Locale(identifier: "vi_VN")).weekday(.wide).day().month(.wide))
}
