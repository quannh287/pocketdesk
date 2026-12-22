import SwiftUI

extension View {
    /// `.snappy` when `value` changes, off under Reduce Motion. The host answers a command with a
    /// new snapshot, so the change is animated where it shows, not where the button is pressed.
    func moves<V: Equatable>(with value: V) -> some View { modifier(Moves(value: value)) }
}

private struct Moves<V: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let value: V

    func body(content: Content) -> some View { content.animation(still ? nil : .snappy, value: value) }
}
