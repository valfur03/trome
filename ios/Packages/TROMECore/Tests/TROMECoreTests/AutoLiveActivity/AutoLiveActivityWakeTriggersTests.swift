import Foundation
import Testing
@testable import TROMECore

/// The coarse moves and visits of iOS, as a walk build gets them: the app delivers them as `CoreLocationWakeTriggers`
/// does, with the background time that iOS still gives.
@MainActor
final class StubWakeTriggers: WakeTriggerWatcher {
    var onEvent: (@MainActor (WakeTriggerEvent, _ backgroundTimeRemaining: TimeInterval) -> Void)?
    var onStatus: (@MainActor (WakeTriggerStatus) -> Void)?
    var status = WakeTriggerStatus(hasAlways: true, coarseMoves: .asked, visits: .asked)
    private(set) var startCount = 0

    func start() {
        startCount += 1
        onStatus?(status)
    }

    func deliver(_ event: WakeTriggerEvent, backgroundTimeRemaining: TimeInterval = 29) {
        onEvent?(event, backgroundTimeRemaining)
    }
}

/// A walk build records each coarse move and visit that iOS gives, and decides nothing on it: no start, no
/// notification, no server call, no new plan of the areas. The region watch is the same with the triggers on or off.
extension AutoLiveActivityModelTests {
    private func coarseMove(at place: Coordinate) -> WakeTriggerEvent {
        WakeTriggerEvent(kind: .coarseMove, place: place, accuracyMeters: 65, date: Date())
    }

    private func visit(at place: Coordinate) -> WakeTriggerEvent {
        WakeTriggerEvent(
            kind: .visit(arrival: Date() - 600, departure: nil), place: place, accuracyMeters: 30, date: nil
        )
    }

    /// Lets any work that an event started run, with no wait on the clock.
    private func settle() async {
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

    @Test func writesEachCoarseMoveAndVisitAndDecidesNothingOnThem() async {
        let triggers = StubWakeTriggers()
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        let entriesBefore = wakeLog.entries.count
        let providerCalls = provider.callCount

        triggers.deliver(coarseMove(at: Places.fiftyMetersFromA))
        triggers.deliver(visit(at: Places.fiftyMetersFromA), backgroundTimeRemaining: .infinity)
        await settle()
        withExtendedLifetime(model) {}

        let lines = wakeLog.entries.prefix(wakeLog.entries.count - entriesBefore).reversed().map(\.text)
        #expect(lines.count == 2)
        #expect(lines.first?.hasPrefix("iOS: coarse move (phone 50 m from Station A, ±65 m), seen ") == true)
        #expect(lines.first?.contains("; fresh launch, ") == true)
        #expect(lines.first?.hasSuffix(", 29 s of background time left") == true)
        #expect(lines.last?.hasPrefix("iOS: visit (phone 50 m from Station A, ±30 m), arrived ") == true)
        #expect(lines.last?.contains("; app already running for ") == true)
        #expect(lines.last?.hasSuffix(", no background time limit") == true)
        #expect(watcher.watched.isEmpty, "no new plan of the areas")
        #expect(client.started.isEmpty && !client.isShowing, "no Live Activity")
        #expect(starter.asks.isEmpty, "no ask to the server")
        #expect(provider.callCount == providerCalls, "no call for trains")
        #expect(notifications.authorizationRequestCount == 0)
        #expect(!keeper.isKeeping)
    }

    /// The same walk, with the triggers off and on: a wake that plans the areas, then an entry at a station that the
    /// server starts, with coarse moves and visits around them. The plan, the decisions and the asks are the same.
    @Test func watchesTheAreasTheSameWithTheTriggersOnOrOff() async {
        let withoutTriggers = AutoLiveActivityModelTests()
        let withTriggers = AutoLiveActivityModelTests()

        let walkOff = await withoutTriggers.walkToStationA(with: nil)
        let walkOn = await withTriggers.walkToStationA(with: StubWakeTriggers())

        #expect(walkOff.lines.contains { $0.hasPrefix("Watching ") })
        #expect(walkOff.asks.count == 1)
        #expect(walkOn == walkOff)
        #expect(withTriggers.wakeLog.entries.filter { $0.text.hasPrefix("iOS: ") }.count == 4)
    }

    struct Walk: Equatable {
        let plans: [[WatchedRegion]]
        let lines: [String]
        let asks: [StubLiveActivityStarter.Ask]
        let started: Int
        let notificationQuestions: Int
    }

    private func walkToStationA(with triggers: StubWakeTriggers?) async -> Walk {
        let starter = StubLiveActivityStarter(answer: .started)
        let model = makeModel(silentStart: silentStart(starter), wakeTriggers: triggers)
        triggers?.deliver(coarseMove(at: Places.atB))
        await wake(model, at: Places.twoHundredMetersFromA)
        triggers?.deliver(visit(at: Places.fourHundredMetersFromA))
        triggers?.deliver(coarseMove(at: Places.fiftyMetersFromA))
        let fix = PositionFix(coordinate: Places.fiftyMetersFromA, accuracyMeters: 10, timestamp: clock.now)
        await model.handleRegionEvent(.entered(regionId: "arrival:a"), lastKnownFix: fix)
        await waitUntil { starter.asks.count == 1 && silentStartLines.contains { $0.contains("started") } }
        triggers?.deliver(visit(at: Places.fiftyMetersFromA))
        await settle()
        return Walk(
            plans: watcher.watched,
            lines: wakeLog.entries.filter { [.regions, .decision, .silentStart].contains($0.kind) }.map(\.text),
            asks: starter.asks,
            started: client.started.count,
            notificationQuestions: notifications.authorizationRequestCount
        )
    }
}
