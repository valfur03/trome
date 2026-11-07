import Foundation
import Testing
@testable import TROMECore

/// The launch line of a walk names the trigger that iOS launched the app for, a region, a coarse move or a visit, and
/// only the first event of a fresh launch reads as that launch, whichever service gave the events.
@MainActor
@Suite(.bounded)
struct WakeLogWakeProcessTests {
    let clock = TestClock()

    private func launch() -> WakeLog {
        let log = WakeLog(storage: InMemoryKeyValueStore(), now: { [clock] in clock.now })
        log.recordLaunch(
            AppBuild(infoDictionary: ["CFBundleVersion": "6", AppBuild.commitKey: "1e2e704"]),
            iOSVersion: "26.1",
            phone: []
        )
        return log
    }

    private func launchLines(_ log: WakeLog) -> [String] {
        log.entries.filter { $0.kind == .launch }.map(\.text)
    }

    @Test(arguments: WakeTrigger.allCases)
    func namesTheTriggerOfAFreshLaunchInTheLaunchLine(trigger: WakeTrigger) {
        let log = launch()
        clock.advance(by: 1)

        #expect(log.processLine(for: trigger) == "fresh launch, 1 s ago")
        clock.advance(by: 4)
        log.recordOpenWindowEnd()

        #expect(launchLines(log).first
            == "iOS ran the app for \(trigger.name): no screen of the app came to the front in its first 5 s")
    }

    @Test func countsTheEventsOfEveryTriggerAsOneProcess() {
        let log = launch()
        clock.advance(by: 1)
        _ = log.processLine(for: .coarseMove)
        clock.advance(by: 2)

        #expect(log.processLine(for: .region) == "app already running for 3 s")
        #expect(log.processLine(for: .visit) == "app already running for 3 s")
        clock.advance(by: 2)
        log.recordOpenWindowEnd()
        #expect(launchLines(log).first?.hasPrefix("iOS ran the app for a coarse move: ") == true)
    }

    @Test func namesNoTriggerForAFirstEventLongAfterTheLaunch() {
        let log = launch()
        clock.advance(by: 5)
        log.recordOpenWindowEnd()
        clock.advance(by: WakeProcess.freshLaunchWindow)

        #expect(log.processLine(for: .visit) == "app already running for 35 s")
        #expect(launchLines(log).first == LaunchStart.noScreenLine)
        #expect(LaunchStart.noScreenLine == "iOS ran the app: no screen of the app came to the front in its first 5 s")
    }

    /// iOS can suspend the app before the end of the window runs: the line still names the trigger.
    @Test func namesTheTriggerWhenTheEndOfTheWindowRunsLateAfterASuspension() {
        let log = launch()
        _ = log.processLine(for: .visit)
        clock.advance(by: 20 * 60)

        log.recordScreenOnFront()

        #expect(Array(launchLines(log).prefix(3)) == [
            "Opened by the rider 20 min after iOS ran the app",
            "iOS ran the app for a visit: no screen of the app came to the front in its first 5 s",
            "App on screen"
        ])
    }
}
