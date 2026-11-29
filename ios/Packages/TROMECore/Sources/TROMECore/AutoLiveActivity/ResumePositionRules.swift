import Foundation

enum ResumePositionRules {
    static let maximumWait: Duration = .seconds(5)
    static let maximumFallbackAge = AutoLiveActivityRules.maximumMonitoredPositionAge

    static func usesWithoutWaiting(
        _ held: PositionFix?,
        now: Date,
        trust: TimeInterval = AutoLiveActivityRules.maximumPositionAge
    ) -> Bool {
        held.map { AutoLiveActivityRules.trusts($0, now: now, maximumAge: trust) } ?? false
    }

    static func position(fresh: PositionFix?, held: PositionFix?, now: Date) -> PositionFix? {
        [fresh, held].lazy.compactMap { $0 }.first {
            AutoLiveActivityRules.trusts($0, now: now, maximumAge: maximumFallbackAge)
        }
    }
}
