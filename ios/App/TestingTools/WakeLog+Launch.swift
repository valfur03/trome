#if WAKE_LOG
import Darwin
import TROMECore
import UIKit

extension WakeLog {
    /// The lines of a launch. The second comes one turn later, with the settings that iOS gives only then. How the
    /// launch began comes once a screen of the app is in front, or at the end of `openWindow` with none.
    /// iOS sets `ActivePrewarm` in a process that it started ahead of a launch (a prewarm). Apple's launch docs say a
    /// prewarm may run the app up to `UIApplicationMain`, so the app's init, and pause it there: the first turn of the
    /// main thread is then the launch. When the prewarm paused before `main()`, both come in the same second.
    func recordLaunch(locationSource: LocationSource) {
        let build = AppBuild(infoDictionary: Bundle.main.infoDictionary)
        recordLaunch(
            build,
            iOSVersion: UIDevice.current.systemVersion,
            phone: PhoneStateReport.launchLines(locationSource: locationSource),
            preparedInAdvance: ProcessInfo.processInfo.environment["ActivePrewarm"] == "1"
        )
        recordPreviousRun(build, bootedAt: Self.bootedAt())
        listenForTheEnd()
        Task { @MainActor in
            let later = await PhoneStateReport.laterLines()
            record(.launch, (["Phone at launch"] + later).joined(separator: "\n"))
        }
        Task { @MainActor in
            recordLaunchResumed()
            try? await Task.sleep(for: Self.openWindow)
            recordOpenWindowEnd()
        }
    }

    /// What tells the next launch how this run ended: a sign of life while the app runs, the word of iOS when it
    /// ends a running app, and the reports of MetricKit.
    private func listenForTheEnd() {
        Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(for: WakeLog.heartbeat)
                guard let self else { return }
                markAlive()
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.recordEndAnnounced()
            }
        }
        if #available(iOS 27.0, *) {
            MetricKitEndReports.listen(wakeLog: self)
        }
    }

    /// When the phone started, which the next launch compares to tell a restart. The kernel's boot time, not
    /// `systemUptime`: the uptime stops while the phone sleeps, so a boot time made from it moves at each sleep.
    /// It stays on the phone, in the record.
    private static func bootedAt() -> Date? {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        var name = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&name, u_int(name.count), &bootTime, &size, nil, 0) == 0, bootTime.tv_sec > 0 else {
            return nil
        }
        return Date(timeIntervalSince1970: TimeInterval(bootTime.tv_sec) + TimeInterval(bootTime.tv_usec) / 1_000_000)
    }
}
#endif
