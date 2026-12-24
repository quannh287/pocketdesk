#if os(macOS)
import SwiftUI

/// Surfaces and small parts every page of the main window shares (ADR 0037).
extension View {
    /// Theme colors behind and on a page: native lists and forms drop their own background for `graphite`.
    func pageSurface(_ background: Color? = nil) -> some View {
        scrollContentBackground(.hidden)
            .background(background ?? .graphite)
    }

    /// Sheets are their own window, so the theme and tint do not reach them from the page.
    func sheetSurface() -> some View {
        pageSurface().presentationBackground(Color.graphite).tint(Color.accent).preferredColorScheme(.app)
    }

    func card(padding: CGFloat = 16) -> some View {
        self.padding(padding).background(Color.raise, in: .rect(cornerRadius: 12))
    }
}

/// The one accent button of a card, with a label that stays readable on every theme's accent.
struct PrimaryButton: View {
    @Environment(\.controlActiveState) private var controlActive
    @Environment(\.isEnabled) private var enabled
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // An inactive or disabled button drops the accent fill, and `onAccent` alone is unreadable.
            Label(title, systemImage: icon)
                .foregroundStyle(!enabled ? Color.fg2 : controlActive == .inactive ? Color.fg : Color.onAccent)
        }
        .buttonStyle(.borderedProminent)
    }
}

struct PriorityTag: View {
    let priority: Int
    var dim = false

    var body: some View {
        let hot = priority == 1 && !dim
        Text(verbatim: "P\(priority)")
            .font(.caption2.weight(hot ? .bold : .medium)).monospacedDigit()
            .foregroundStyle(hot ? Color.accent : Color.fg2)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(hot ? Color.accent.opacity(0.16) : Color.fg.opacity(0.07), in: .rect(cornerRadius: 4))
            .help("Ưu tiên \(priority) (1 cao nhất)")
    }
}

struct StatTile: View {
    let title: LocalizedStringKey
    let value: String
    var tint = Color.fg

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.app(24, .medium)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.callout).foregroundStyle(Color.fg2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
        .accessibilityElement(children: .combine)
    }
}

/// A habit's week, Monday first: done, missed, still to come; a free day is only a speck.
struct WeekDots: View {
    let area: PArea
    let now: Date

    var body: some View {
        if let habit = area.habit {
            let week = PlannedDay.weekStart(of: now)
            HStack(spacing: 5) {
                ForEach(1...7, id: \.self) { iso in
                    let done = area.day(WeekDay.key(iso, week)).done
                    let planned = habit.days.contains(iso)
                    Circle()
                        .fill(done ? Color.positive : planned ? .clear : Color.fg.opacity(0.18))
                        .strokeBorder(done || !planned ? .clear : iso == WeekDay.iso(now) ? Color.accent : Color.fg3, lineWidth: 1.5)
                        .frame(width: done || planned ? 9 : 4, height: done || planned ? 9 : 4)
                        .frame(width: 9)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tuần này \(area.score(week: week))/\(habit.days.count) buổi")
        }
    }
}

// MARK: - Session

struct ModePicker: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        let f = host.focus
        Picker("Chế độ", selection: Binding(get: { f.mode }, set: { host.send("selectMode", ["mode": $0]) })) {
            Text("Pomodoro").tag("pomodoro")
            Text("Timer").tag("timer")
        }
        .pickerStyle(.segmented)
        // Flipping mid-round keeps the time already spent; only a break has nothing to carry.
        .disabled(f.isFocusing && f.phase != "focus")
        .help(f.isPomodoro ? "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" : "Đếm lên, dừng khi bạn muốn")
    }
}

/// Starts a session on the picked tasks, or opens the window of the one already running.
struct StartFocusButton: View {
    @Environment(HostModel.self) private var host
    @Environment(\.openWindow) private var openWindow
    /// Label color on an accent fill; the prominent style picks white on light accents and ignores one set outside.
    var ink: Color?

