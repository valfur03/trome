import Foundation
import Testing
@testable import TROMECore

/// The coarse moves and visits of iOS, as the app gets them: the app delivers them as `CoreLocationWakeTriggers`
/// does, with the background time that iOS still gives.
@MainActor
final class StubWakeTriggers: WakeTriggerWatcher {
    var onEvent: (@MainActor (WakeTriggerEvent, _ backgroundTimeRemaining: TimeInterval) -> Task<Void, Never>?)?
    var onStatus: (@MainActor (WakeTriggerStatus) -> Void)?
    var status = WakeTriggerStatus(hasAlways: true, coarseMoves: .asked, visits: .asked)
    private(set) var startCount = 0

    func start() {
        startCount += 1
        onStatus?(status)
    }

    /// The decision on the event, which `CoreLocationWakeTriggers` waits for before it gives back the background time.
    @discardableResult
    func deliver(_ event: WakeTriggerEvent, backgroundTimeRemaining: TimeInterval = 29) -> Task<Void, Never>? {
        onEvent?(event, backgroundTimeRemaining)
    }
}

/// A point due north of a station, at a whole number of meters as the Wake log writes it.
func north(of station: Station, meters: Double) -> Coordinate {
    let degrees = (meters + 0.5) / 6_371_000 * 180 / .pi
    return Coordinate(station.coordinate.latitude + degrees, station.coordinate.longitude)
}

/// A wake by a coarse move or a visit starts the Live Activity where the rider is, by the road of a station area:
/// the same ask to the server, once per arrival, and the same end at 250 m.
extension AutoLiveActivityModelTests {
    func coarseMove(_ meters: Double, accuracy: Double, secondsOld: TimeInterval = 0) -> WakeTriggerEvent {
        WakeTriggerEvent(
            kind: .coarseMove,
            place: north(of: Places.stationA, meters: meters),
            accuracyMeters: accuracy,
            date: clock.now - secondsOld
        )
    }

    func visit(_ meters: Double, accuracy: Double, arrivedSecondsAgo: TimeInterval) -> WakeTriggerEvent {
        WakeTriggerEvent(
            kind: .visit(arrival: clock.now - arrivedSecondsAgo, departure: nil),
            place: north(of: Places.stationA, meters: meters),
            accuracyMeters: accuracy,
            date: nil
        )
    }

    /// Delivers the event, and waits for the decision that it gives back, as the app holds its background time until
    /// then: each test sees that the decision, its position and its ask to the server, end before it does.
    func wake(_ model: AutoLiveActivityModel, by triggers: StubWakeTriggers, _ event: WakeTriggerEvent) async {
        await triggers.deliver(event)?.value
        withExtendedLifetime(model) {}
    }

    /// A position of the stream at `coordinate`, precise and new.
    func preciseFix(_ coordinate: Coordinate) -> PositionFix {
        PositionFix(coordinate: coordinate, accuracyMeters: 10, timestamp: clock.now)
    }

    func trustedFix(_ meters: Double) -> PositionFix {
        PositionFix(coordinate: north(of: Places.stationA, meters: meters), accuracyMeters: 15, timestamp: clock.now)
    }

    var wakeDecisionLines: [String] {
        wakeLog.entries.reversed().filter { $0.kind == .decision }.map(\.text)
    }

    /// Lets any work that an event started run, with no wait on the clock.
    func settle() async {
        for _ in 0..<50 {
            await Task.yield()
        }
    }

