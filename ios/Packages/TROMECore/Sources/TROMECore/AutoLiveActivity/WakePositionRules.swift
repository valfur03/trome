import Foundation

/// What the app does with the position of a coarse move or a visit.
/// iOS wakes a suspended app for them, but not always for the area of a station: on a walk, the phone stood 12 m from
/// a station for 8 minutes, iOS woke the app twice there, and no region event came. So the position of such a wake is
/// an arrival when the app trusts it as it trusts the stream: ±100 m or better, seen 15 s ago at most.
enum WakePositionRules {
    enum Reading: Equatable {
        /// A position to decide on now, by the arrival rules.
        case decide(PositionFix)
        /// A precise but late position, within the stop area of a station: the app asks iOS where the phone is now,
        /// and decides on that. The line of the Wake log says why it asks.
        case askWhereThePhoneIsNow(line: String)
        /// Nothing to decide on: the line of the Wake log says why.
        case nothing(line: String)
    }

    /// Whether the app decides on the position of the event, asks iOS for a new one, or does nothing.
    /// A visit is always late: iOS gives it once the phone has stayed some minutes, and one with a departure is where
    /// the phone was. A coarse move may be late too: at a launch, iOS first gives the position that it kept.
    static func reading(of event: WakeTriggerEvent, now: Date, catalog: StationCatalog) -> Reading {
        let trigger = event.trigger.name
        let maximumAccuracy = Int(AutoLiveActivityRules.maximumAccuracyMeters)
        guard (0...AutoLiveActivityRules.maximumAccuracyMeters).contains(event.accuracyMeters) else {
            return .nothing(line: """
                No decision on \(trigger): position ±\(Int(event.accuracyMeters)) m (needs ±\(maximumAccuracy) m)
                """)
        }
        if case .coarseMove = event.kind, let seen = event.date,
           abs(now.timeIntervalSince(seen)) <= AutoLiveActivityRules.maximumPositionAge {
            return .decide(PositionFix(coordinate: event.place, accuracyMeters: event.accuracyMeters, timestamp: seen))
        }
        let late = lateness(of: event, now: now)
        guard let nearest = catalog.nearestStation(to: event.place, within: .infinity) else {
            return .nothing(line: "No decision on \(trigger): \(late), no station")
        }
        let place = "\(Int(nearest.distanceMeters)) m from \(nearest.station.name)"
        guard nearest.distanceMeters <= AutoLiveActivityRules.stopRadiusMeters else {
            return .nothing(line: """
                No decision on \(trigger): \(late), \(place) (needs \(Int(AutoLiveActivityRules.stopRadiusMeters)) m \
                to ask where the phone is now)
                """)
        }
        return .askWhereThePhoneIsNow(line: "\(trigger.prefix(1).uppercased())\(trigger.dropFirst()) \(place), "
            + "\(late): asks iOS where the phone is now")
    }

    /// "240 s old", or "given late" for a visit.
    private static func lateness(of event: WakeTriggerEvent, now: Date) -> String {
        switch event.kind {
        case .visit:
            "given late"
        case .coarseMove:
            event.date.map { "\(Int(now.timeIntervalSince($0))) s old" } ?? "no time from iOS"
        }
    }
}
