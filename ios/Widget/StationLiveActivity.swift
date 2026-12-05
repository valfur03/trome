import ActivityKit
import TROMECore
import SwiftUI
import WidgetKit

struct StationLiveActivity: Widget {
    /// The system clips the compact leading region with the round end of the island, which cuts the corners of a
    /// square RER badge but not a metro circle. This inset keeps the square whole: the island grows by twice the inset.
    private static let rerIslandInset: CGFloat = 3

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: StationActivityAttributes.self) { context in
            LockScreenView(state: context.drawnState, isStale: context.looksStale)
                .activityBackgroundTint(.black)
                .environment(\.colorScheme, .dark)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedIslandBottomRegion(state: context.drawnState, isStale: context.looksStale)
                }
            } compactLeading: {
                if let line = context.island.line {
                    LineBadge(line: line, surface: .compactIsland)
                        .padding(.leading, line.mode == .rer ? Self.rerIslandInset : 0)
                }
            } compactTrailing: {
                CompactIslandWait(island: context.island, drawnAt: context.drawnState.updatedAt)
            } minimal: {
                MinimalIslandWait(island: context.island, drawnAt: context.drawnState.updatedAt)
            }
        }
    }
}

/// Where a page is drawn. The expanded island draws the page of the lock screen, less what it has no room for.
enum LiveActivityPlace {
    case lockScreen
    case expandedIsland

    /// The snooze stays on the lock screen and in the app: a rider looks at the island at every unlock, and
    /// snoozes rarely, so its row would cost the room of the trains on every glance.
    var showsSnoozeButtons: Bool { self == .lockScreen }

    /// The text sizes that a page draws at: an accessibility size draws as XXXL. iOS does not hold this limit on every
    /// iPhone (the text of the iOS 27 Simulator kept growing), and a larger text cut the station names on the lock
    /// screen and the trains of the expanded island, which stops growing. Where iOS holds it, this changes nothing.
    static let textSizes = ...DynamicTypeSize.xxxLarge

    /// Under the trains, the island has no room for the line that says why the times are hidden: its strips say
    /// it to VoiceOver instead (`spokenStaleTimes`), and the island is never taller than with times.
    func showsStaleLine(of state: StationActivityAttributes.ContentState) -> Bool {
        self == .lockScreen || state.trains.linesPage == nil
    }
}

extension View {
    /// The lock screen card has its own margins; iOS keeps its own around the expanded island.
    @ViewBuilder func padding(for place: LiveActivityPlace) -> some View {
        switch place {
        case .lockScreen:
            padding(.horizontal)
                .padding(.vertical, 10)
        case .expandedIsland:
            self
        }
    }
}

struct LockScreenView: View {
    let state: StationActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        LiveActivityPage(state: state, isStale: isStale, place: .lockScreen)
            .dynamicTypeSize(LiveActivityPlace.textSizes)
    }
}

/// The whole expanded island: the leading, trailing and center regions stay empty, so that the header has its own
/// row under the camera, at the size of the lock screen.
struct ExpandedIslandBottomRegion: View {
    let state: StationActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        LiveActivityPage(state: state, isStale: isStale, place: .expandedIsland)
            .environment(\.spokenStaleTimes, Text(spokenStaleTimesInTheIslandOf: state))
            .dynamicTypeSize(LiveActivityPlace.textSizes)
    }
}

private struct LiveActivityPage: View {
    let state: StationActivityAttributes.ContentState
    let isStale: Bool
    let place: LiveActivityPlace

    var body: some View {
        if let page = state.trains.linesPage, let line = page.panamStripsLine {
            PanamStripsView(state: state, page: page, line: line, isStale: isStale, place: place)
        } else if state.trains.linesPage?.sielRowsLine != nil {
            if place == .expandedIsland {
                // Two RER directions of two trains are taller than the room of the island: each keeps its next train.
                FirstThatFitsTheIsland {
                    SielRowsPage(state: state, isStale: isStale, place: place)
                    SielRowsPage(state: state.keepingOnlyTheNextTrains, isStale: isStale, place: place)
                }
            } else {
                SielRowsPage(state: state, isStale: isStale, place: place)
            }
        } else if place == .expandedIsland {
            FirstThatFitsTheIsland {
                RowsPage(state: state, isStale: isStale, place: place)
                RowsPage(state: state.keepingOnlyTheNextTrains, isStale: isStale, place: place)
                RowsPage(state: state.keepingOnlyTheNextTrains, isStale: isStale, place: place, isCompact: true)
            }
        } else {
            RowsPage(state: state, isStale: isStale, place: place)
        }
    }
}

private struct SielRowsPage: View {
    let state: StationActivityAttributes.ContentState
    let isStale: Bool
    let place: LiveActivityPlace

    var body: some View {
        if let page = state.trains.linesPage, let line = page.sielRowsLine {
            SielRowsView(state: state, page: page, line: line, isStale: isStale, place: place)
        }
    }
}

