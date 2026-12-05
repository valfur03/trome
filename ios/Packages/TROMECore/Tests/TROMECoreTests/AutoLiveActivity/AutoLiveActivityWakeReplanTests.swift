import Foundation
import Testing
@testable import TROMECore

/// Every wake by a coarse move or a visit looks at the plan of the areas, and the record says what it chose: iOS woke
/// the app far from home with a position, and the app watched the stations of home still.
extension AutoLiveActivityModelTests {
    /// The lines of the areas in the Wake log, newest first.
    private var regionLines: [String] {
        wakeLog.entries.filter { $0.kind == .regions }.map(\.text)
    }

    // The second wake of each test is half a meter farther, so that the Wake log writes the whole number of meters.

    @Test func aWakeFarFromThePlanWatchesTheStationsAroundThePhone() async {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)
        await wake(model, by: triggers, coarseMove(2_000, accuracy: 20))
        let plans = watcher.watched.count

        await wake(model, by: triggers, visit(2_150.5, accuracy: 30, arrivedSecondsAgo: 60))

        #expect(watcher.watched.count == plans + 1)
        #expect(regionLines.first?.hasPrefix("Watching ") == true)
        #expect(model.plannedRegions?.center == north(of: Places.stationA, meters: 2_150.5))
    }

    @Test func aWakeNearThePlanSaysThatItKeepsIt() async {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)
        await wake(model, by: triggers, coarseMove(2_000, accuracy: 20))
        let plans = watcher.watched.count

        await wake(model, by: triggers, visit(2_060.5, accuracy: 30, arrivedSecondsAgo: 60))

        #expect(watcher.watched.count == plans)
        #expect(regionLines.first?.hasPrefix("No new areas: the position is 60 m from where") == true)
    }

    @Test func aRoughWakeThatMayStillBeInTheAreaKeepsAPrecisePlanAndSaysWhy() async throws {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)
        await wake(model, by: triggers, coarseMove(2_000, accuracy: 20))
        let area = try #require(model.plannedRegions?.areaRadiusMeters)

        await wake(model, by: triggers, coarseMove(2_500.5, accuracy: 1_000))

        #expect(regionLines.first == """
            No new areas: the position is ±1000 m and 500 m from where the last ones were chosen (±20 m), so the \
            phone may still be in their area of \(Int(area)) m
            """)
    }

    @Test func aWakeWithAnOldPositionAndNoNewOneSaysThatItKeepsThePlan() async {
        let triggers = StubWakeTriggers()
        let model = makeModel(wakeTriggers: triggers)
        await wake(model, by: triggers, coarseMove(2_000, accuracy: 20))
        gps.givesACurrentFix = false

        await wake(model, by: triggers, coarseMove(5_000, accuracy: 20, secondsOld: 300))

        #expect(regionLines.first == "No new areas: the position is 300 s old (needs 120 s)")
    }

    /// iOS keeps the areas across launches, and launches the app for a wake: the plan must be known then, or every
    /// launch would choose the stations again from any rough position.
    @Test func aLaunchByIOSKnowsWhereThePlanWasChosen() async {
        let firstRun = StubWakeTriggers()
        let model = makeModel(wakeTriggers: firstRun)
        await wake(model, by: firstRun, coarseMove(2_000, accuracy: 20))
        let plans = watcher.watched.count

        let launch = StubWakeTriggers()
        let launched = makeModel(wakeTriggers: launch)
        await wake(launched, by: launch, coarseMove(2_500.5, accuracy: 1_000))

        #expect(watcher.watched.count == plans)
        #expect(regionLines.first?.hasPrefix("No new areas: the position is ±1000 m and 500 m from where") == true)
        withExtendedLifetime(model) {}
    }
}
