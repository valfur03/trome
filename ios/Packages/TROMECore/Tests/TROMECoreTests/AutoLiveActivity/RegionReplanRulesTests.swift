import Foundation
import Testing
@testable import TROMECore

/// When a wake chooses the stations to watch again, and when a rough position keeps a good plan.
@Suite(.bounded)
struct RegionReplanRulesTests {
    private let home = Coordinate(48.8000, 2.4000)

    /// A point due north of `coordinate`, at a whole number of meters as the Wake log writes it.
    private func north(of coordinate: Coordinate, meters: Double) -> Coordinate {
        Coordinate(coordinate.latitude + (meters + 0.5) / 6_371_000 * 180 / .pi, coordinate.longitude)
    }

    private func plan(at center: Coordinate, accuracy: Double, area: Double, stop: String? = nil) -> RegionPlanKey {
        RegionPlanKey(center: center, stopStationId: stop, accuracyMeters: accuracy, areaRadiusMeters: area)
    }

    private func verdict(
        _ meters: Double,
        accuracy: Double,
        from plan: RegionPlanKey,
        stop: String? = nil,
        leftTheArea: Bool = false
    ) -> RegionReplanRules.Verdict {
        RegionReplanRules.verdict(
            position: north(of: plan.center, meters: meters),
            accuracyMeters: accuracy,
            stopStationId: stop,
            plan: plan,
            leftTheArea: leftTheArea
        )
    }

    private func isAPlan(_ verdict: RegionReplanRules.Verdict) -> Bool {
        if case .plan = verdict { return true }
        return false
    }

    // MARK: Criterion 1: a position that the app trusts plans again at 100 m

