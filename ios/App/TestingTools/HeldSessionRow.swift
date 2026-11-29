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

    /// "On 29 Nov 18:42 · Off 29 Nov 18:50", the last of each.
    private var times: String? {
        let times = [("On", arm.lastOn), ("Off", arm.lastOff)].compactMap { name, date in
            date.map { "\(name) \($0.formatted(.dateTime.day().month(.abbreviated).hour().minute()))" }
        }
        return times.isEmpty ? nil : times.joined(separator: " · ")
    }
}
#endif
