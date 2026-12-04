import Foundation

extension AutoLiveActivityModel {
    /// Listens to the coarse moves and visits of iOS: the position of each one may be an arrival
    /// (`WakePositionRules`), decided as a position of the stream. A build with the Wake log also writes which
    /// triggers are on, and each event.
    func listenToWakeTriggers() {
        guard let triggers = services.wakeTriggers else { return }
        triggers.onStatus = { [weak self] status in
            self?.services.wakeLog?.record(.system, status.line)
        }
        triggers.onEvent = { [weak self] event, backgroundTimeRemaining in
            guard let self else { return nil }
            record(event, backgroundTimeRemaining: backgroundTimeRemaining)
            // One event after the other: a coarse move and a visit often come together.
            let decision = Task { [weak self, previous = wakeTask] in
                await previous?.value
                await self?.decide(on: event)
            }
            wakeTask = decision
            return decision
        }
        triggers.start()
    }

    /// Decides on the position of the wake by the arrival rules: the same ask to the server, once per arrival, also
    /// when the area of the station reports the same arrival.
    /// With a fake position on, the app follows the fake one only, as for the station areas.
    private func decide(on event: WakeTriggerEvent) async {
        guard inputs.locationService.source == .realGPS else { return }
        switch WakePositionRules.reading(of: event, now: configuration.now(), catalog: catalog) {
        case .decide(let fix):
            await decide(on: fix, from: .wake(event.trigger, askedNow: false))
        case .askWhereThePhoneIsNow(let line):
            guard inputs.automaticMode.allowsAutomaticStart else {
                services.wakeLog?.record(.decision, "No decision on \(event.trigger.name): automatic start is off")
                return
            }
            services.wakeLog?.record(.decision, line)
            guard let fix = await freshPosition(waitingAtMost: ReportedArrivalRules.maximumWait) else {
                services.wakeLog?.record(.decision, """
                    No decision: iOS gave no position within \(ReportedArrivalRules.maximumWait.components.seconds) s
                    """)
                return
            }
            await decide(on: fix, from: .wake(event.trigger, askedNow: true))
        case .nothing(let line):
            services.wakeLog?.record(.decision, line)
        }
    }

    /// A new arrival also watches the stop area of its station, as an arrival that a station area reported does:
    /// a Live Activity that the server started then ends when the phone leaves it, also with the app suspended.
    private func decide(on fix: PositionFix, from origin: PositionOrigin) async {
        guard AutoLiveActivityRules.trusts(fix, now: configuration.now()) else {
            logUntrusted(fix, maximumAge: AutoLiveActivityRules.maximumPositionAge)
            return
        }
        let arrivalBefore = state.arrivalStationId
        await evaluate(position: fix.coordinate, logsEveryOutcome: true, from: origin)
        if let arrival = state.arrivalStationId, arrival != arrivalBefore {
            await refreshRegions(around: fix.coordinate)
        }
    }

    private func record(_ event: WakeTriggerEvent, backgroundTimeRemaining: TimeInterval) {
        guard let wakeLog = services.wakeLog else { return }
        let what = event.wakeLine(now: configuration.now(), catalog: catalog)
        let process = wakeLog.processLine(for: event.trigger)
        wakeLog.record(.system, "\(what); \(process), \(BackgroundTime.line(remaining: backgroundTimeRemaining))")
    }
}
