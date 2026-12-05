import Foundation
import Testing
@testable import TROMECore

extension AutoLiveActivityModelTests {
    private var decisions: [String] {
        wakeLog.entries.filter { $0.kind == .decision }.map(\.text)
    }

    @Test func logsTheArrivalOfARegionWake() async {
        let model = makeModel()

        await wake(model, at: Places.fiftyMetersFromA)

        #expect(decisions == ["Arrived in the background: Station A"])
        #expect(wakeLog.entries.contains { $0.kind == .regions })
    }

    @Test func logsWhyASecondWakeAtTheSameStationStartsNothing() async {
        let model = makeModel()
        await wake(model, at: Places.fiftyMetersFromA)

        await wake(model, at: Places.fiftyMetersFromA)

        #expect(arrivalsWithNoStart == [Places.stationA.name])
        #expect(decisions.first?.hasPrefix("No start at Station A: same arrival as before") == true)
    }

    @Test func logsAWakeWithAPositionTooOldToDecide() async {
        let model = makeModel()
        let old = PositionFix(coordinate: Places.fiftyMetersFromA, accuracyMeters: 10, timestamp: clock.now - 600)

        await model.handleRegionEvent(.left(regionId: "refresh"), lastKnownFix: old)

        #expect(decisions == ["No decision and no new areas: the last position is 600 s old"])
    }

    @Test func logsAWakeWithAPositionTooRoughToTrust() async {
        let model = makeModel()
        let rough = PositionFix(coordinate: Places.fiftyMetersFromA, accuracyMeters: 400, timestamp: clock.now - 30)

        await model.handleRegionEvent(.left(regionId: "refresh"), lastKnownFix: rough)

        #expect(decisions == ["No decision: position not trusted, ±400 m and 30 s old (needs ±100 m and 120 s)"])
        #expect(arrivalsWithNoStart.isEmpty)
    }

    /// After a ride underground, iOS gave the exit of the area around the rider twice with the last place it saw
    /// (±2000 m): the second exit chooses the stations again with an area twice as wide, so that the phone is likely
    /// inside it and its next exit can still wake the app. The first ride of the walks kept the plan there, and iOS
    /// never woke the app by that area again.
    @Test func aSecondRoughExitAtTheSamePlaceWatchesAWiderArea() async {
        let model = makeModel()
        let firstRough = PositionFix(coordinate: Places.stationA.coordinate, accuracyMeters: 2000, timestamp: clock.now)
        await model.handleRegionEvent(.left(regionId: "refresh"), lastKnownFix: firstRough)
        let nearby = PositionFix(coordinate: Places.fiftyMetersFromA, accuracyMeters: 2000, timestamp: clock.now)

        await model.handleRegionEvent(.left(regionId: "refresh"), lastKnownFix: nearby)

        let regionLines = wakeLog.entries.filter { $0.kind == .regions }.map(\.text)
        #expect(regionLines.count == 2)
        #expect(regionLines.last?.hasSuffix("; area around you 2000 m") == true)
        #expect(regionLines.first?.hasSuffix("; area around you 4050 m") == true)
    }

    /// The keeper gives a position each second while a Live Activity shows: only a wake writes the line.
    @Test func writesNoKeptPlanLineForEachPositionOfTheStream() async {
        let model = makeModel()
        await wake(model, at: Places.twoHundredMetersFromA)
        let count = wakeLog.entries.count
        let samePlace = PositionFix(coordinate: Places.twoHundredMetersFromA, accuracyMeters: 10, timestamp: clock.now)

        await model.handle(samePlace)

        #expect(!wakeLog.entries.dropLast(count).contains { $0.text.hasPrefix("No new areas") })
    }

    @Test func logsThatAFakePositionMakesTheAppIgnoreAWake() async {
        let model = makeModel()
        locationService.use(.fake(Places.stationB.fakePosition))

        await wake(model, at: Places.fiftyMetersFromA)

        #expect(decisions == ["Ignored: a fake position is on"])
    }

