import SwiftUI

struct PositionWaitIcon: View {
    let systemImage: String
    let isWaiting: Bool

    var body: some View {
        Image(systemName: systemImage)
            .opacity(isWaiting ? 0 : 1) // Not a look: hidden while the spinner takes its place.
            .overlay {
                if isWaiting {
                    ProgressView()
                        .tint(NightLook.progress)
                        .accessibilityLabel(Text("Looking for your position"))
                }
            }
    }
}
