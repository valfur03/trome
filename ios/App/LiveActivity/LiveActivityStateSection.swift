import TROMECore
import SwiftUI

struct LiveActivityStateSection: View {
    @Environment(StationLiveActivityModel.self) private var liveActivity
    @Environment(AutoLiveActivityModel.self) private var autoLiveActivity

    var body: some View {
        NightPlate(isProblem: autoLiveActivity.liveActivityProblem != nil) {
            if liveActivity.isShowing, let station = autoLiveActivity.shownStation {
                ShownStationHeader(lines: station.lines)
                Text("On the lock screen: \(station.name)")
                    .font(NightLook.Fonts.plateTitle)
                    .accessibilityIdentifier("liveActivityStationName")
            } else if liveActivity.isShowing, autoLiveActivity.showsExample,
                      let station = autoLiveActivity.exampleStation {
                ShownStationHeader(lines: station.lines)
                Text("On the lock screen: \(station.name) (example)")
                    .font(NightLook.Fonts.plateTitle)
                    .accessibilityIdentifier("liveActivityStationName")
            } else {
                Label {
                    Text("Nothing on the lock screen")
                        .font(NightLook.Fonts.rowTitle)
                        .foregroundStyle(NightLook.plateSecondaryText)
                        .accessibilityIdentifier("liveActivityNothingShown")
                } icon: {
                    Image(systemName: "lock.iphone")
                        .font(NightLook.Fonts.plateIcon)
                }
            }
            LiveActivityStartError(isOnPlate: true)
        }
    }
}

private struct ShownStationHeader: View {
    let lines: [TransitLine]

    var body: some View {
        HStack(alignment: .top, spacing: NightLook.Spacing.medium) {
            StationLineBadges(lines: lines)
            Spacer(minLength: 0)
            Circle()
                .fill(NightLook.showingDot)
                .frame(width: NightLook.showingDotSize, height: NightLook.showingDotSize)
                .padding(.top, NightLook.Spacing.small)
                .accessibilityHidden(true)
        }
    }
}
