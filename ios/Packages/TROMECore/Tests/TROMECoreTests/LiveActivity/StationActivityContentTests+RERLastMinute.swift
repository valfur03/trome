import Foundation
import Testing
@testable import TROMECore

extension StationActivityContentTests {
    private var chateletLesHalles: Station {
        Station(
            id: "IDFM:monomodalStopPlace:45102",
            name: "Châtelet - Les Halles",
            coordinate: Coordinate(48.861745, 2.346977),
            lines: [TransitLine(mode: .rer, name: "A", stopIds: ["IDFM:monomodalStopPlace:45102"])]
        )
    }

    private func rerATrains(at now: Date, trainAtTheStop: String? = nil) throws -> [LineDirection.Train] {
        var data = try Fixture.data("stop-monitoring-chatelet-rer")
        if let destination = trainAtTheStop {
            data = try answer(data, withTheTrainTo: destination, atTheStop: true)
        }
        let visits = try StopMonitoringResponse.visits(from: data)
        let departures = PRIMDeparturesProvider.departures(from: visits, at: [chateletLesHalles])
        let trains = NextTrainsState.departures(
            DepartureBoard(departures: departures, stations: [chateletLesHalles], now: now),
            updatedAt: now
        )
        let content = ContentState(station: chateletLesHalles, trains: trains, now: now)
        return (content.trains.linesPage?.lines ?? []).flatMap(\.directions).flatMap(\.trains)
    }

    private func answer(_ data: Data, withTheTrainTo destination: String, atTheStop: Bool) throws -> Data {
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var siri = try #require(json["Siri"] as? [String: Any])
        var delivery = try #require(siri["ServiceDelivery"] as? [String: Any])
        var monitoring = try #require(delivery["StopMonitoringDelivery"] as? [[String: Any]])
        var visits = try #require(monitoring[0]["MonitoredStopVisit"] as? [[String: Any]])
        for index in visits.indices {
            var journey = try #require(visits[index]["MonitoredVehicleJourney"] as? [String: Any])
            let names = try #require(journey["DestinationName"] as? [[String: Any]])
            guard names.first?["value"] as? String == destination else { continue }
            var call = try #require(journey["MonitoredCall"] as? [String: Any])
            call["VehicleAtStop"] = atTheStop
            journey["MonitoredCall"] = call
            visits[index]["MonitoredVehicleJourney"] = journey
        }
        monitoring[0]["MonitoredStopVisit"] = visits
        delivery["StopMonitoringDelivery"] = monitoring
        siri["ServiceDelivery"] = delivery
        json["Siri"] = siri
        return try JSONSerialization.data(withJSONObject: json)
    }

    @Test func showsAnRERTrainThatLeavesInOneMinuteOrMoreAsAWaitInMinutes() throws {
        let now = Fixture.date("2026-09-27T08:00:30Z")

        let trains = try rerATrains(at: now)

        #expect(trains.map(\.destination) == ["Saint-Germain-en-Laye", "Boissy-Saint-Léger"])
        #expect(trains.map(\.status) == [nil, nil])
        #expect(trains.map { $0.countdownMinutes(at: now, on: .rer) } == [3, 2])
    }

    @Test func saysAnRERTrainThatLeavesInLessThanOneMinuteIsApproaching() throws {
        let trains = try rerATrains(at: Fixture.date("2026-09-27T08:01:00.5Z"))

        #expect(trains.first { $0.destination == "Boissy-Saint-Léger" }?.status == .approaching)
        #expect(trains.first { $0.destination == "Saint-Germain-en-Laye" }?.status == nil)
    }

    @Test func saysAnRERTrainIsAtThePlatformOnlyWhenPRIMSaysItIsAtTheStop() throws {
        let now = Fixture.date("2026-09-27T08:01:30Z")

        let atTheStop = try rerATrains(at: now, trainAtTheStop: "Boissy-Saint-Léger")
        let notSaid = try rerATrains(at: now)

        #expect(atTheStop.first { $0.destination == "Boissy-Saint-Léger" }?.status == .atPlatform)
        #expect(notSaid.first { $0.destination == "Boissy-Saint-Léger" }?.status == .approaching)
    }

    @Test func neverShowsAnRERTrainThatHasLeft() throws {
        let trains = try rerATrains(at: Fixture.date("2026-09-27T08:02:00Z"))

        #expect(!trains.contains { $0.destination == "Boissy-Saint-Léger" })
        #expect(trains.map(\.destination) == ["Saint-Germain-en-Laye"])
    }
}

extension StationActivityContentTests {
    private var laDefense: Station {
        Station(
            id: "IDFM:22101",
            name: "La Défense",
            coordinate: Coordinate(48.892198, 2.237723),
            lines: [TransitLine(mode: .rer, name: "A", stopIds: ["IDFM:monomodalStopPlace:470549"])]
        )
    }

    private func laDefenseTrains(at now: Date) throws -> [LineDirection.Train] {
        let visits = try StopMonitoringResponse.visits(from: Fixture.data("stop-monitoring-la-defense-rer-a-at-stop"))
        let departures = PRIMDeparturesProvider.departures(from: visits, at: [laDefense])
        let trains = NextTrainsState.departures(
            DepartureBoard(departures: departures, stations: [laDefense], now: now),
            updatedAt: now
        )
        let content = ContentState(station: laDefense, trains: trains, now: now)
        return (content.trains.linesPage?.lines ?? []).flatMap(\.directions).flatMap(\.trains)
    }

    @Test func saysAnRERTrainIsAtThePlatformWhenPRIMSaysVehicleAtStop() throws {
        let beforeItsExpectedArrival = Fixture.date("2026-10-01T10:31:30Z")

        let trains = try laDefenseTrains(at: beforeItsExpectedArrival)

        #expect(trains.first { $0.destination == "Saint-Germain-en-Laye" }?.status == .atPlatform)
        #expect(trains.first { $0.destination == "Poissy" }?.status == nil)
        #expect(trains.first { $0.destination == "Boissy-Saint-Léger" }?.status == nil)
    }

    /// A train that PRIM still says is at the platform stays past its time as "At the platform", and goes at the
    /// limit: a rider on the platform sees the train that stands there, never one that left a minute ago.
    @Test func hidesAnRERTrainWhoseTimeHasPassedOnlyAtTheLimitWhenPRIMStillSaysVehicleAtStop() throws {
        let pastItsTime = try laDefenseTrains(at: Fixture.date("2026-10-01T10:32:05Z"))
        let atTheLimit = try laDefenseTrains(at: Fixture.date("2026-10-01T10:33:00Z"))

        #expect(pastItsTime.first { $0.destination == "Saint-Germain-en-Laye" }?.status == .atPlatform)
        #expect(!atTheLimit.contains { $0.destination == "Saint-Germain-en-Laye" })
        #expect(atTheLimit.map(\.destination).sorted() == ["Boissy-Saint-Léger", "Poissy"])
    }
}
