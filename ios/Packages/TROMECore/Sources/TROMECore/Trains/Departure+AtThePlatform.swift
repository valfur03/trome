import Foundation

/// An RER train that PRIM says is at the platform stays shown as "At the platform" after its expected time, until
/// PRIM drops it or its flag, and at most `standingTrainLimitSeconds` after that time.
///
/// Why: PRIM flags an RER train at the stop only once it is there, sets its expected departure 20 s after its
/// arrival, and its answer is up to about 24 s old when the app gets it. So the train is often past its time when
/// the flag arrives, and a rule that hides a train at its time would never show the train that stands on the
/// platform: the one a rider runs for.
/// Metro answers keep the flag long after the train left (23 minutes in one real answer), so a metro train still
/// goes at its time.
extension Departure {
    /// The longest an RER train flagged at the platform stays shown past its expected time.
    /// In a recording at a busy hour, PRIM kept the flag 33 to 40 s past the time for most trains, and almost
    /// 3 minutes for one whose position report had stopped. 60 s keeps the usual ones through the age of the answer
    /// and the 30 s between two calls, and cuts a train that left but stays flagged. It is a guess from a few
    /// trains, which the walk record checks (`PRIMWalkRecord`).
    public static let standingTrainLimitSeconds: TimeInterval = 60

    /// Whether the train stays shown past its time while PRIM says it is at the platform: RER trains only.
    var isHeldAtThePlatform: Bool {
        line.mode == .rer && isAtStop
    }

    /// The moment when the Live Activity stops showing the train: its time, or, for a train held at the platform,
    /// its time plus the limit.
    var leavesTheLiveActivityAt: Date {
        isHeldAtThePlatform ? time.addingTimeInterval(Self.standingTrainLimitSeconds) : time
    }

    func isShownOnTheLiveActivity(at now: Date) -> Bool {
        leavesTheLiveActivityAt > now
    }

    /// The train as the Live Activity draws it at `now` from an answer that PRIM gave at `answeredAt`.
    /// An RER train at the platform at its time (it arrived before it), in an answer given before that time, counts
    /// as flagged once its time has passed: PRIM flags a train only once it stands there, so that answer could not
    /// flag it yet. It stays until a newer answer says whether it is still there, and at most to the limit.
    /// Why: else it goes at its time, then comes back with the flag of the next answer a few seconds later.
    func asDrawn(at now: Date, fromAnAnswerOf answeredAt: Date) -> Departure {
        guard line.mode == .rer, !isAtStop, answeredAt < time, time <= now,
              let arrivalTime, arrivalTime < time
        else { return self }
        var drawn = self
        drawn.isAtStop = true
        return drawn
    }
}

extension LineDirection.Train {
    /// The end of the hold of an RER train shown at the platform: the moment when it goes from the page if PRIM still
    /// says it is there. Nil for a train that goes at its time.
    /// A shown train only knows its status, not PRIM's flag: a train at the platform before its time may only be
    /// between its arrival and its departure, so its end counts only as a moment to draw the page again.
    func endOfTheHoldAtThePlatform(on mode: TransitMode) -> Date? {
        guard mode == .rer, status == .atPlatform else { return nil }
        return time.addingTimeInterval(Departure.standingTrainLimitSeconds)
    }

    /// When the train leaves a page drawn at `now`: its time, or, for a train still on the page past its time (only
    /// a train held at the platform is), the end of its hold.
    func leavesTheLiveActivityAt(on mode: TransitMode, now: Date) -> Date {
        guard time <= now, let end = endOfTheHoldAtThePlatform(on: mode) else { return time }
        return end
    }
}
