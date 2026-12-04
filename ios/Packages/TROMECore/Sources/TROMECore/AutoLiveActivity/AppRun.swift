import Foundation

/// One run of the app, from its launch to its end, as the Wake log keeps it for the next launch: the next launch tells
/// how it ended, from the only facts that the app can keep (`WakeLog.recordPreviousRun`).
/// Why: a suspended app runs no code when iOS or the rider ends it, so the record never had a line for the end of a
/// run, and a swipe could not be told from an end by iOS (the record of build 6).
struct AppRun: Codable, Equatable {
    /// The last moment that the app ran code: a line of the log, a change of screen, or the heartbeat of the app.
    var lastSeen: Date
    /// Whether a screen of the app was in front at `lastSeen`.
    var onScreen = false
    /// The build and commit of the run, to tell an update.
    var build: String?
    /// When the phone started, to tell a restart.
    var bootedAt: Date?
    /// When iOS said that it ends the app (`UIApplication.willTerminateNotification`): it says so only for an app
    /// that runs in the background, never for a suspended one.
    var endAnnounced: Date?
    /// When the rider marked a swipe on the Wake log screen, just before a swipe of his own tests.
    var swipeMarked: Date?

    /// Two boot times of the same start of the phone may differ by a few seconds when the clock is set again.
    static let bootTimeTolerance: TimeInterval = 60

    /// "Previous run: last seen 23:06:12, in the background, gone 9 h 12 min; no report; no swipe marked".
    static func previousRunLine(
        _ previous: AppRun?,
        build: String?,
        bootedAt: Date?,
        now: Date,
        timeZone: TimeZone
    ) -> String {
        guard let previous else { return "Previous run: not recorded" }
        let clock = WakeLogClock(timeZone: timeZone)
        let state = previous.onScreen ? "on screen" : "in the background"
        let gone = WakeProcess.duration(max(0, now.timeIntervalSince(previous.lastSeen)))
        let alive = "last seen \(clock.time(previous.lastSeen, now: now)), \(state), gone \(gone)"
        let reports = previous.reports(build: build, bootedAt: bootedAt, now: now, clock: clock)
        let swipe = previous.swipeMarked.map { "swipe marked at \(WakeLogClock.minutes($0, timeZone: timeZone))" }
        return "Previous run: \(alive); \(reports.isEmpty ? "no report" : reports.joined(separator: ", ")); "
            + (swipe ?? "no swipe marked")
    }

    /// What iOS said of the end of this run, and what the next launch can tell from the phone and the build.
    private func reports(build: String?, bootedAt: Date?, now: Date, clock: WakeLogClock) -> [String] {
        var reports: [String] = []
        if let endAnnounced {
            reports.append("iOS announced the end at \(clock.time(endAnnounced, now: now))")
        }
        if let bootedAt, let before = self.bootedAt, bootedAt.timeIntervalSince(before) > Self.bootTimeTolerance {
            reports.append("phone restarted at \(clock.time(bootedAt, now: now))")
        }
        if let build, let before = self.build, build != before {
            reports.append("app updated from \(before)")
        }
        return reports
    }
}

extension WakeLogClock {
    /// "23:05", for a time that the rider set with a tap.
    static func minutes(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