/// The look of a page that is neither PANAM strips nor SIEL rows: a metro direction whose trains go to different
/// places, a third direction, or no trains to show.
private struct RowsPage: View {
    let state: StationActivityAttributes.ContentState
    let isStale: Bool
    let place: LiveActivityPlace
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 2 : 6) {
            HStack(alignment: .center) {
                if let page = state.multiLinePage {
                    StationAndLinesHeader(stationName: state.stationName, page: page, isCompact: isCompact)
                } else if let line = state.leadingLine {
                    LineBadge(line: line, surface: .header)
                    Text(state.stationName)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                } else {
                    Image(systemName: "tram.fill")
                        .font(.headline)
                        .accessibilityHidden(true)
                    Text(state.stationName)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                }
            }
            .zIndex(1)
            TrainsSummary(
                state: state,
                isStale: isStale,
                showsStaleLine: place.showsStaleLine(of: state),
                isCompact: isCompact
            )
            if place.showsSnoozeButtons {
                SnoozeButtons()
            }
        }
        .padding(for: place)
    }
}

private struct StationAndLinesHeader: View {
    let stationName: String
    let page: LinesPage
    var isCompact = false

    var body: some View {
        LinesPagerButton(page: page, pageName: pageName) {
            HStack(alignment: .center) {
                Text(stationName)
                    .font(isCompact ? .subheadline.bold() : .headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if page.hasOtherLines {
                    OtherLinesControl(count: page.otherLineCount)
                }
            }
        }
    }

    private var pageName: Text {
        Text(verbatim: (page.lines.map(\.line.localizedName) + [stationName]).joined(separator: ", "))
    }
}

private struct TrainsSummary: View {
    let state: StationActivityAttributes.ContentState
    let isStale: Bool
    let showsStaleLine: Bool
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 2 : 4) {
            switch state.trains {
            case .loading:
                if !isStale {
                    Text("Loading…")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Loading the next trains…"))
                }
            case .noData where state.appNeedsUpdate:
                Text.updateTheApp
                    .font(.subheadline.bold())
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(Text.spokenUpdateTheApp)
            case .noData:
                Text.timesUnavailable
                    .font(.subheadline.bold())
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel(Text.spokenTimesUnavailable)
            case .lines(let page) where page.showsSeveralLines:
                ForEach(page.lines, id: \.self) { line in
                    LineTrainsView(line: line, isStale: isStale, isCompact: isCompact)
                }
            case .lines(let page):
                ForEach(page.lines, id: \.self) { line in
                    if line.hasNoTrain {
                        NoTrainsText(isCompact: isCompact)
                    } else {
                        ForEach(line.directions, id: \.self) { direction in
                            LineDirectionRow(
                                direction: direction,
                                line: line.line,
                                isStale: isStale,
                                isCompact: isCompact
                            )
                            .speaksStaleTimes(isStale)
                        }
                    }
                }
            }
            if isStale, showsStaleLine, !saysTimesAreUnavailable {
                Text(staleTimesOf: state)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text(spokenStaleTimesOf: state))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .invalidatableContent()
    }

    private var saysTimesAreUnavailable: Bool {
        state.trains == .noData && (state.serverIsOut || state.appNeedsUpdate)
    }
}

private struct LineTrainsView: View {
    let line: LineTrains
    let isStale: Bool
    var isCompact = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            LineBadge(line: line.line, surface: .lineRow)
            VStack(alignment: .leading, spacing: 0) {
                if let stationName = line.stationName {
                    ServingStationName(name: stationName)
                }
                if line.hasNoTrain {
                    NoTrainsText(isCompact: isCompact)
                } else {
                    ForEach(line.directions, id: \.self) { direction in
                        LineDirectionRow(direction: direction, line: line.line, isStale: isStale, isCompact: isCompact)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .speaksStaleTimes(isStale)
    }
}

private struct LineDirectionRow: View {
    let direction: LineDirection
    let line: TransitLine
    let isStale: Bool
    var isCompact = false

    var body: some View {
        switch line.mode {
        case .metro:
            PanamDirectionRows(direction: direction, line: line, isStale: isStale, isCompact: isCompact)
        case .rer:
            RERDirectionRow(direction: direction, isStale: isStale, isCompact: isCompact)
        }
    }
}

private extension ActivityViewContext<StationActivityAttributes> {
    /// The content on the page that the rider tapped to, which a push of the server, sent to every rider of the
    /// station with the first page shown, carries but does not show.
    var drawnState: StationActivityAttributes.ContentState {
        state.showingThePage(chosenBy: LinesPageChoiceStore.ofThisApp()?.load(), activityID: activityID)
    }

    var looksStale: Bool {
        state.isStale(systemSaysStale: isStale)
    }

    var island: DynamicIslandWait {
        drawnState.dynamicIslandWait(isStale: looksStale)
    }
}

private extension StationActivityAttributes.ContentState {
    var leadingLine: TransitLine? {
        guard let page = trains.linesPage else { return nil }
        return page.soonestTrain?.line ?? page.allLines.first
    }

    var multiLinePage: LinesPage? {
        trains.linesPage.flatMap { $0.showsSeveralLines ? $0 : nil }
    }
}
