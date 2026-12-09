import SwiftUI

/// One line under the clock: sprint name, hours left, a bar weighted by estimate, tasks done. Not interactive.
struct SprintStrip: View {
    let sprint: SprintSummary
    let u: CGFloat
    var dim = false

    var body: some View {
        let tint = sprint.isComplete ? Color.positive : Color.accent
        HStack(spacing: 2.2 * u) {
            Group { if sprint.name.isEmpty { Text("Sprint") } else { Text(verbatim: sprint.name) } }.textCase(.uppercase).lineLimit(1)
            Group {
                if sprint.isComplete { Text("Xong sprint") } else { Text("\(Self.hours(sprint.hoursLeft)) h còn lại") }
            }
            .foregroundStyle(sprint.isComplete ? Color.positive : Color.fg).fontWeight(.medium)
            Capsule().fill(Color.fg.opacity(0.14)).frame(width: 24 * u, height: max(4, 1.4 * u))
                .overlay(alignment: .leading) { Capsule().fill(tint).scaleEffect(x: max(0.001, sprint.fraction), anchor: .leading) }
            Text(verbatim: "\(sprint.done)/\(sprint.total)").foregroundStyle(Color.fg).fontWeight(.medium).monospacedDigit()
        }
        .font(.app(max(9, 3 * u))).foregroundStyle(Color.fg2).lineLimit(1)
        .opacity(dim ? 0.7 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(sprint.name.isEmpty ? String(localized: "Sprint") : sprint.name), \(Self.hours(sprint.hoursLeft)) giờ còn lại, \(sprint.done) trên \(sprint.total) task xong"))
        .accessibilityIdentifier("focus.sprint")
    }

    /// Vietnamese decimal comma, no trailing ",0".
    nonisolated static func hours(_ h: Double) -> String {
        String(format: "%.1f", h).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: ".", with: ",")
    }
}
