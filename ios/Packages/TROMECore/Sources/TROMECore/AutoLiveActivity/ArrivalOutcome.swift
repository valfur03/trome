import Foundation

enum ArrivalOutcome: Equatable, Sendable {
    /// The app was in the background: the silent start then asks the server, and no notification comes.
    case arrivedInTheBackground(Station)
    case started(Station)
    case switched(Station)
    case liveActivitiesOff(Station)
    case waitsForTheApp(Station)
    case automaticStartOff(Station)
    case paused(Station, until: Date)
    case alreadyShown(Station)
    case alreadyArrived(Station)
    case left(Station)
    case noStationNear(NearbyStation?)

    /// The station that the outcome is about, if any.
    var station: Station? {
        switch self {
        case .arrivedInTheBackground(let station), .started(let station), .switched(let station),
             .liveActivitiesOff(let station),
             .waitsForTheApp(let station), .automaticStartOff(let station), .paused(let station, _),
             .alreadyShown(let station), .alreadyArrived(let station), .left(let station):
            station
        case .noStationNear:
            nil
        }
    }

    /// A start, a switch or an ask to the server: each one is a new event, never a repeat of the one before.
    var acts: Bool {
        switch self {
        case .started, .switched, .arrivedInTheBackground: true
        default: false
        }
    }

    var logKey: String {
        guard case .noStationNear(let nearest) = self else { return summary }
        return "noStationNear:\(nearest?.station.id ?? "")"
    }

    var summary: String {
        let arrivalRadius = Int(AutoLiveActivityRules.arrivalRadiusMeters)
        let stopRadius = Int(AutoLiveActivityRules.stopRadiusMeters)
        return switch self {
        case .arrivedInTheBackground(let station):
            "Arrived in the background: \(station.name)"
        case .started(let station):
            "Asks iOS to show the Live Activity: \(station.name)"
        case .switched(let station):
            "Live Activity switched to \(station.name)"
        case .liveActivitiesOff(let station):
            "No start at \(station.name): Live Activities are off in Settings"
        case .waitsForTheApp(let station):
            "Waits at \(station.name): a system popup covers the app"
        case .automaticStartOff(let station):
            "No start at \(station.name): automatic start is snoozed or off"
        case .paused(let station, let end):
            "No start at \(station.name): paused until \(end.formatted(date: .omitted, time: .shortened))"
        case .alreadyShown(let station):
            "No start at \(station.name): its Live Activity shows"
        case .alreadyArrived(let station):
            "No start at \(station.name): same arrival as before, until you leave its \(stopRadius) m area"
        case .left(let station):
            "Left \(station.name): iOS says the phone left its \(stopRadius) m area"
        case .noStationNear(let nearest?):
            "No station within \(arrivalRadius) m: nearest is \(nearest.station.name), \(Int(nearest.distanceMeters)) m"
        case .noStationNear(nil):
            "No station within \(arrivalRadius) m"
        }
    }
}
