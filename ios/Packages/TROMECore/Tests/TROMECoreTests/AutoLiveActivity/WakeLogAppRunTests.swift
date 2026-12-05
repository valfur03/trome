import Foundation
import Testing
@testable import TROMECore

/// Each launch says how the run before it ended: when the app was last seen alive and in which state, how
/// long it was gone, what iOS reported, and whether the rider marked a swipe; so that a swipe is never read as an end
/// by iOS, or the reverse (the record of build 6 could not tell them apart).
@MainActor
@Suite(.bounded)
struct WakeLogAppRunTests {
    let storage = InMemoryKeyValueStore()
    /// 12 Jan 1970 13:46:40 UTC.
    let clock = TestClock()
    let utc = TimeZone(identifier: "UTC")!
    let build6 = AppBuild(infoDictionary: ["CFBundleVersion": "6", AppBuild.commitKey: "1e2e704"])
    let build7 = AppBuild(infoDictionary: ["CFBundleVersion": "7", AppBuild.commitKey: "abc1234"])
    let bootedAt = Date(timeIntervalSince1970: 900_000)

    private func launch(_ build: AppBuild? = nil, bootedAt: Date? = nil) -> WakeLog {
        let log = WakeLog(storage: storage, now: { [clock] in clock.now })
        log.recordPreviousRun(build ?? build6, bootedAt: bootedAt ?? self.bootedAt, timeZone: utc)
        return log
    }

    private func previousRun(_ log: WakeLog) -> String? {
        log.entries.first { $0.text.hasPrefix("Previous run") }?.text
    }

    // AC 1: a launch with no run kept (the first one, or the first after an earlier build) says so.
    @Test func tellsAFirstLaunchThatNoRunWasKept() {
        let log = launch()

        #expect(previousRun(log) == "Previous run: not recorded")
    }

