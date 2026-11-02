import Foundation

public struct DepartureBoard: Hashable, Sendable {
    public static let departedGraceSeconds: TimeInterval = 30
    public static let timesPerGroup = 3
    static let farthestTimeSeconds: TimeInterval = 60 * 60

    public let groups: [DepartureGroup]
    public let departures: [Departure]
    let laterDepartures: [Departure]
    public let stations: [Station]
    public let lines: [TransitLine]
    /// The stops of the stations whose call failed while another stop answered (`DeparturesAnswer`).
    public let unansweredStops: Set<String>
    /// The trains that an earlier answer gave for the unanswered stops, kept as they were.
    let earlierDepartures: [Departure]

    public init(
        departures: [Departure],
        stations: [Station],
        now: Date,
        unansweredStops: Set<String> = [],
        earlierDepartures: [Departure] = []
    ) {
        let lines = Self.lines(of: stations)
        self.stations = stations
        self.lines = lines
        self.unansweredStops = unansweredStops
        self.earlierDepartures = earlierDepartures
        let notDeparted = departures
            .filter { !Self.hasLeft($0, now: now) }
            .sorted { $0.time < $1.time }
        let upcoming = notDeparted.filter { !Self.isOverAnHourAway($0.time, now: now) }
        let later = notDeparted.filter { Self.isOverAnHourAway($0.time, now: now) }
        self.departures = upcoming
        self.laterDepartures = later
        var groups = Self.groups(of: upcoming, at: stations)
        for departure in later where !groups.contains(where: {
            $0.line == departure.line && $0.destination == departure.destination
        }) {
            groups.append(DepartureGroup(
                line: departure.line,
                destination: departure.destination,
                times: [],
                stationName: Self.otherStationName(serving: departure.line, in: stations),
                nextTrainIsOverAnHourAway: true
            ))
        }
        self.groups = groups.sorted { first, second in
            let firstLine = lines.firstIndex(of: first.line) ?? lines.count
            let secondLine = lines.firstIndex(of: second.line) ?? lines.count
            if firstLine != secondLine {
                return firstLine < secondLine
            }
            return first.destination.localizedStandardCompare(second.destination) == .orderedAscending
        }
    }

    /// One group for each line and destination of the trains within the hour, with its first times.
    private static func groups(of upcoming: [Departure], at stations: [Station]) -> [DepartureGroup] {
        var groups: [DepartureGroup] = []
        for departure in upcoming {
            if let index = groups.firstIndex(where: {
                $0.line == departure.line && $0.destination == departure.destination
            }) {
                if groups[index].times.count < Self.timesPerGroup {
                    groups[index].times.append(departure.time)
                    if departure.isHeldAtThePlatform {
                        groups[index].timesHeldAtThePlatform.insert(departure.time)
                    }
                }
            } else {
                groups.append(
                    DepartureGroup(
                        line: departure.line,
                        destination: departure.destination,
                        times: [departure.time],
                        stationName: Self.otherStationName(serving: departure.line, in: stations),
                        timesHeldAtThePlatform: departure.isHeldAtThePlatform ? [departure.time] : []
                    )
                )
            }
        }
        return groups
    }

    static func hasLeft(at time: Date, now: Date) -> Bool {
        time <= now.addingTimeInterval(-departedGraceSeconds)
    }

    /// Whether the board drops the train: 30 s after its time, or, for an RER train that PRIM says is at the
    /// platform, at the limit of `Departure.standingTrainLimitSeconds`.
    static func hasLeft(_ departure: Departure, now: Date) -> Bool {
        departure.isHeldAtThePlatform
            ? departure.leavesTheLiveActivityAt <= now
            : hasLeft(at: departure.time, now: now)
    }

    static func isOverAnHourAway(_ time: Date, now: Date) -> Bool {
        time > now.addingTimeInterval(farthestTimeSeconds)
    }

    public var isEmpty: Bool {
        groups.isEmpty
    }

    func station(serving line: TransitLine) -> Station? {
        Self.station(serving: line, in: stations)
    }

    func otherStationName(serving line: TransitLine) -> String? {
        Self.otherStationName(serving: line, in: stations)
    }

    private static func lines(of stations: [Station]) -> [TransitLine] {
        let headerName = stations.first?.name
        let headerStationsFirst = stations.filter { $0.name == headerName } + stations.filter { $0.name != headerName }
        return headerStationsFirst.flatMap { $0.lines.sorted(by: TransitLine.stationListOrder) }
    }

    private static func station(serving line: TransitLine, in stations: [Station]) -> Station? {
        stations.first { $0.lines.contains(line) }
    }

    private static func otherStationName(serving line: TransitLine, in stations: [Station]) -> String? {
        guard let station = station(serving: line, in: stations), station.name != stations.first?.name else {
            return nil
        }
        return station.name
    }
}
