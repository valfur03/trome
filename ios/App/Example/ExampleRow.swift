import TROMECore
import SwiftUI

struct ExampleRow: View {
    @Environment(StationLiveActivityModel.self) private var liveActivity
    @Environment(AutoLiveActivityModel.self) private var autoLiveActivity
    @State private var isStarting = false

    private var realTrainsStation: Station? {
        liveActivity.isShowing ? autoLiveActivity.shownStation : nil
    }

    var body: some View {
        NightCard {
            Button {
                guard !isStarting else { return }
                isStarting = true
                Task {
                    await autoLiveActivity.exampleTapped()
                    isStarting = false
                }
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: NightLook.Spacing.xxSmall) {
                        Text("See an example")
                            .font(NightLook.Fonts.rowTitle)
                            .foregroundStyle(isDisabled ? NightLook.secondaryText : NightLook.text)
                        if isDisabled {
                            Text("Real trains already showing")
                                .font(NightLook.Fonts.explanation)
                                .foregroundStyle(NightLook.secondaryText)
                                .accessibilityIdentifier("exampleExplanation")
                        }
                    }
                } icon: {
                    IconChip(systemImage: "eye.fill")
                        .opacity(isDisabled ? NightLook.disabledOpacity : 1)
                }
                .labelStyle(.rowTitle)
                .frame(maxWidth: .infinity, minHeight: NightLook.minimumTapHeight, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isDisabled)
            .accessibilityIdentifier("seeAnExample")
        }
    }

    private var isDisabled: Bool {
        realTrainsStation != nil
    }
}