    // AC 1 and 2: the last sign of life, its state, the time gone, and "no report" when iOS said nothing.
    @Test func tellsWhenTheRunWasLastSeenInTheBackgroundAndHowLongItWasGone() {
        let first = launch()
        clock.advance(by: 20)
        first.record(.system, "iOS: coarse move")
        clock.advance(by: 3_600)

        let next = launch()

        #expect(previousRun(next) == """
            Previous run: last seen 13:47:00, in the background, gone 60 min; no report; no swipe marked
            """)
    }

    // AC 1: the heartbeat of a running app moves the last sign of life, with no line of its own.
    @Test func takesTheHeartbeatAsTheLastSignOfLife() {
        let first = launch()
        let lines = first.entries.count
        clock.advance(by: 30)
        first.markAlive()
        clock.advance(by: 30)
        first.markAlive()
        clock.advance(by: 30)

        let next = launch()

        #expect(first.entries.count == lines)
        #expect(previousRun(next)?.hasPrefix("Previous run: last seen 13:47:40, in the background, gone 30 s;") == true)
    }

    // AC 1: a run that ended just after a time with no sign of life says when it ran no code, and when it ran again.
    // On the Simulator, a swipe from the App Switcher woke a suspended app for a moment: its last sign was the swipe.
    @Test func tellsASilenceJustBeforeTheEnd() {
        let first = launch()
        first.recordScreenLeft()
        clock.advance(by: 84)
        first.markAlive()
        clock.advance(by: 43)

        let next = launch()

        #expect(previousRun(next) == """
            Previous run: last seen 13:48:04, in the background, gone 43 s, no sign of life from 13:46:40 to 13:48:04; \
            no report; no swipe marked
            """)
    }

    // AC 1 and 2: an end that iOS announced just after the silence keeps it, as in the swipe of a suspended app above.
    @Test func keepsTheSilenceBeforeAnAnnouncedEnd() {
        let first = launch()
        clock.advance(by: 65)
        first.markAlive()
        first.recordEndAnnounced()
        clock.advance(by: 7)

        let next = launch()

        #expect(previousRun(next)?.contains(
            "gone 7 s, no sign of life from 13:46:40 to 13:47:45; iOS announced the end at 13:47:45;"
        ) == true)
    }

    // AC 1: a silence is shown only when the run ended before the next heartbeat after it: then the app ran on.
    @Test func dropsASilenceOnceTheAppRanOn() {
        let first = launch()
        clock.advance(by: 84)
        first.markAlive()
        clock.advance(by: 30)
        first.markAlive()
        clock.advance(by: 10)

        let next = launch()

        #expect(previousRun(next)?.contains("no sign of life") == false)
    }

    // AC 1: the wait of a launch that iOS prepared in advance has its own line, and is no silence of the run.
    // The heartbeat may run before the resume line, or after it.
    @Test(arguments: [false, true]) func takesNoSilenceFromAPreparedLaunch(heartbeatFirst: Bool) {
        let first = WakeLog(storage: storage, now: { [clock] in clock.now })
        first.recordLaunch(build6, iOSVersion: "27.2", phone: [], preparedInAdvance: true)
        clock.advance(by: 600)
        if heartbeatFirst {
            first.markAlive()
        }
        first.recordLaunchResumed()
        clock.advance(by: 10)

        let next = launch()

        #expect(previousRun(next)?.contains("last seen 13:56:40, in the background, gone 10 s;") == true)
    }

    // AC 1: a run that ended with a screen of the app in front says "on screen"; one that left it, "in the background".
    @Test func tellsTheStateOfTheAppAtItsLastSignOfLife() {
        let onScreen = launch()
        onScreen.recordScreenOnFront()
        clock.advance(by: 10)
        let afterScreen = launch()
        afterScreen.recordScreenOnFront()
        clock.advance(by: 10)
        afterScreen.recordScreenLeft()
        clock.advance(by: 10)

        let next = launch()

        #expect(previousRun(afterScreen)?.contains("last seen 13:46:40, on screen, gone 10 s") == true)
        #expect(previousRun(next)?.contains("last seen 13:47:00, in the background, gone 10 s") == true)
    }

    // AC 1: a run last seen on another day gives its day.
    @Test func givesTheDayOfARunLastSeenOnAnotherDay() {
        _ = launch()
        clock.advance(by: 86_400 + 3_600)

        let next = launch()

        #expect(previousRun(next)?.contains("last seen 12 Jan 13:46:40, in the background, gone 25 h 00 min") == true)
    }

    // AC 2: iOS says that it ends the app.
    @Test func tellsAnEndThatIOSAnnounced() {
        let first = launch()
        clock.advance(by: 20)
        first.recordEndAnnounced()
        clock.advance(by: 40)

        let next = launch()

        #expect(previousRun(next) == """
            Previous run: last seen 13:47:00, in the background, gone 40 s; iOS announced the end at 13:47:00; \
            no swipe marked
            """)
    }

    // AC 2: a start of the phone after the run is a restart; the same start, a few seconds apart, is not.
    @Test func tellsARestartOfThePhone() {
        _ = launch()
        clock.advance(by: 600)
        let sameStart = launch(bootedAt: bootedAt.addingTimeInterval(AppRun.bootTimeTolerance))
        clock.advance(by: 600)

        let restarted = launch(bootedAt: clock.now.addingTimeInterval(-120))

        #expect(previousRun(sameStart)?.contains("; no report;") == true)
        #expect(previousRun(restarted)?.contains("; phone restarted at 14:04:40;") == true)
    }

    // AC 2: an update ends the run, and the next launch runs another build.
    @Test func tellsAnUpdateOfTheApp() {
        _ = launch(build6)
        clock.advance(by: 600)

        let next = launch(build7)

        #expect(previousRun(next)?.contains("; app updated from build 6 (1e2e704);") == true)
    }

    // AC 2: every report of the same end, in one part.
    @Test func joinsTheReportsOfOneEnd() {
        let first = launch(build6)
        first.recordEndAnnounced()
        clock.advance(by: 600)

        let next = launch(build7, bootedAt: clock.now)

        #expect(previousRun(next)?.contains("""
            ; iOS announced the end at 13:46:40, phone restarted at 13:56:40, app updated from build 6 (1e2e704);
            """) == true)
    }

    // AC 3: the next launch says when the rider marked a swipe, and the launch after it says that none was marked.
    @Test func tellsASwipeMarkAtTheNextLaunchOnly() {
        let first = launch()
        clock.advance(by: 200)
        first.markSwipe()
        clock.advance(by: 5)

        let next = launch()
        clock.advance(by: 60)
        let after = launch()

        #expect(first.swipeMarkedAt == clock.now.addingTimeInterval(-65))
        #expect(previousRun(next)?.hasSuffix("; swipe marked at 13:50") == true)
        #expect(previousRun(after)?.hasSuffix("; no swipe marked") == true)
    }

    // AC 3: the mark writes its line and the run, and nothing that the app reads to decide.
    @Test func marksASwipeWithNoOtherChange() {
        let log = launch()
        let keys = Set(storage.values.keys)

        log.markSwipe()

        #expect(log.entries.first?.text == "Swipe marked")
        #expect(Set(storage.values.keys) == keys)
        #expect(keys == [WakeLog.key, WakeLog.runKey])
    }

    // AC 2: the reports that MetricKit gives, each once.
    @Test func writesEachReportOfIOSOnce() {
        let log = launch()
        let moment = DateInterval(start: clock.now.addingTimeInterval(-3_600), duration: 2)
        let span = DateInterval(start: clock.now.addingTimeInterval(-3_600), duration: 600)

        log.recordIOSReport(.crash(.watchdog, during: moment, build: "7"), timeZone: utc)
        log.recordIOSReport(.crash(.watchdog, during: moment, build: "7"), timeZone: utc)
        log.recordIOSReport(.crash(nil, during: span, build: "7"), timeZone: utc)
        log.recordIOSReport(.memoryLimit(during: moment, build: "7"), timeZone: utc)

        #expect(log.entries.prefix(4).map(\.text) == [
            "iOS report: over its memory limit at 12:46:40, build 7",
            "iOS report: crash between 12:46:40 and 12:56:40, build 7",
            "iOS report: crash (watchdog) at 12:46:40, build 7",
            "Previous run: not recorded"
        ])
    }

    // AC 2: the day report counts the ends that iOS gives one by one in no other way, as the memory of the phone.
    @Test func writesTheCountsOfADayReport() {
        let log = launch()
        let day = DateInterval(start: clock.now.addingTimeInterval(-86_400), duration: 86_400)

        log.recordIOSReport(
            .day(day, background: [.normal: 1, .memoryPressure: 6, .watchdog: 0], onScreen: [.normal: 0]),
            timeZone: utc
        )

        #expect(log.entries.first?.text == """
            iOS report of the ends, 11 Jan 13:46:40 to 13:46:40: in the background normal 1, memory pressure 6; \
            on screen none
            """)
    }
}
