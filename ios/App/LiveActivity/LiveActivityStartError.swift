import TROMECore
import SwiftUI
import UIKit

struct LiveActivityStartError: View {
    /// On the blue plate, an orange triangle has almost the luminance of the plate (about 1.2:1), so there the triangle
    /// is white with an orange mark. In the system list of the testing tools, it stays orange with a white mark.
    var isOnPlate = false

    @Environment(AutoLiveActivityModel.self) private var autoLiveActivity
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let error = autoLiveActivity.liveActivityProblem {
            Label {
                Text(message(for: error))
                    .font(NightLook.Fonts.label)
                    .accessibilityIdentifier("liveActivityError")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(
                        isOnPlate ? NightLook.problem : NightLook.textOnFill,
                        isOnPlate ? NightLook.textOnFill : NightLook.problem
                    )
                    .accessibilityHidden(true)
            }
            if error == .turnedOff {
                Button("Open Settings") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    openURL(url)
                }
                .buttonStyle(.problem)
                .accessibilityIdentifier("liveActivitySettingsButton")
            }
        }
    }

    private func message(for error: StationLiveActivityError) -> LocalizedStringKey {
        switch error {
        case .turnedOff:
            "Live Activities are off"
        case .failed:
            "The lock screen display could not start."
        }
    }
}
