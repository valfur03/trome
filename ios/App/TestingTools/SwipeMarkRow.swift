#if WAKE_LOG
import SwiftUI
import TROMECore

/// One tap, just before a swipe of a test, so that the next launch says "swipe marked at" its time
/// (`WakeLog.markSwipe`). The app decides nothing on it.
/// Its texts are verbatim, as every text of the Wake log: a Release build must add nothing to the String Catalogs.
struct SwipeMarkRow: View {
    @Environment(WakeLog.self) private var wakeLog: WakeLog?

    var body: some View {
        Button {
            wakeLog?.markSwipe()
        } label: {
            Label {
                Text(verbatim: "Mark a swipe")
                if let marked = wakeLog?.swipeMarkedAt {
                    Text(verbatim: "Marked \(marked.formatted(date: .omitted, time: .shortened))")
                }
            } icon: {
                Image(systemName: "hand.draw")
            }
        }
        .accessibilityIdentifier("swipeMark")
    }
}
#endif
