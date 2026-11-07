import Foundation

extension AutoLiveActivityModel {
    /// Writes which triggers are on, and each coarse move and visit, in the Wake log. Nothing else: no decision, no
    /// plan of the areas, no start and nothing that leaves the phone. A launch for one of them does what any launch
    /// does, so the region watch is the same with these triggers on or off.
    func listenToWakeTriggers() {
        guard let triggers = services.wakeTriggers else { return }
        triggers.onStatus = { [weak self] status in
            self?.services.wakeLog?.record(.system, status.line)
        }
        triggers.onEvent = { [weak self] event, backgroundTimeRemaining in
            self?.record(event, backgroundTimeRemaining: backgroundTimeRemaining)
        }
        triggers.start()
    }

    private func record(_ event: WakeTriggerEvent, backgroundTimeRemaining: TimeInterval) {
        guard let wakeLog = services.wakeLog else { return }
        let what = event.wakeLine(now: configuration.now(), catalog: catalog)
        let process = wakeLog.processLine(for: event.trigger)
        wakeLog.record(.system, "\(what); \(process), \(BackgroundTime.line(remaining: backgroundTimeRemaining))")
    }
}
