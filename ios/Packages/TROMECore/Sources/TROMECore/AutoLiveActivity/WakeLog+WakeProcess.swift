import Foundation

extension WakeLog {
    /// The part of a wake line that says whether iOS launched the app for this event or the event came to a running
    /// app (`WakeProcess`), counted over every trigger of the process. The trigger of a fresh launch is the one that
    /// the launch line names ("iOS ran the app for a region"). A coarse move never counts as the event of a launch
    /// (`WakeTrigger.canNameALaunch`).
    public func processLine(for trigger: WakeTrigger) -> String {
        let now = now()
        var process = self.process ?? WakeProcess(launchedAt: launchedAt)
        defer { self.process = process }
        guard trigger.canNameALaunch else { return process.uncountedLine(now: now) }
        if process.isFreshLaunch(now: now) {
            launchTrigger = trigger
        }
        return process.line(now: now)
    }
}
