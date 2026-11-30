import TROMECore
import SwiftUI

struct SielRowsView: View {
    let state: StationActivityAttributes.ContentState
    let page: LinesPage
    let line: LineTrains
    let isStale: Bool
    let place: LiveActivityPlace

    @ScaledMetric(relativeTo: .title3) private var cellWidth: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PanamStripsHeader(
                page: page, line: line, stationName: state.stationName, cellWidth: cellWidth, isStale: isStale
            )
            VStack(alignment: .leading, spacing: 3) {
                if line.directions.isEmpty {
                    NoTrainsText()
                }
                ForEach(line.directions, id: \.self) { direction in
                    SielPlate(line: line.line) {
                        rows(of: direction)
                    }
                    .speaksStaleTimes(isStale)
                }
            }
            .invalidatableContent()
            if isStale, place.showsStaleLine(of: state) {
                Text(staleTimesOf: state)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel(Text(spokenStaleTimesOf: state))
                    .invalidatableContent()
            }
            if place.showsSnoozeButtons {
                SnoozeButtons()
            }
        }
        .padding(for: place)
    }

    @ViewBuilder private func rows(of direction: LineDirection) -> some View {
        if direction.trains.isEmpty || isStale {
            SielRow(
                destination: direction.name,
                spokenState: spokenStateWithoutTrains(of: direction),
                boxWidth: boxWidth
            ) {
                if direction.trains.isEmpty && !direction.hasNoAnswer {
                    SielNoTrainBox(nextTrainIsOverAnHourAway: direction.nextTrainIsOverAnHourAway, isStale: isStale)
                }
            }
        } else {
            ForEach(Array(direction.trains.enumerated()), id: \.offset) { index, train in
                if index > 0 {
                    SielRule(boxWidth: boxWidth)
                }
                SielRow(destination: train.destination, spokenState: SielWait.spoken(train), boxWidth: boxWidth) {
                    SielWait(train: train, drawnAt: state.updatedAt)
                }
            }
        }
    }

    private func spokenStateWithoutTrains(of direction: LineDirection) -> Text? {
        guard direction.trains.isEmpty, !direction.hasNoAnswer else { return nil }
        if direction.nextTrainIsOverAnHourAway {
            return isStale ? nil : Text("In over 1 hour")
        }
        return Text("No trains")
    }

    private var boxWidth: CGFloat {
        cellWidth * 2 + PanamStrip.ruleWidth
    }
}
