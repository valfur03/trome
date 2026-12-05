import Foundation

/// Where the app chose the areas that iOS watches: the centre of the plan, the accuracy of the position it came from,
/// the radius of the area around the rider, and the station of the stop area.
/// The app keeps it across launches, as iOS keeps the areas: a launch by iOS then knows whether its position is far
/// from them.
struct RegionPlanKey: Codable, Equatable, Sendable {
    let center: Coordinate
    let stopStationId: String?
    let accuracyMeters: Double
    let areaRadiusMeters: Double
}

/// Whether a position chooses the stations to watch again, or keeps them.
///
/// A precise position (±100 m or better) chooses them again 100 m from the centre of the plan, and at any distance
/// from a plan that a rough position chose.
/// A rough one, such as the ±1000 m to ±3500 m coarse moves of iOS on a train, cannot say whether the phone left the
/// area of a plan: it chooses them again only when even its nearest edge is outside that area (the old stations are
/// then surely behind the rider), or when it is more precise than the position of the plan. Otherwise the plan stays:
/// a rough plan would drop good stations for a place that may be kilometres off.
/// The exit of the area around the rider is the exception: iOS then holds the phone outside it, so that area can wake
/// the app no more, and a plan that stays watches the same stations until the app is opened. After an exit, a position
/// that would keep the plan (a rough one, often the last place iOS saw before a ride underground) chooses the stations
/// around it again, with an area twice as wide as the old one, or as wide as its accuracy: the phone is then likely
/// inside, so the next exit can wake the app again.
/// A precise position near the centre keeps the plan after an exit too: the exit is older than the plan, which the
/// position of the stream chose while the app waited for iOS.
enum RegionReplanRules {
    enum Verdict: Equatable {
        /// Chooses the stations around `center`, with an area around the rider of `areaAtLeast` or more.
        case plan(center: Coordinate, accuracyMeters: Double, areaAtLeast: Double)
        /// Keeps the areas: the line of the Wake log says why.
        case keep(line: String)
    }

    static func verdict(
        position: Coordinate,
        accuracyMeters: Double,
        stopStationId: String?,
        plan: RegionPlanKey?,
        leftTheArea: Bool = false
    ) -> Verdict {
        let around = Verdict.plan(center: position, accuracyMeters: accuracyMeters, areaAtLeast: accuracyMeters)
        guard let plan else { return around }
        guard accuracyMeters >= 0 else {
            return .keep(line: "No new areas: the position has no accuracy")
        }
        let distance = plan.center.distance(to: position)
        let replanDistance = StationRegionPlan.replanDistanceMeters
        if isPrecise(accuracyMeters) {
            if distance >= replanDistance || !isPrecise(plan.accuracyMeters) {
                return around
            }
        } else if distance - accuracyMeters > plan.areaRadiusMeters
            || (accuracyMeters < plan.accuracyMeters && distance >= replanDistance) {
            return around
        }
        if leftTheArea && !isPrecise(accuracyMeters) {
            return .plan(
                center: position,
                accuracyMeters: accuracyMeters,
                areaAtLeast: max(distance + 2 * plan.areaRadiusMeters, accuracyMeters)
            )
        }
        if plan.stopStationId != stopStationId {
            return .plan(center: plan.center, accuracyMeters: plan.accuracyMeters, areaAtLeast: plan.areaRadiusMeters)
        }
        return .keep(line: keptLine(accuracyMeters: accuracyMeters, distance: distance, plan: plan))
    }

    private static func isPrecise(_ accuracyMeters: Double) -> Bool {
        (0...AutoLiveActivityRules.maximumAccuracyMeters).contains(accuracyMeters)
    }

    private static func keptLine(accuracyMeters: Double, distance: Double, plan: RegionPlanKey) -> String {
        guard !isPrecise(accuracyMeters) else {
            return """
                No new areas: the position is \(Int(distance)) m from where the last ones were chosen \
                (needs \(Int(StationRegionPlan.replanDistanceMeters)) m)
                """
        }
        return """
            No new areas: the position is ±\(Int(accuracyMeters)) m and \(Int(distance)) m from where the last ones \
            were chosen (±\(Int(plan.accuracyMeters)) m), so the phone may still be in their area of \
            \(Int(plan.areaRadiusMeters)) m
            """
    }
}
