#if WAKE_LOG
import SwiftUI
import TROMECore

/// The test switch of a walk build that holds a location session with no position asked (`HeldSessionArm`), in the
/// Wake log, with when it was last turned on and off. Off by default and after each install or update.
/// Its texts are verbatim, as every text of the Wake log: a Release build must add nothing to the String Catalogs.
struct HeldSessionRow: View {
    @Environment(HeldSessionArm.self) private var arm

    var body: some View {
        Toggle(isOn: Binding(get: { arm.isOn }, set: { arm.turn(on: $0) })) {
            Label {
                Text(verbatim: "Held session")
                if let times {
                    Text(verbatim: times)
                }
            } icon: {
                Image(systemName: "location")
            }
        }
        .accessibilityIdentifier("heldSession")
    }

    /// "On 18:42 · Off 18:50", the last of each, with its day when it is not today, on one line.
    private var times: String? {
        let times = [("On", arm.lastOn), ("Off", arm.lastOff)].compactMap { name, date in
            date.map { "\(name) \(Self.time($0))" }
        }
        return times.isEmpty ? nil : times.joined(separator: " · ")
    }

    private static func time(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}
#endif
