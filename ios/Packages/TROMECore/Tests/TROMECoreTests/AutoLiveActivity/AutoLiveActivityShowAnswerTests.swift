import Foundation
import Testing
@testable import TROMECore

/// The wake log says what iOS answered when the app asked it to show a Live Activity, and in what state iOS holds it
/// a few seconds later: after a walk, "the app asked and iOS showed nothing" reads apart from "it showed".
extension AutoLiveActivityModelTests {
    private var decisionsOldestFirst: [String] {
        wakeLog.entries.reversed().filter { $0.kind == .decision }.map(\.text)
    }

    private var checkLines: [String] {
        wakeLog.entries.filter { $0.text.hasPrefix("Live Activity of ") }.map(\.text)
    }

    private func arriveWithTheAppOpen(_ model: AutoLiveActivityModel) async {
        await activate(model)
        gps.report(Places.fiftyMetersFromA)
        await waitUntil { decisionsOldestFirst.contains { $0.hasPrefix("iOS ") } }
    }

    /// The feed's own short timers would move the clock too: only the wait of the check fires.
    private func letTheCheckFire() {
        clock.holdTimers(of: BackgroundTrainsRefresh.launchDelay)
        clock.holdTimers(of: BackgroundTrainsRefresh.answerWaitInPlaceOfARedraw)
        clock.letTimersFire(upTo: 5)
    }

    /// AC1: a shown start, a refusal and an error each write their answer right after the decision.
    @Test(arguments: [
        (nil, "iOS shows the Live Activity: Station A"),
        (
            LiveActivityRequestError(isRefusal: true, reason: "denied"),
            "iOS refused the Live Activity: Station A (denied)"
        ),
        (
            LiveActivityRequestError(isRefusal: false, reason: "NSCocoaErrorDomain 4097"),
            "iOS failed to show the Live Activity: Station A (NSCocoaErrorDomain 4097)"
        ),
        (
            StationLiveActivityError.turnedOff as (any Error)?,
            "iOS not asked for the Live Activity: Station A (Live Activities are off in Settings)"
        )
    ] as [((any Error)?, String)])
    func writesTheAnswerOfIOSAfterTheDecision(error: (any Error)?, answer: String) async {
        client.startError = error
        let model = makeModel()

        await arriveWithTheAppOpen(model)

        let decision = "Asks iOS to show the Live Activity: Station A"
        #expect(Array(decisionsOldestFirst.prefix(2)) == [decision, answer])
    }

    /// AC1: a start that iOS refused never reads as a Live Activity on the screen.
    @Test func aRefusedStartHasNoLineThatReadsAsOnScreen() async {
        client.startError = LiveActivityRequestError(isRefusal: true, reason: "denied")
        let model = makeModel()

        await arriveWithTheAppOpen(model)

        #expect(!decisionsOldestFirst.contains { $0.contains("started") || $0.hasPrefix("iOS shows") })
    }

    /// AC2: a few seconds after a shown start, the state in which iOS holds the Live Activity.
    @Test(arguments: [
        (LiveActivityHeldState.active as LiveActivityHeldState?, "on screen (iOS: active)"),
        (.stale, "on screen, marked out of date (iOS: stale)"),
        (.pending, "not on screen yet (iOS: pending)"),
        (.ended, "ended, still on the lock screen (iOS: ended)"),
        (.dismissed, "not on screen (iOS: dismissed)"),
        (.unknown("someNewState"), "unknown (iOS: someNewState)"),
        (nil, "none in iOS")
    ])
    func writesTheStateOfTheLiveActivityAFewSecondsAfterAShownStart(held: LiveActivityHeldState?, state: String) async {
        client.stateOfTheNextStart = held
        letTheCheckFire()
        let model = makeModel()

        await arriveWithTheAppOpen(model)

        await waitUntil { !checkLines.isEmpty }
        #expect(checkLines == ["Live Activity of Station A, 5 s after the start: \(state)"])
    }

    /// AC2: a Live Activity not on screen says when Live Activities are off in Settings; one on screen does not.
    @Test(arguments: [
        (LiveActivityHeldState.dismissed, "not on screen (iOS: dismissed), Live Activities are off in Settings"),
        (.active, "on screen (iOS: active)")
    ])
    func aStartNotOnScreenSaysThatLiveActivitiesAreOff(held: LiveActivityHeldState, state: String) {
        let check = LiveActivityShowCheck(station: Places.stationA, start: .app(activityID: "a"), askedAt: clock.now)

        let line = check.line(held: ["a": held], activitiesAreEnabled: false, now: clock.now + 5)

        #expect(line == "Live Activity of Station A, 5 s after the start: \(state)")
    }

    /// AC2, for the silent start: the server said that Apple took the start; the state of the Live Activity that
    /// the push brought, or none.
    @Test(arguments: [true, false])
    func writesTheStateOfThePushedLiveActivityAFewSecondsAfterTheServersStart(pushLanded: Bool) async {
        let starter = StubLiveActivityStarter(answer: nil)
        let model = makeModel(silentStart: silentStart(starter))
        letTheCheckFire()

        let wake = Task { await wake(model, at: Places.fiftyMetersFromA) }
        await waitUntil { starter.asks.count == 1 }
        if pushLanded {
            client.held["pushed"] = .active
            pushLands(at: Places.stationA)
        }
        starter.answer(with: .started)
        await wake.value

        await waitUntil { !checkLines.isEmpty }
        let state = pushLanded ? "on screen (iOS: active)" : "none in iOS"
        #expect(checkLines == ["Live Activity of Station A, 5 s after the server's start: \(state)"])
        #expect(wakeLog.entries.first { $0.text.hasPrefix("Live Activity of ") }?.kind == .silentStart)
    }

    /// AC3, the promise of `ios/guide/testing-tools.md`: "The text holds the lines and Phone now, with distances to
    /// stations and never a position." Each request writes two lines at most, with a reason cut to a short length,
    /// and no coordinate or key.
    @Test func eachRequestWritesTwoShortLinesAtMostWithNoPositionAndNoKey() async {
        letTheCheckFire()
        let model = makeModel()
        await arriveWithTheAppOpen(model)
        await waitUntil { !checkLines.isEmpty }
        await model.stopByHand()
        client.startError = LiveActivityRequestError(isRefusal: false, reason: String(repeating: "error ", count: 100))
        await model.startByHand(Places.stationA)

        let lines = wakeLog.entries.map(\.text).filter {
            $0.hasPrefix("iOS shows") || $0.hasPrefix("iOS refused") || $0.hasPrefix("iOS failed")
                || $0.hasPrefix("iOS not asked") || $0.hasPrefix("Live Activity of ")
        }
        #expect(lines.count == 3, "two lines for the shown start, one for the failed one: \(lines)")
        #expect(lines.allSatisfy { $0.count <= 120 }, "\(lines)")
        let report = wakeLog.report(phone: [])
        #expect(report.firstMatch(of: /\d+[.,]\d{3,}/) == nil, "a coordinate in the shared record: \(report)")
        for line in lines {
            #expect(line.firstMatch(of: /[A-Za-z0-9]{24,}/) == nil, "a key-like token: \(line)")
        }
    }

    /// AC1: "See an example" asks iOS too, and its answer says that it is the example.
    @Test func theExampleWritesTheAnswerOfIOS() async throws {
        _ = try await showingTheExample()

        #expect(wakeLog.entries.contains { $0.text == "iOS shows the Live Activity: Châtelet, example" })
    }
}
