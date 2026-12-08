#if os(iOS)
import Foundation
import UserNotifications

/// The OS rings when a Pomodoro phase ends, so the app does not have to stay awake in the background to count down.
enum TimerAlarm {
    private static let id = "timer.end"

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Arms one notification at the phase end (`endsAt` in host time) or removes it when nothing is running.
    static func sync(_ f: FocusSnapshot, hostNow: Int64) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        // A phase already past has rung; re-arming would ring twice.
        guard f.isRunning, f.isPomodoro, let ends = f.endsAt, ends > hostNow else { return }
        let content = UNMutableNotificationContent()
        let focus = f.phase == "focus"
        content.title = focus ? String(localized: "Hết phiên focus") : String(localized: "Hết giờ nghỉ")
        content.body = focus ? String(localized: "Nghỉ một chút nhé") : String(localized: "Sẵn sàng vào vòng tiếp theo")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: Double(ends - hostNow) / 1000, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
#endif
