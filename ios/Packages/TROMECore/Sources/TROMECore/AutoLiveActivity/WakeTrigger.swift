import Foundation

/// A location service of iOS that can bring back a closed app with no GPS: the station areas, the significant-change
/// service (a coarse move) and visits. Only the Wake log names them: a walk build records which one brought a swiped
/// app back, and the app decides nothing on a coarse move or a visit.
public enum WakeTrigger: String, Sendable, CaseIterable {
    case region
    case coarseMove
    case visit

    /// Whether its first event after a launch tells that iOS launched the app for it. Not a coarse move: at each
    /// launch the app asks for the service again, and iOS first gives it the position that it kept, then a new fix,
    /// before or after the event that launched the app, so these are not told apart from a move.
    var canNameALaunch: Bool {
        self != .coarseMove
    }

    /// The name of the trigger in a Wake log line, with its article: "a coarse move".
    var name: String {
        switch self {
        case .region: "a region"
        case .coarseMove: "a coarse move"
        case .visit: "a visit"
        }
    }
}