    @Test func logsEachReasonOnceWhileTheAppFollowsThePosition() async {
        let model = makeModel()
        await activate(model)

        gps.report(Places.fiftyMetersFromA)
        await waitUntil { client.isShowing }
        await model.handleTrusted(preciseFix(Places.fiftyMetersFromA))
        await model.handleTrusted(preciseFix(Places.fiftyMetersFromA))
        await model.handleTrusted(preciseFix(Places.twoHundredMetersFromA))
        await model.handleTrusted(preciseFix(Places.fourHundredMetersFromA))

        #expect(decisions == [
            "Live Activity ended: 400 m from Station A",
            "No station within 150 m: nearest is Station A, 200 m",
            "No start at Station A: its Live Activity shows",
            "iOS shows the Live Activity: Station A",
            "Asks iOS to show the Live Activity: Station A"
        ])
    }

    @Test func logsWhenTheAppComesOnScreenAndLeavesItButNotAPopup() {
        let model = makeModel()

        model.setAppPhase(.active)
        model.setAppPhase(.inactive)
        model.setAppPhase(.active)
        model.setAppPhase(.background)

        // The first screen also tells how the launch began, once (its words: WakeLogLaunchStartTests, which fakes the
        // clock; this log has the real one, so a busy machine may tell it as an open after a run of iOS).
        let launchLines = wakeLog.entries.filter { $0.kind == .launch }.map(\.text)
        #expect(launchLines.filter { $0.hasPrefix("App ") } == ["App in the background", "App on screen"])
        #expect(launchLines.filter { $0.hasPrefix("Opened by the rider") }.count == 1)
    }

    /// A background call writes what answered and when the app asks again, so that the next outing can tell
    /// an app that iOS did not run from a source that answered old times or an answer that was not drawn.
    @Test func logsEachCallForTheLiveActivityInTheBackgroundWithItsAnswer() async throws {
        let line12 = TransitLine(mode: .metro, name: "12")
        let station = Station(id: "m", name: "Station M", coordinate: Coordinate(48.8600, 2.3600), lines: [line12])
        let train = clock.now.addingTimeInterval(300)
        provider.answer(.success([Departure(line: line12, destination: "Mairie d'Issy", time: train)]), for: station)
        let model = makeModel(catalog: StationCatalog(stations: [station]))
        await arrive(at: station.coordinate, in: model)
        await waitUntil { client.updates.contains { $0.trains.linesPage != nil } }
        #expect(!wakeLog.entries.contains { $0.kind == .trains })

        // The answer changes after the first call in the background, not when the test sees it: the next timer may
        // fire before the test goes on.
        let firstBackgroundCall = provider.callCount + 1
        provider.answer(for: station) { [provider] in
            guard provider.callCount > firstBackgroundCall else {
                return .success([Departure(line: line12, destination: "Mairie d'Issy", time: train)])
            }
            return .failure(.unreachable)
        }
        model.setAppPhase(.background)
        clock.letTimersFire(upTo: BackgroundTrainsRefresh.maximumDelay)
        await waitUntil { wakeLog.entries.contains { $0.kind == .trains } }
        clock.letTimersFire(upTo: 2 * BackgroundTrainsRefresh.maximumDelay)
        await waitUntil { wakeLog.entries.filter { $0.kind == .trains }.count == 2 }

        let lines = wakeLog.entries.filter { $0.kind == .trains }.map(\.text)
        try #require(lines.count == 2)
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss"
        let firstTrain = "12 Mairie d'Issy \(time.string(from: train))"
        #expect(lines[1].hasPrefix("Asked for Station M: answer 0 s old, \(firstTrain); next ask by "))
        #expect(lines[0].hasPrefix("Asked for Station M: no answer (unreachable); next ask by "))
    }

    /// The record that a walker shares holds no position: a whole arrival at Le Parc, from the wake line to the
    /// answer of the server, with the plan of the areas, gives distances to stations and never a coordinate,
    /// in any shape.
    @Test func theSharedRecordOfAnArrivalHoldsNoCoordinate() async {
        let starter = StubLiveActivityStarter(answer: .started)
        let catalog = StationCatalog(stations: [Self.leParc, Places.stationA])
        let model = makeModel(catalog: catalog, silentStart: silentStart(starter))
        let entered = RegionEvent.entered(regionId: "arrival:\(Self.leParc.id)")
        let fix = PositionFix(coordinate: Self.leParcEdge, accuracyMeters: 13, timestamp: clock.now)
        let wakeLine = entered.wakeLine(phoneAt: fix, seenAt: clock.now - 480, now: clock.now, catalog: catalog)
        wakeLog.record(.system, wakeLine)

        await model.handleRegionEvent(entered, lastKnownFix: fix)
        let report = wakeLog.report(phone: ["Location: Always, precise", "Low Power Mode: off"])

        #expect(report.contains("Le Parc de Saint-Maur (phone 135 m away, ±13 m, 0 s old)"))
        #expect(report.contains("Watching"))
        #expect(report.contains("Answer: started"))
        #expect(report.firstMatch(of: /\d+[.,]\d{3,}/) == nil, "a coordinate in the shared record: \(report)")
        for degrees in [Self.leParcEdge.latitude, Self.leParcEdge.longitude] {
            #expect(!report.contains(String(format: "%.2f", degrees)))
        }
    }
}
