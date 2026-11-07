import Foundation

/// What iOS answered when the app asked it to show a Live Activity: the wake log writes it after the line that says
/// the app decided to start, so that a start that iOS refused never reads as a Live Activity on the screen.
public enum LiveActivityShowAnswer: Equatable, Sendable {
    /// iOS took the request: the Live Activity of this id.
    case shown(activityID: String)
    /// iOS refused the request, with the reason that it gives (`ActivityAuthorizationError`, such as `denied`).
    case refused(reason: String)
    /// The request failed with another error: its domain and code.
    case failed(reason: String)
    /// The app found Live Activities off in Settings, and did not ask.
    case notAsked

    /// A reason as iOS gives it, cut so that a line of the wake log stays short.
    static let maximumReasonLength = 60

    func line(at station: Station) -> String {
        switch self {
        case .shown:
            "iOS shows the Live Activity: \(station.name)"
        case .refused(let reason):
            "iOS refused the Live Activity: \(station.name) (\(Self.cut(reason)))"
        case .failed(let reason):
            "iOS failed to show the Live Activity: \(station.name) (\(Self.cut(reason)))"
        case .notAsked:
            "iOS not asked for the Live Activity: \(station.name) (Live Activities are off in Settings)"
        }
    }

    static func cut(_ reason: String) -> String {
        reason.count > maximumReasonLength ? String(reason.prefix(maximumReasonLength - 1)) + "…" : reason
    }
}

/// A refusal or a failure of the request to iOS, as the app's adapter reads it from the error of ActivityKit.
public struct LiveActivityRequestError: Error, Equatable, Sendable {
    /// True for an error of authorization, where iOS names why it refused; false for any other error.
    public let isRefusal: Bool
    public let reason: String

    public init(isRefusal: Bool, reason: String) {
        self.isRefusal = isRefusal
        self.reason = reason
    }
}

/// The state in which iOS holds a Live Activity (`ActivityState`). The app cannot see the screen: Apple documents
/// `active` and `stale` as visible, `pending` as not yet visible, `ended` as still on the lock screen with no more
/// updates, and `dismissed` as removed from the screen.
public enum LiveActivityHeldState: Equatable, Sendable {
    case pending
    case active
    case stale
    case ended
    case dismissed
    /// A state that this build does not know, as iOS names it.
    case unknown(String)

    var summary: String {
        switch self {
        case .pending: "not on screen yet (iOS: pending)"
        case .active: "on screen (iOS: active)"
        case .stale: "on screen, marked out of date (iOS: stale)"
        case .ended: "ended, still on the lock screen (iOS: ended)"
        case .dismissed: "not on screen (iOS: dismissed)"
        case .unknown(let name): "unknown (iOS: \(LiveActivityShowAnswer.cut(name)))"
        }
    }

    var isOnScreen: Bool {
        self == .active || self == .stale || self == .ended
    }
}

/// The line written a few seconds after a start that iOS took, or that the server said Apple took: the state in which
/// iOS then holds the Live Activity, so that "asked and accepted but never on screen" reads apart from "on screen".
struct LiveActivityShowCheck: Equatable, Sendable {
    enum Start: Equatable, Sendable {
        /// The app's own request: the Live Activity of this id.
        case app(activityID: String)
        /// The server's push: the Live Activities that iOS held before the ask, so that a new one is the push's.
        case server(heldBefore: Set<String>)
    }

    /// Long enough for iOS to draw a Live Activity that it took, short enough for a woken app to still run.
    static let delay: Duration = .seconds(5)

    let station: Station
    let start: Start
    let askedAt: Date

    /// The check of the server's start goes with the lines of the silent start, the app's with its decisions.
    var kind: WakeLogEntry.Kind {
        guard case .server = start else { return .decision }
        return .silentStart
    }

    func line(held: [String: LiveActivityHeldState], activitiesAreEnabled: Bool, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(askedAt).rounded())
        let after = switch start {
        case .app: "\(seconds) s after the start"
        case .server: "\(seconds) s after the server's start"
        }
        let state = self.state(in: held)
        let off = activitiesAreEnabled || state?.isOnScreen == true ? "" : ", Live Activities are off in Settings"
        return "Live Activity of \(station.name), \(after): \(state?.summary ?? "none in iOS")\(off)"
    }

    private func state(in held: [String: LiveActivityHeldState]) -> LiveActivityHeldState? {
        switch start {
        case .app(let id):
            held[id]
        case .server(let before):
            held.filter { !before.contains($0.key) }.min { $0.key < $1.key }?.value
        }
    }
}
