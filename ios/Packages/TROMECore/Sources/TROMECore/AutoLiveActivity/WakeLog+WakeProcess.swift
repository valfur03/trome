import Foundation

extension WakeLog {
    /// The part of a wake line that says whether iOS launched the app for this event or the event came to a running
    /// app (`WakeProcess`), counted over every trigger of the process. The trigger of a fresh launch is the one that
    /// the launch line names ("iOS ran the app for a coarse move").
    public func processLine(for trigger: WakeTrigger) -> String {
        let now = now()
        var process = self.process ?? WakeProcess(launchedAt: launchedAt)
        if process.isFreshLaunch(now: now) {
            launchTrigger = trigger
        }
        let line = process.line(now: now)
        self.process = process
        return line
    }
}
