import Foundation

extension WakeLog {
    static let runKey = "testingTools.wakeLog.run"
    /// How often the app says that it still runs, while it runs: the last one before an end is the time of the end,
    /// give or take this much. A suspended app runs nothing, so it gives no sign until something wakes it (`AppRun`).
    public static let heartbeat: Duration = .seconds(30)

    /// At each launch, after "App launched": how the run before ended, as far as the app can know it (`AppRun`).
    /// `bootedAt` is when the phone started, nil when the app cannot read it.
    public func recordPreviousRun(_ build: AppBuild, bootedAt: Date?, timeZone: TimeZone = .current) {
        let identity = build.number.map { number in "build \(number)" + (build.commit.map { " (\($0))" } ?? "") }
        run.build = identity
        run.bootedAt = bootedAt
        record(.launch, AppRun.previousRunLine(
            previousRun, build: identity, bootedAt: bootedAt, now: now(), timeZone: timeZone
        ))
    }

    /// The app still runs: the heartbeat, and each line of the log.
    public func markAlive() {
        if waitsForResume {
            // A launch that iOS prepared in advance runs no code until its resume, which has its own line.
            run.lastSeen = now()
        } else {
            run.markAlive(at: now(), heartbeat: TimeInterval(Self.heartbeat.components.seconds))
        }
        saveRun()
    }

    /// iOS says that it ends the app (`AppRun.endAnnounced` says when it was seen to).
    public func recordEndAnnounced() {
        run.endAnnounced = now()
        markAlive()
    }

    /// One tap of the rider on the Wake log screen, just before a swipe of his own tests. It changes nothing else.
    public func markSwipe() {
        swipeMarkedAt = now()
        run.swipeMarked = swipeMarkedAt
        record(.launch, "Swipe marked")
    }

    /// A report of iOS, once: MetricKit may give the same report at more than one launch.
    public func recordIOSReport(_ report: IOSEndReport, timeZone: TimeZone = .current) {
        let line = report.line(now: now(), timeZone: timeZone)
        guard !entries.contains(where: { $0.text == line }) else {
            markAlive()
            return
        }
        record(.launch, line)
    }

    /// The app leaves the screen.
    func recordScreenLeft() {
        run.onScreen = false
        record(.launch, "App in the background")
    }

    func noteScreenOnFront() {
        run.onScreen = true
    }

    private func saveRun() {
        storage.set(try? JSONEncoder().encode(run), forKey: Self.runKey)
    }
}