    @Test func aPrecisePositionChoosesTheStationsAgain100MetersFromThePlan() {
        let precisePlan = plan(at: home, accuracy: 25, area: 1_500)

        #expect(isAPlan(verdict(101, accuracy: 30, from: precisePlan)))
        #expect(verdict(60, accuracy: 30, from: precisePlan) == .keep(line: """
            No new areas: the position is 60 m from where the last ones were chosen (needs 100 m)
            """))
    }

    @Test func aWakeWithNoPlanYetChoosesTheStationsAroundThePhoneWithAnAreaAsWideAsItsAccuracy() {
        let verdict = RegionReplanRules.verdict(position: home, accuracyMeters: 2_000, stopStationId: nil, plan: nil)

        #expect(verdict == .plan(center: home, accuracyMeters: 2_000, areaAtLeast: 2_000))
    }

    @Test func aNewStopAreaKeepsTheCentreOfThePlan() {
        let precisePlan = plan(at: home, accuracy: 25, area: 1_500)

        #expect(verdict(20, accuracy: 10, from: precisePlan, stop: "a")
            == .plan(center: home, accuracyMeters: 25, areaAtLeast: 1_500))
    }

    // MARK: Criterion 2: a rough position never replaces a good plan with a worse one

    @Test func aRoughPositionThatMayStillBeInTheAreaKeepsAPrecisePlanAndSaysWhy() {
        let precisePlan = plan(at: home, accuracy: 28, area: 4_086)

        #expect(verdict(3_127, accuracy: 1_513, from: precisePlan) == .keep(line: """
            No new areas: the position is ±1513 m and 3127 m from where the last ones were chosen (±28 m), so the \
            phone may still be in their area of 4086 m
            """))
    }

    @Test func aRoughPositionWhoseNearestEdgeIsOutsideTheAreaChoosesTheStationsAgain() {
        let precisePlan = plan(at: home, accuracy: 28, area: 4_086)

        #expect(isAPlan(verdict(4_086 + 1_000 + 10, accuracy: 1_000, from: precisePlan)))
        #expect(!isAPlan(verdict(4_086 + 1_000 - 10, accuracy: 1_000, from: precisePlan)))
    }

    @Test func aPositionMorePreciseThanARoughPlanChoosesTheStationsAgain() {
        let roughPlan = plan(at: home, accuracy: 3_222, area: 3_222)

        #expect(isAPlan(verdict(150, accuracy: 2_000, from: roughPlan)))
        #expect(isAPlan(verdict(20, accuracy: 60, from: roughPlan)), "a precise position at any distance")
        #expect(!isAPlan(verdict(150, accuracy: 3_500, from: roughPlan)))
    }

    /// The first break of the rough exits: iOS gave the exit of the area around the rider with the last place that it
    /// saw, the very place of the plan. The area then holds the phone outside it, so a kept plan could never wake the
    /// app again.
    @Test func aRoughExitAtThePlaceOfThePlanChoosesTheStationsAgainWithAWiderArea() {
        let roughPlan = plan(at: home, accuracy: 2_000, area: 2_000)

        let exit = RegionReplanRules.verdict(
            position: home,
            accuracyMeters: 2_000,
            stopStationId: nil,
            plan: roughPlan,
            leftTheArea: true
        )

        #expect(exit == .plan(center: home, accuracyMeters: 2_000, areaAtLeast: 4_000))
        #expect(!isAPlan(verdict(0, accuracy: 2_000, from: roughPlan)), "the same place with no exit keeps it")
    }

    @Test func aPreciseExitNearThePlanKeepsIt() {
        let precisePlan = plan(at: home, accuracy: 10, area: 1_500)

        #expect(!isAPlan(verdict(40, accuracy: 10, from: precisePlan, leftTheArea: true)))
    }

    // MARK: Criterion 3: the wakes of a day of the walks, as the record gives them

    /// One wake of the record: how far from the centre of the plan iOS put the phone, and how precisely.
    private struct Wake {
        let time: String
        let accuracy: Double
        let meters: Double
        /// The area of the plan that the wake chooses, from the stations around it in the record; nil for a wake that
        /// should keep the plan.
        let newArea: Double?
    }

    /// A ride across the city in the morning and back at night. The plan starts from a precise position at
    /// 07:53:21 near home (its area of 4086 m comes from the stations around it).
    /// The rough positions on the train keep it while they may still be in its area; the first one surely outside
    /// chooses the stations again, and each more precise one after it too.
    /// At 08:35:11 the app was awake far from home with a precise position: it now watches the stations there.
    private static let record: [Wake] = [
        // Each rough position may still be in the area of 4086 m around home: they keep it.
        Wake(time: "07:58:25", accuracy: 1_513, meters: 3_127, newArea: nil),
        Wake(time: "08:03:27", accuracy: 1_000, meters: 4_236, newArea: nil),
        Wake(time: "08:08:42", accuracy: 2_251, meters: 5_962, newArea: nil),
        // 9558 - 3222 m is past the area: the stations around home are surely behind.
        Wake(time: "08:13:42", accuracy: 3_222, meters: 9_558, newArea: 3_222),
        // More precise than ±3222 m.
        Wake(time: "08:18:42", accuracy: 2_000, meters: 3_313, newArea: 2_000),
        // 7076 - 2526 m is past the area of 2000 m.
        Wake(time: "08:23:42", accuracy: 2_526, meters: 7_076, newArea: 4_116),
        // Precise over a rough plan; the record names the same nearest station as at 08:23:42, so 0 m here.
        Wake(time: "08:35:11", accuracy: 60, meters: 0, newArea: 4_116),
        // May still be in the area of 4116 m around the precise plan.
        Wake(time: "18:04:58", accuracy: 2_409, meters: 2_818, newArea: nil),
        // 7642 - 3502 m is past the area of 4116 m, by 24 m.
        Wake(time: "18:10:02", accuracy: 3_502, meters: 7_642, newArea: 3_502),
        // More precise than ±3502 m.
        Wake(time: "18:15:11", accuracy: 1_000, meters: 1_167, newArea: 1_000),
    ]

    @Test func theWakesOfARideAcrossTheCityRenewThePlanOnlyWhereTheRecordSaysTheStationsAreSurelyBehind() {
        var current = plan(at: home, accuracy: 28, area: 4_086)
        var outcomes: [String] = []
        for wake in Self.record {
            let position = north(of: current.center, meters: wake.meters)
            let verdict = RegionReplanRules.verdict(
                position: position,
                accuracyMeters: wake.accuracy,
                stopStationId: nil,
                plan: current
            )
            switch verdict {
            case .plan(let center, let accuracy, _):
                outcomes.append("\(wake.time) renews")
                current = plan(at: center, accuracy: accuracy, area: wake.newArea ?? 0)
            case .keep(let line):
                outcomes.append("\(wake.time) keeps")
                #expect(line.hasPrefix("No new areas: the position is ±\(Int(wake.accuracy)) m and "))
            }
        }

        #expect(outcomes == [
            "07:58:25 keeps", "08:03:27 keeps", "08:08:42 keeps", "08:13:42 renews", "08:18:42 renews",
            "08:23:42 renews", "08:35:11 renews", "18:04:58 keeps", "18:10:02 renews", "18:15:11 renews",
        ])
    }
}
