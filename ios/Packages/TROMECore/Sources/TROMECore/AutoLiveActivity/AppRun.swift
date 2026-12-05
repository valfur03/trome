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
    /// The last time the app gave no sign of life for longer than a heartbeat, dropped at a sign a heartbeat after its
    /// end: so it shows only when the last sign of the run came less than a heartbeat after it, and the run ended at
    /// some time after that last sign, which the app cannot know. A running app gives a sign every
    /// heartbeat, so a silence is a time when the app ran no code, most often suspended, and its end is when something
    /// woke the app. On the Simulator (iOS 27.2), a swipe from the App Switcher woke a suspended app for a moment
    /// before its end, and an end by iOS with no switcher did not; a phone may differ.
    var silence: DateInterval?
    /// When iOS said that it ends the app (`UIApplication.willTerminateNotification`). On the Simulator (iOS 27.2),
    /// a swipe gave it for an app that ran in the background, and for one of two suspended apps, which the switcher
    /// woke first; an end by iOS with no switcher never gave it. A phone may differ.
    var endAnnounced: Date?
    /// When the rider marked a swipe on the Wake log screen, just before a swipe of his own tests.
    var swipeMarked: Date?

    /// A gap between two signs of life longer than this is a silence: a heartbeat, with room for a late one.
    static func isSilence(_ gap: TimeInterval, heartbeat: TimeInterval) -> Bool {
        gap > heartbeat * 1.5
    }

    /// The app runs code at `now`: a line, a change of screen or the heartbeat.
    mutating func markAlive(at now: Date, heartbeat: TimeInterval) {
        if Self.isSilence(now.timeIntervalSince(lastSeen), heartbeat: heartbeat) {
            silence = DateInterval(start: lastSeen, end: now)
        } else if let silence, now.timeIntervalSince(silence.end) >= heartbeat {
            self.silence = nil
        }
        lastSeen = now
    }

    /// Two boot times of the same start of the phone may differ by a few seconds when the clock is set again.
    static let bootTimeTolerance: TimeInterval = 60

    /// "Previous run: last seen 23:06:12, in the background, gone 9 h 12 min; no report; no swipe marked", with
    /// ", no sign of life from 23:01:40 to 23:06:12" after the time gone when the run ended just after a silence.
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
        let silence = previous.silence.map {
            ", no sign of life from \(clock.time($0.start, now: now)) to \(clock.time($0.end, now: now))"
        }
        let alive = "last seen \(clock.time(previous.lastSeen, now: now)), \(state), gone \(gone)" + (silence ?? "")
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