    @Test func writesWhichTriggersAreOnWhenTheAppStarts() {
        let triggers = StubWakeTriggers()
        triggers.status = WakeTriggerStatus(hasAlways: true, coarseMoves: .offInTheCode, visits: .asked)

        _ = makeModel(wakeTriggers: triggers)

        #expect(triggers.startCount == 1)
        #expect(wakeLog.entries.filter { $0.text.hasPrefix("Wake triggers") }.map(\.text)
            == ["Wake triggers on: regions, visits; off in the code: coarse moves"])
    }

    @Test func writesEachCoarseMoveAndVisitWithItsProcessAndBackgroundTime() async {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)
        let entriesBefore = wakeLog.entries.count

        triggers.deliver(coarseMove(3_000, accuracy: 65))
        triggers.deliver(visit(3_000, accuracy: 30, arrivedSecondsAgo: 600), backgroundTimeRemaining: .infinity)
        await model.wakeTask?.value

        let lines = wakeLog.entries.prefix(wakeLog.entries.count - entriesBefore).reversed()
            .filter { $0.kind == .system }.map(\.text)
        #expect(lines.count == 2)
        // The test clock is in 1970, which the line takes for no time from iOS.
        #expect(lines.first?.hasPrefix("iOS: coarse move (phone 3000 m from Station A, ±65 m), ") == true)
        #expect(lines.first?.contains(" s after the launch, ") == true)
        #expect(lines.first?.hasSuffix(", 29 s of background time left") == true)
        #expect(lines.last?.hasPrefix("iOS: visit (phone 3000 m from Station A, ±30 m), arrived ") == true)
        #expect(lines.last?.contains("; fresh launch, ") == true)
        #expect(lines.last?.hasSuffix(", no background time limit") == true)
    }

    // MARK: Criterion 1: a trusted position within 150 m starts by the road of a station area

    @Test func aCoarseMoveAtAStationAsksTheServerWithThisLaunchsTokenAndNamesItsTrigger() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)

        await wake(model, by: triggers, coarseMove(126, accuracy: 28))

        #expect(starter.asks == [.init(stationId: "a", startToken: StubStartTokens.token)])
        #expect(wakeDecisionLines.contains("Arrived in the background: Station A (position: a coarse move)"))
        #expect(silentStartLines.contains("Asks with this launch's start token"))
        #expect(gps.currentFixRequestCount == 0, "a fresh position needs no new one")
        #expect(watcher.watched.last?.contains { $0.id == "stop:a" } == true, "its stop area ends it at 250 m")
    }

    @Test func theLiveActivityOfAWakeEndsAt250MetersAsOneOfAStationArea() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        await wake(model, by: triggers, coarseMove(126, accuracy: 28))
        pushLands(at: Places.stationA)
        #expect(model.shownStation == Places.stationA)

        await wake(model, by: triggers, coarseMove(400, accuracy: 20))

        #expect(client.endCount == 1)
        #expect(model.shownStation == nil)
        #expect(model.pausedStation == nil)
        #expect(starter.asks.count == 1)
    }

    // MARK: Criterion 2: a rough position starts nothing; a late one decides on the position now

    @Test(arguments: [1_000.0, 1_414, 2_409, 3_502])
    func aRoughPositionStartsNothingAndSaysWhyInOneLine(accuracy: Double) async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)

        await wake(model, by: triggers, coarseMove(42, accuracy: accuracy))

        #expect(starter.asks.isEmpty)
        #expect(gps.currentFixRequestCount == 0)
        #expect(wakeDecisionLines == ["No decision on a coarse move: position ±\(Int(accuracy)) m (needs ±100 m)"])
    }

    @Test func aLateCoarseMoveAtAStationDecidesOnWhereThePhoneIsNow() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        gps.currentFixCoordinate = Places.fourHundredMetersFromA

        await wake(model, by: triggers, coarseMove(60, accuracy: 20, secondsOld: 240))
        await settle()

        #expect(starter.asks.isEmpty, "the phone has left the station since")
        #expect(gps.currentFixRequestCount == 1)
        #expect(wakeDecisionLines.first
            == "A coarse move 60 m from Station A, 240 s old: asks iOS where the phone is now")
    }

    @Test func aLatePositionFarFromEveryStationAsksForNoNewOne() async {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)

        await wake(model, by: triggers, visit(696, accuracy: 57, arrivedSecondsAgo: 240))

        #expect(gps.currentFixRequestCount == 0)
        #expect(wakeDecisionLines == [
            "No decision on a visit: given late, 696 m from Station A (needs 250 m to ask where the phone is now)"
        ])
    }

    @Test func aLateVisitAsksForNoPositionWhileTheAutomaticStartIsOff() async {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)
        automaticMode.snooze(for: .oneHour)

        await wake(model, by: triggers, visit(12, accuracy: 6, arrivedSecondsAgo: 240))

        #expect(gps.currentFixRequestCount == 0)
        #expect(wakeDecisionLines == ["No decision on a visit: automatic start is off"])
    }

    @Test func aWakeDecidesNothingWithAFakePosition() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        locationService.use(.fake(Places.stationB.fakePosition))
        let linesBefore = wakeDecisionLines

        await wake(model, by: triggers, coarseMove(50, accuracy: 10))

        #expect(starter.asks.isEmpty)
        #expect(wakeDecisionLines == linesBefore)
    }

    // MARK: Criterion 3: one card and one ask, whichever comes first

    @Test func aWakeThenAStationAreaForTheSameArrivalAskOnce() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)

        await wake(model, by: triggers, coarseMove(134, accuracy: 15))
        #expect(starter.asks.count == 1, "the wake asks")
        await model.handleRegionEvent(.entered(regionId: "arrival:a"), lastKnownFix: trustedFix(134))
        await settle()

        #expect(starter.asks.count == 1)
        #expect(wakeDecisionLines.last
            == "No start at Station A: same arrival as before, until you leave its 250 m area")
    }

    @Test func aStationAreaThenAWakeForTheSameArrivalAskOnce() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        gps.currentFixCoordinate = north(of: Places.stationA, meters: 20)

        await model.handleRegionEvent(.entered(regionId: "arrival:a"), lastKnownFix: trustedFix(134))
        await wake(model, by: triggers, coarseMove(120, accuracy: 15))
        await wake(model, by: triggers, visit(20, accuracy: 10, arrivedSecondsAgo: 240))
        await settle()

        #expect(starter.asks.count == 1)
        #expect(wakeDecisionLines.contains {
            $0.hasPrefix("No start at Station A: same arrival as before") && $0.hasSuffix("(position: a coarse move)")
        })
    }

    @Test func aWakeDuringTheAskOfAStationAreaAsksNoSecondTime() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: nil)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)

        let fix = trustedFix(100)
        let entry = Task { await model.handleRegionEvent(.entered(regionId: "arrival:a"), lastKnownFix: fix) }
        await waitUntil { starter.asks.count == 1 }
        await wake(model, by: triggers, coarseMove(90, accuracy: 15))
        starter.answer(with: .started)
        await entry.value

        #expect(starter.asks.count == 1)
        #expect(wakeDecisionLines.contains(
            "No start at Station A: same arrival as before, until you leave its 250 m area (position: a coarse move)"
        ))
    }
}
