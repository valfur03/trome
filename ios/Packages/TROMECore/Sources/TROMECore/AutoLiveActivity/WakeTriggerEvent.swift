import Foundation

/// A coarse move or a visit that iOS delivered to the app: where iOS placed the phone, and when iOS saw it.
/// The app decides nothing on it: the Wake log writes it, so that a walk reads which trigger brought the app back.
public struct WakeTriggerEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A move of 500 m or more, from the significant-change service.
        case coarseMove
        /// The phone stayed at a place: iOS gives the arrival, and the departure once the phone left; nil when iOS
        /// does not know it.
        case visit(arrival: Date?, departure: Date?)
    }

    public let kind: Kind
    public let place: Coordinate
    public let accuracyMeters: Double
    /// The date of the event that iOS gave: the time of the position of a coarse move. Nil for a visit, whose dates
    /// are its arrival and its departure.
    public let date: Date?

    public init(kind: Kind, place: Coordinate, accuracyMeters: Double, date: Date?) {
        self.kind = kind
        self.place = place
        self.accuracyMeters = accuracyMeters
        self.date = date
    }

    public var trigger: WakeTrigger {
        switch kind {
        case .coarseMove: .coarseMove
        case .visit: .visit
        }
    }

    /// The line of the Wake log, in the words of a station area line: "iOS: coarse move (phone 820 m from Nation,
    /// ±65 m), seen 18:41:03, given 2 s later". The place is a distance to the nearest station, never a position.
    func wakeLine(now: Date, catalog: StationCatalog, timeZone: TimeZone = .current) -> String {
        let clock = WakeLogClock(timeZone: timeZone)
        switch kind {
        case .coarseMove:
            return "iOS: coarse move (\(phone(catalog))), "
                + RegionCrossingTime.line(seenAt: date.flatMap(RegionCrossingTime.seen), now: now, timeZone: timeZone)
        case .visit(let arrival, let departure):
            let arrived = arrival.map { "arrived \(clock.time($0, now: now))" } ?? "arrival unknown"
            let left = departure.map { "left \(clock.time($0, now: now))" } ?? "not left yet"
            let given = (departure ?? arrival)
                .map { RegionCrossingTime.given(seenAt: $0, now: now) } ?? "no time from iOS"
            return "iOS: visit (\(phone(catalog))), \(arrived), \(left), \(given)"
        }
    }

    private func phone(_ catalog: StationCatalog) -> String {
        let accuracy = "±\(Int(accuracyMeters)) m"
        guard let nearest = catalog.nearestStation(to: place, within: .infinity) else { return "phone \(accuracy)" }
        return "phone \(Int(nearest.distanceMeters)) m from \(nearest.station.name), \(accuracy)"
    }
}
