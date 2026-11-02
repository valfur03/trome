import Foundation

public struct DepartureGroup: Hashable, Identifiable, Sendable {
    public var line: TransitLine
    public var destination: String
    public var times: [Date]
    public var stationName: String?
    public var nextTrainIsOverAnHourAway: Bool
    /// The times of the trains that PRIM says are at the platform, on an RER line: they stay past their time
    /// (`Departure.standingTrainLimitSeconds`).
    public var timesHeldAtThePlatform: Set<Date>

    public init(
        line: TransitLine,
        destination: String,
        times: [Date],
        stationName: String? = nil,
        nextTrainIsOverAnHourAway: Bool = false,
        timesHeldAtThePlatform: Set<Date> = []
    ) {
        self.line = line
        self.destination = destination
        self.times = times
        self.stationName = stationName
        self.nextTrainIsOverAnHourAway = nextTrainIsOverAnHourAway
        self.timesHeldAtThePlatform = timesHeldAtThePlatform
    }

    public var id: String {
        "\(line.mode.rawValue)-\(line.name)-\(destination)"
    }

    public func upcomingTimes(after now: Date) -> [Date] {
        times.filter { time in
            timesHeldAtThePlatform.contains(time)
                ? time.addingTimeInterval(Departure.standingTrainLimitSeconds) > now
                : time > now.addingTimeInterval(-DepartureBoard.departedGraceSeconds)
        }
    }

    public func isShown(at now: Date) -> Bool {
        nextTrainIsOverAnHourAway || !upcomingTimes(after: now).isEmpty
    }
}
