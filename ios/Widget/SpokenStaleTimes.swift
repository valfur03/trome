import SwiftUI

extension EnvironmentValues {
    /// What a strip of a stale page says to VoiceOver after its name, where no line under the trains says it: set by
    /// the expanded island only.
    @Entry var spokenStaleTimes: Text?
}

extension View {
    func speaksStaleTimes(_ isStale: Bool) -> some View {
        modifier(SpokenStaleTimes(isStale: isStale))
    }
}

private struct SpokenStaleTimes: ViewModifier {
    let isStale: Bool

    @Environment(\.spokenStaleTimes) private var spokenStaleTimes

    func body(content: Content) -> some View {
        if isStale, let spokenStaleTimes {
            content
                .accessibilityElement(children: .combine)
                .accessibilityValue(spokenStaleTimes)
        } else {
            content
        }
    }
}
