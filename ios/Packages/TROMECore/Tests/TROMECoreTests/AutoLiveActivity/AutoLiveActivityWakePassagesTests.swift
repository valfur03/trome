import Foundation
import Testing
@testable import TROMECore

/// A passage near a station, as the Wake log of a walk gave it.
struct WakePassage: Sendable, CustomTestStringConvertible {
    enum Trigger: Sendable {
        case coarseMove
        /// A visit that iOS gave this many seconds after the arrival, the phone still there.
        case visit(givenAfter: TimeInterval)
    }

    let trigger: Trigger
    let meters: Double
    let accuracy: Double
    let starts: Bool
    /// The decision line that says why.
    let line: String

    var testDescription: String {
        "\(Int(meters)) m, ±\(Int(accuracy)) m: \(starts ? "starts" : "no start")"
    }
}

/// The five passages near a station of a week of walks, where iOS woke the app by a coarse move or a visit and no
/// station area reported the arrival: each with its trigger, its distance, its accuracy and how late iOS gave it, as
/// the Wake log wrote it. The stations are the test ones, as the real ones would tell where a rider lives.
extension AutoLiveActivityModelTests {
    nonisolated static let passages: [WakePassage] = [
        // 210 m away, given at once: outside the 150 m, so no start; the next passage starts.
        WakePassage(
            trigger: .coarseMove, meters: 210, accuracy: 29, starts: false,
            line: "No station within 150 m: nearest is Station A, 210 m (position: a coarse move)"
        ),
        // A visit 12 m away, given 4 min after the arrival: the app reads where the phone is now, still there.
        WakePassage(
            trigger: .visit(givenAfter: 240), meters: 12, accuracy: 6, starts: true,
            line: "A visit 12 m from Station A, given late: asks iOS where the phone is now"
        ),
        // The app launched by a coarse move already 126 m inside the area: no crossing for a region to report.
        WakePassage(
            trigger: .coarseMove, meters: 126, accuracy: 28, starts: true,
            line: "Arrived in the background: Station A (position: a coarse move)"
        ),
        // 123 m away, given at once, with no region event in the next 7 minutes.
        WakePassage(
            trigger: .coarseMove, meters: 123, accuracy: 16, starts: true,
            line: "Arrived in the background: Station A (position: a coarse move)"
        ),
        // 169 m away, ±60 m: precise enough, but outside the 150 m.
        WakePassage(
            trigger: .coarseMove, meters: 169, accuracy: 60, starts: false,
            line: "No station within 150 m: nearest is Station A, 169 m (position: a coarse move)"
        )
    ]

    @Test(arguments: passages)
    func replaysAPassageOfTheWalks(_ passage: WakePassage) async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        let event: WakeTriggerEvent
        switch passage.trigger {
        case .coarseMove:
            event = coarseMove(passage.meters, accuracy: passage.accuracy)
        case .visit(let givenAfter):
            gps.currentFixCoordinate = north(of: Places.stationA, meters: passage.meters)
            event = visit(passage.meters, accuracy: passage.accuracy, arrivedSecondsAgo: givenAfter)
        }

        await wake(model, by: triggers, event)
        if passage.starts {
            await waitUntil { starter.asks.count == 1 }
        }
        await settle()

        #expect(starter.asks.count == (passage.starts ? 1 : 0))
        #expect(wakeDecisionLines.contains(passage.line))
    }

    /// The visit of the second passage, had the phone left the station when iOS gave it: no start.
    @Test func aLateVisitWhereThePhoneNoLongerIsStartsNothing() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        gps.currentFixCoordinate = Places.fourHundredMetersFromA

        await wake(model, by: triggers, visit(12, accuracy: 6, arrivedSecondsAgo: 240))
        await settle()

        #expect(starter.asks.isEmpty)
        #expect(gps.currentFixRequestCount == 1)
    }
}
