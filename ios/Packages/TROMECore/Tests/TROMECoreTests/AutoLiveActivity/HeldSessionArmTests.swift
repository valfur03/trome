import Foundation
import Testing
@testable import TROMECore

/// The switch of a walk build that holds a location session: off by default and after each install or update, held
/// again at each launch while on, and each launch with it on named in the Wake log, so that a launch brought back by
/// the session is told from one brought by a region, a coarse move or a visit.
@MainActor
@Suite(.bounded)
struct HeldSessionArmTests {
    let storage = InMemoryKeyValueStore()
    let clock = TestClock()
    let build = AppBuild(infoDictionary: ["CFBundleVersion": "6", AppBuild.commitKey: "1e2e704"])
    let launchLine = "App launched: build 6, commit 1e2e704, iOS 26.1\nLocation: Always, precise"

    /// One launch of the app: the Wake log as the composition root makes it, then the switch.
    private func launch(install: String = "install-1", session: FakeHeldSession = FakeHeldSession())
        -> (HeldSessionArm, WakeLog) {
        let log = WakeLog(storage: storage, now: { [clock] in clock.now })
        log.recordLaunch(build, iOSVersion: "26.1", phone: ["Location: Always, precise"])
        let arm = HeldSessionArm(
            storage: storage, session: session, wakeLog: log, install: install, now: { [clock] in clock.now }
        )
        arm.launch()
        return (arm, log)
    }

    private func lines(_ log: WakeLog) -> [String] {
        log.entries.map(\.text)
    }

    @Test func isOffAtTheFirstLaunchAndHoldsNothing() {
        let session = FakeHeldSession()

        let (arm, log) = launch(session: session)
        clock.advance(by: 5)
        log.recordOpenWindowEnd()

        #expect(!arm.isOn)
        #expect(arm.lastOn == nil && arm.lastOff == nil)
        #expect(session.calls.isEmpty)
        #expect(lines(log) == ["iOS ran the app: no screen of the app came to the front in its first 5 s", launchLine])
    }

    @Test func turnedOffWritesTheSameLaunchLinesAsABuildWithoutIt() {
        let (arm, _) = launch()
        arm.turn(on: true)
        arm.turn(on: false)
        let session = FakeHeldSession()

        let (_, log) = launch(session: session)
        _ = log.processLine(for: .region)
        clock.advance(by: 5)
        log.recordOpenWindowEnd()

        #expect(session.calls.isEmpty)
        #expect(lines(log).prefix(2) == [
            "iOS ran the app for a region: no screen of the app came to the front in its first 5 s", launchLine
        ])
    }

    @Test func turnedOnHoldsAtOnceAndTurnedOffLetsGoAtOnce() {
        let session = FakeHeldSession()
        let (arm, log) = launch(session: session)
        let start = clock.now

        arm.turn(on: true)
        #expect(session.calls == [.hold])
        #expect(arm.isOn && arm.lastOn == start)

        clock.advance(by: 60)
        arm.turn(on: false)
        #expect(session.calls == [.hold, .release])
        #expect(!arm.isOn && arm.lastOff == start.addingTimeInterval(60))
        #expect(lines(log).prefix(2) == [
            "Held session off", "Held session on: the app holds a location session, and asks for no position"
        ])
    }

    @Test func holdsAgainAtEachLaunchAndNamesItInTheLaunchLine() {
        let (arm, _) = launch()
        arm.turn(on: true)
        clock.advance(by: 600)
        let session = FakeHeldSession()

        let (_, log) = launch(session: session)
        _ = log.processLine(for: .region)
        clock.advance(by: 5)
        log.recordOpenWindowEnd()

        #expect(session.calls == [.hold])
        #expect(lines(log).prefix(3) == [
            "iOS ran the app for a region: no screen of the app came to the front in its first 5 s (held session on)",
            "Held session on for 10 min: held again at launch; no swipe seen before",
            launchLine
        ])
    }

    @Test func namesATapWithTheSwitchOnToo() {
        let (arm, _) = launch()
        arm.turn(on: true)

        let (_, log) = launch()
        clock.advance(by: 0.4)
        log.recordScreenOnFront()

        #expect(lines(log).first == "Opened by the rider: on screen 0.4 s after the launch (held session on)")
    }

    @Test func givesTheSecondsFromTheSwipeThatIOSAnnounced() {
        let (arm, _) = launch()
        arm.turn(on: true)
        clock.advance(by: 30)
        arm.appWillTerminate()
        clock.advance(by: 42)

        let (_, log) = launch()

        #expect(lines(log).first == "Held session on for 72 s: held again at launch; swiped away 42 s before")
        #expect(lines(log).contains("App swiped away: iOS ends it (held session on)"))
        let (_, next) = launch()
        #expect(lines(next).first?.hasSuffix("no swipe seen before") == true)
    }

    @Test func keepsTheSessionWhenIOSEndsTheApp() {
        let session = FakeHeldSession()
        let (arm, _) = launch(session: session)
        arm.turn(on: true)

        arm.appWillTerminate()

        #expect(session.calls == [.hold])
    }

    @Test func recordsNoSwipeWithTheSwitchOff() {
        let (arm, log) = launch()

        arm.appWillTerminate()

        #expect(lines(log) == [launchLine])
    }

    /// The update ends the session that the install before may have left held, and holds none after.
    @Test func isOffAgainAfterAnUpdateAndEndsTheSessionLeftHeld() {
        let (arm, _) = launch(install: "install-1")
        arm.turn(on: true)
        clock.advance(by: 60)
        let session = FakeHeldSession()

        let (updated, log) = launch(install: "install-2", session: session)
        clock.advance(by: 5)
        log.recordOpenWindowEnd()

        #expect(!updated.isOn)
        #expect(updated.lastOff == clock.now.addingTimeInterval(-5))
        #expect(session.calls == [.hold, .release])
        #expect(lines(log).prefix(3) == [
            "iOS ran the app: no screen of the app came to the front in its first 5 s",
            "Held session off: the app was installed or updated",
            launchLine
        ])
    }
}

@MainActor
final class FakeHeldSession: HeldLocationSession {
    enum Call: Equatable {
        case hold
        case release
    }

    private(set) var calls: [Call] = []

    func hold() {
        calls.append(.hold)
    }

    func release() {
        calls.append(.release)
    }
}
