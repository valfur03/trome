import Foundation

/// A report of iOS on the end of a run of the app, as MetricKit gives it to a walk build (`MetricKitEndReports`).
/// Why: with no report, the record cannot tell a swipe from an end by iOS. A crash, a watchdog and an app over its
/// memory limit come one by one, soon after they happen; an end for the memory of the phone (the most common end of a
/// suspended app) comes only as a count, in the report of a whole day.
public enum IOSEndReport: Equatable, Sendable {
    /// A crash, with how iOS counts it (a watchdog, a background task past its time), when it says.
    case crash(EndReason?, at: Date, build: String)
    /// iOS ended the app as it went past its own memory limit.
    case memoryLimit(at: Date, build: String)
    /// The ends of the app that iOS counted over a day, in the background and on screen.
    case day(DateInterval, background: [EndReason: Int], onScreen: [EndReason: Int])

    /// How iOS counts an end of the app, in MetricKit's words.
    public enum EndReason: CaseIterable, Sendable {
        /// The app exited, or iOS ended it gracefully.
        case normal
        case memoryLimit
        case highCPU
        /// iOS ended the app in the background to free memory for the phone.
        case memoryPressure
        case badAccess
        case abnormal
        case illegalInstruction
        case watchdog
        case fileLock
        case taskTimeout

        var name: String {
            switch self {
            case .normal: "normal"
            case .memoryLimit: "memory limit"
            case .highCPU: "high CPU"
            case .memoryPressure: "memory pressure"
            case .badAccess: "bad access"
            case .abnormal: "abnormal"
            case .illegalInstruction: "illegal instruction"
            case .watchdog: "watchdog"
            case .fileLock: "locked file"
            case .taskTimeout: "background task past its time"
            }
        }
    }

    func line(now: Date, timeZone: TimeZone) -> String {
        let clock = WakeLogClock(timeZone: timeZone)
        switch self {
        case let .crash(reason, at, build):
            let kind = reason.map { "crash (\($0.name))" } ?? "crash"
            return "iOS report: \(kind) at \(clock.time(at, now: now)), build \(build)"
        case let .memoryLimit(at, build):
            return "iOS report: over its memory limit at \(clock.time(at, now: now)), build \(build)"
        case let .day(interval, background, onScreen):
            let span = "\(clock.time(interval.start, now: now)) to \(clock.time(interval.end, now: now))"
            return "iOS report of the ends, \(span): in the background \(Self.counts(background)); "
                + "on screen \(Self.counts(onScreen))"
        }
    }

    /// "memory pressure 6, normal 1", in the order of `EndReason`, or "none".
    private static func counts(_ counts: [EndReason: Int]) -> String {
        let named = EndReason.allCases.compactMap { reason in
            counts[reason].flatMap { $0 > 0 ? "\(reason.name) \($0)" : nil }
        }
        return named.isEmpty ? "none" : named.joined(separator: ", ")
    }
}
