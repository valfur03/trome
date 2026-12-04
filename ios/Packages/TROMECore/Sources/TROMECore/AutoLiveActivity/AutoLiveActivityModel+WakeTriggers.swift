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
    /// when the area of the station reports the same arrival. Then it looks at the plan of the areas, from the position
    /// that iOS gave now when the app asked for one, or from the position of the event.
    /// With a fake position on, the app follows the fake one only, as for the station areas.
    private func decide(on event: WakeTriggerEvent) async {
        guard inputs.locationService.source == .realGPS else { return }
        var askedNow: PositionFix?
        switch WakePositionRules.reading(of: event, now: configuration.now(), catalog: catalog) {
        case .decide(let fix):
            await decide(on: fix, from: .wake(event.trigger, askedNow: false))
        case .askWhereThePhoneIsNow(let line):
            guard inputs.automaticMode.allowsAutomaticStart else {
                services.wakeLog?.record(.decision, "No decision on \(event.trigger.name): automatic start is off")
                break
            }
            services.wakeLog?.record(.decision, line)
            askedNow = await freshPosition(waitingAtMost: ReportedArrivalRules.maximumWait)
            guard let fix = askedNow else {
                services.wakeLog?.record(.decision, """
                    No decision: iOS gave no position within \(ReportedArrivalRules.maximumWait.components.seconds) s
                    """)
                break
            }
            await decide(on: fix, from: .wake(event.trigger, askedNow: true))
        case .nothing(let line):
            services.wakeLog?.record(.decision, line)
        }
        await lookAtThePlan(after: event, askedNow: askedNow)
    }

    private func decide(on fix: PositionFix, from origin: PositionOrigin) async {
        guard AutoLiveActivityRules.trusts(fix, now: configuration.now()) else {
            logUntrusted(fix, maximumAge: AutoLiveActivityRules.maximumPositionAge)
            return
        }
        await evaluate(position: fix.coordinate, logsEveryOutcome: true, from: origin)
    }

    /// Every wake looks at the plan, and the record says what it chose: a new arrival also watches the stop area of
    /// its station, so that a Live Activity that the server started ends when the phone leaves it, also with the app
    /// suspended.
    private func lookAtThePlan(after event: WakeTriggerEvent, askedNow: PositionFix?) async {
        if let askedNow {
            await refreshRegions(around: askedNow, logsAKeptPlan: true)
            return
        }
        switch WakePositionRules.positionForThePlan(of: event, now: configuration.now()) {
        case .position(let fix):
            await refreshRegions(around: fix, logsAKeptPlan: true)
        case .nothing(let line):
            services.wakeLog?.record(.regions, line)
        }
    }

    private func record(_ event: WakeTriggerEvent, backgroundTimeRemaining: TimeInterval) {
        guard let wakeLog = services.wakeLog else { return }
        let what = event.wakeLine(now: configuration.now(), catalog: catalog)
        let process = wakeLog.processLine(for: event.trigger)
        wakeLog.record(.system, "\(what); \(process), \(BackgroundTime.line(remaining: backgroundTimeRemaining))")
    }
}