    var body: some View {
        let f = host.focus
        let onPhone = host.isConnected
        if f.isFocusing {
            // Focusing on the phone: the Mac stays out of the way, no window to open.
            Button("Mở Focus", systemImage: "arrow.up.forward.app") { openWindow(id: "focus") }
                .disabled(onPhone)
                .help(onPhone ? "Phiên đang chạy trên điện thoại" : "Mở cửa sổ Focus")
        } else {
            Button { host.send("startFocus") } label: {
                Label(onPhone ? "Focus trên điện thoại" : "Bắt đầu focus", systemImage: onPhone ? "iphone.radiowaves.left.and.right" : "play.fill")
                    .foregroundStyle(ink.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground))
            }
            .labelStyle(.titleAndIcon)
            .disabled(f.selected.isEmpty)
            .help(f.selected.isEmpty ? "Bấm Focus ở một dự án, hoặc chọn ít nhất 1 task"
                  : onPhone ? "Bắt đầu \(f.selected.count) task trên điện thoại"
                  : "Chưa nối điện thoại · focus ngay trên Mac với \(f.selected.count) task")
        }
    }
}

struct PauseButton: View {
    @Environment(HostModel.self) private var host
    var ink: Color?

    var body: some View {
        let f = host.focus
        Button { host.send(f.isRunning ? "pause" : "resume") } label: {
            Label(f.overtime ? "Nghỉ" : (f.isRunning ? "Tạm dừng" : "Tiếp tục"),
                  systemImage: f.overtime ? "cup.and.heat.waves.fill" : f.isRunning ? "pause.fill" : "play.fill")
                .foregroundStyle(ink.map(AnyShapeStyle.init) ?? AnyShapeStyle(.foreground))
        }
    }
}

private struct SessionClock: View {
    @Environment(HostModel.self) private var host
    let size: CGFloat

    var body: some View {
        let f = host.focus
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(verbatim: f.clockText(now: nowMs(ctx.date)))
                .font(.app(size, .light)).monospacedDigit()
                .foregroundStyle(f.isRunning ? Color.fg : Color.fg2)
                .lineLimit(1).fixedSize()
        }
    }
}

/// Top of Today: the clock, what it runs on, and the one button that matters.
struct SessionCard: View {
    @Environment(HostModel.self) private var host
    @Environment(\.controlActiveState) private var controlActive

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { clock; words; Spacer(minLength: 0); controls }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) { clock; words }
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .card(padding: 18)
        .moves(with: host.focus.isFocusing)
        .accessibilityElement(children: .contain)
    }

    private var clock: some View { SessionClock(size: 44) }

    private var words: some View {
        let f = host.focus
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.title3.weight(.semibold)).lineLimit(1)
            Text(verbatim: detail).foregroundStyle(f.isRunning ? Color.accent : Color.fg2).lineLimit(1)
        }
        .frame(minWidth: 150, idealWidth: 160, alignment: .leading)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            ModePicker().labelsHidden().fixedSize()
            if host.focus.isFocusing {
                StartFocusButton()
                PauseButton(ink: onProminent).buttonStyle(.borderedProminent)
            } else {
                StartFocusButton(ink: host.focus.selected.isEmpty ? .fg2 : onProminent).buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
        .fixedSize()
    }

    /// An inactive window drops the accent fill, and `onAccent` on what is left is unreadable.
    private var onProminent: Color { controlActive == .inactive ? .fg : .onAccent }

    private var title: String {
        let f = host.focus
        if f.isFocusing { return host.sessionTitle }
        return f.selected.isEmpty ? String(localized: "Chưa chọn việc nào") : String(localized: "\(f.doing.count) việc trong phiên tới")
    }

    private var detail: String {
        let f = host.focus
        if f.isFocusing { return host.menuBarStatus.text }
        if f.selected.isEmpty { return String(localized: "Chọn việc bên dưới, hoặc focus cả dự án") }
        let minutes = Int((f.doing.reduce(0) { $0 + ($1.estimate ?? 0) } * 60).rounded())
        return minutes > 0 ? String(localized: "Ước lượng \(minutes) phút") : f.phaseLabel
    }
}

/// The running session on every other page, at the foot of the sidebar.
struct SidebarSession: View {
    @Environment(HostModel.self) private var host

    var body: some View {
        HStack(spacing: 8) {
            Button { host.page = .today } label: {
                VStack(alignment: .leading, spacing: 2) {
                    SessionClock(size: 22)
                    Text(verbatim: host.sessionTitle).font(.caption).foregroundStyle(Color.fg2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Về trang Hôm nay")
            PauseButton().labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
        }
        .card(padding: 12)
        .padding(.horizontal, 10)
    }
}

extension HostModel {
    /// What the clock runs on: a task, else the whole project or habit.
    var sessionTitle: String {
        focus.current?.title ?? focus.sessionArea?.name ?? String(localized: "Hết task trong phiên này")
    }
}
#endif
