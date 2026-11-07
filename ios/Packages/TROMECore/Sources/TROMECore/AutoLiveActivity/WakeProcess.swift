import Foundation

/// What a walk cannot see from the times alone: whether iOS launched the app for an event of a watched area, or the
/// event came to a process that was already running (resumed from a suspension, or kept running by the location).
/// A fresh launch is the first event of the process, at most `freshLaunchWindow` after its start: an app that the
/// rider opened and that gets its first event later is told as already running.
public struct WakeProcess: Sendable {
    public static let freshLaunchWindow: TimeInterval = 30

    private let launchedAt: Date
    private var events = 0

    public init(launchedAt: Date) {
        self.launchedAt = launchedAt
    }

    /// The part of a wake line that says it, counting this event as one more of the process.
    public mutating func line(now: Date) -> String {
        let isFresh = isFreshLaunch(now: now)
        events += 1
        let seconds = max(0, now.timeIntervalSince(launchedAt))
        if isFresh {
            return "fresh launch, \(Int(seconds)) s ago"
        }
        return "app already running for \(Self.duration(seconds))"
    }

    /// The part of a wake line for an event that cannot tell the launch: it does not count, so the next event can
    /// still read as the fresh launch. "3 s after the launch" in the window of a fresh launch, else as `line(now:)`.
    public func uncountedLine(now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(launchedAt))
        if isFreshLaunch(now: now) {
            return "\(Int(seconds)) s after the launch"
        }
        return "app already running for \(Self.duration(seconds))"
    }

    /// Whether an event at `now` is the one that iOS launched the app for.
    func isFreshLaunch(now: Date) -> Bool {
        events == 0 && max(0, now.timeIntervalSince(launchedAt)) <= Self.freshLaunchWindow
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds)
        if whole < 120 {
            return "\(whole) s"
        }
        if whole < 7_200 {
            return "\(whole / 60) min"
        }
        return "\(whole / 3_600) h \(String(format: "%02d", whole % 3_600 / 60)) min"
    }
}
