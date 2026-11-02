import Foundation

/// The trains that the Live Activity keeps at the platform past their time (RER only), followed from one refresh to
/// the next, so that the record says how long each stayed and why it went: the limit of
/// `Departure.standingTrainLimitSeconds` is a guess from a few trains, and a walk checks it.
extension PRIMWalkRecord {
    /// An RER train that PRIM says is at the platform, as the last answer of its stop gave it.
    struct HeldTrain: Equatable, Sendable {
        let station: String
        let stop: String
        let journey: String
        var time: Date
        var entryLine: String
        /// The refresh of the last answer that said it is at the platform.
        var lastSaidAt: Date
    }

    private struct Seen {
        let station: String
        let stop: String
        let departure: Departure
        let entryLine: String
    }

    /// The trains still held after this refresh, and, for each station, the group of the held trains that went.
    /// A train goes when an answer of its stop no longer has its entry, or no longer says it is at the platform, or
    /// at the limit; a train whose stop is not asked again goes at the limit.
    /// The seconds that it stayed count from its time in the last answer that had it, to the moment the app stopped
    /// showing it.
    static func heldTrains(
        after held: [HeldTrain],
        answers: [PRIMDeparturesProvider.Answer],
        at stations: [Station],
        now: Date,
        timeZone: TimeZone = .current
    ) -> (held: [HeldTrain], groups: [Group]) {
        let (answeredStops, seen) = seenTrains(in: answers, at: stations, now: now, timeZone: timeZone)
        var wentLines: [String: [String]] = [:]
        for train in held {
            let latest = seen[train.journey]
            if let latest, latest.departure.isHeldAtThePlatform, latest.departure.isShownOnTheLiveActivity(at: now) {
                continue
            }
            let isAnswered = answeredStops.contains(train.stop)
            let time = latest?.departure.time ?? train.time
            guard isAnswered || now >= limit(of: time) else { continue }
            let prim = !isAnswered ? "no new answer of its stop"
                : latest == nil ? "entry dropped"
                : latest?.departure.isAtStop == true ? "still at the platform" : "flag gone"
            let stayed = Int(min(now, limit(of: time)).timeIntervalSince(time).rounded(.down))
            guard stayed > 0 else { continue }
            let reason = now < limit(of: time) ? prim
                : "the \(Int(Departure.standingTrainLimitSeconds)) s limit"
                    + (prim == "still at the platform" ? "" : ", PRIM then: \(prim)")
            let lastSaid = Int(train.lastSaidAt.timeIntervalSince(train.time).rounded(.down))
            wentLines[train.station, default: []].append(
                "\(latest?.entryLine ?? train.entryLine) | stayed \(stayed) s past its time, went: \(reason)"
                    + " | last said at the platform \(lastSaid) s past its time"
            )
        }

        let stillHeld = held.filter { train in
            !answeredStops.contains(train.stop) && now < limit(of: train.time)
        }
        let nowHeld = seen.sorted { $0.key < $1.key }.compactMap { journey, item -> HeldTrain? in
            guard item.departure.isHeldAtThePlatform, item.departure.isShownOnTheLiveActivity(at: now) else {
                return nil
            }
            return HeldTrain(
                station: item.station, stop: item.stop, journey: journey,
                time: item.departure.time, entryLine: item.entryLine, lastSaidAt: now
            )
        }
        let groups = stations.compactMap { station -> Group? in
            guard let lines = wentLines[station.name] else { return nil }
            return Group(.held, at: station.name, lines: lines)
        }
        return (stillHeld + nowHeld, groups)
    }

    /// The stops that answered, and the RER trains that the app keeps from their answers, by journey.
    private static func seenTrains(
        in answers: [PRIMDeparturesProvider.Answer],
        at stations: [Station],
        now: Date,
        timeZone: TimeZone
    ) -> (answeredStops: Set<String>, seen: [String: Seen]) {
        let calls = PRIMAnswerLog.calls(of: answers, at: stations, now: now, timeZone: timeZone)
        var answeredStops: Set<String> = []
        var seen: [String: Seen] = [:]
        for (answer, call) in zip(answers, calls) {
            guard case .success = answer.visits else { continue }
            let stop = answer.stopRequest.monitoringRef
            answeredStops.insert(stop)
            for entry in call.entries {
                guard case .kept(let departure) = entry.outcome, departure.line.mode == .rer,
                      let station = station(serving: departure.line, in: stations) else { continue }
                seen[journey(of: entry.visit)] = Seen(
                    station: station.name, stop: stop, departure: departure, entryLine: entry.lines.first ?? ""
                )
            }
        }
        return (answeredStops, seen)
    }

    private static func limit(of time: Date) -> Date {
        time.addingTimeInterval(Departure.standingTrainLimitSeconds)
    }

    private static func journey(of visit: MonitoredVisit) -> String {
        visit.journeyRef ?? visit.itemIdentifier ?? "\(visit.lineRef)-\(visit.destinationName)"
    }

    private static func station(serving line: TransitLine, in stations: [Station]) -> Station? {
        stations.first { $0.lines.contains { $0.mode == line.mode && $0.name == line.name } }
    }
}
