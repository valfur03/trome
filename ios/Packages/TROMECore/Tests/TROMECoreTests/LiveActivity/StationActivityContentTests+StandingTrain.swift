import Foundation
import Testing
@testable import TROMECore

/// An RER train that PRIM says is at the platform stays on the Live Activity and on the next trains board past its
/// time, as "At the platform", until PRIM drops its entry or its flag, and at most 60 s after its time.
/// The answers are built by hand, as the app reads them, from the values that a recording of the RER A answers at
/// Joinville-le-Pont gave on 2026-11-02 at the evening rush (times in UTC): the times of the calls, and the
/// expected, arrival and aimed times, platforms, journeys and flags of the trains. They are not copies of an answer.
@Suite(.bounded)
struct StandingRERTrainTests {
    private static let stopArea = "STIF:StopArea:SP:43135:"

    /// NOTE54 to Boissy-Saint-Léger, at the platform in the answers of 18:10:50 and 18:11:22, gone from the
    /// answer of 18:11:54.
    static let boissy = Train(
        destination: "Boissy-Saint-Léger", destinationRef: "STIF:StopArea:SP:43094:",
        journey: "SNCF_MAGENTA_PRD:VehicleJourney::5f8a1140-5921-446f-917f-6504b8d7428d:LOC",
        quay: "STIF:StopPoint:Q:473950:", direction: "Aller",
        expected: "2026-11-02T18:10:42Z", arrival: "2026-11-02T18:10:22Z", aimed: "2026-11-02T18:11:21Z"
    )
    /// NANI54, the next train of the same platform.
    static let nextBoissy = Train(
        destination: "Boissy-Saint-Léger", destinationRef: "STIF:StopArea:SP:43094:",
        journey: "SNCF_MAGENTA_PRD:VehicleJourney::3ca2eec9-0c99-403c-8f9f-363e1e0006fd:LOC",
        quay: "STIF:StopPoint:Q:473950:", direction: "Aller",
        expected: "2026-11-02T18:17:34Z", arrival: "2026-11-02T18:17:14Z", aimed: "2026-11-02T18:18:51Z"
    )
    /// TAXE61 to Poissy: first at the platform in the answer of 18:08:43, 114 s past its expected time and 41 s past
    /// its aimed time, with a position report of 18:07:03 that no longer moved.
    static let poissy = Train(
        destination: "Poissy", destinationRef: "STIF:StopArea:SP:47874:",
        journey: "SNCF_MAGENTA_PRD:VehicleJourney::7f594f69-3719-440c-9323-83ace96eafd2:LOC",
        quay: "STIF:StopPoint:Q:473951:", direction: "Retour",
        expected: "2026-11-02T18:06:49Z", arrival: "2026-11-02T18:06:29Z", aimed: "2026-11-02T18:08:02Z"
    )

    struct Train {
        var destination: String
        var destinationRef: String
        var journey: String
        var quay: String
        var direction: String
        var expected: String
        var arrival: String
        var aimed: String

        func visit(atStop: Bool) -> MonitoredVisit {
            MonitoredVisit(
                monitoringRef: StandingRERTrainTests.stopArea,
                lineRef: "STIF:Line::C01742:",
                destinationRef: destinationRef,
                destinationName: destination,
                journeyRef: journey,
                time: Fixture.date(expected),
                quayRef: quay,
                directionRef: direction,
                arrivalTime: Fixture.date(arrival),
                isAtStop: atStop,
                aimedTime: Fixture.date(aimed),
                status: "onTime"
            )
        }
    }

    /// What a rider sees of each answer: the trains of the Live Activity, and the times that the board shows,
    /// both drawn at `now` from the board of an answer that the app got at `answeredAt`.
    private struct Shown {
        var liveActivity: [LineDirection.Train]
        var board: [Date]
    }

    private func joinville() throws -> Station {
        try #require(try StationCatalog.bundled().stations.first { $0.name == "Joinville-le-Pont" })
    }

    private func shown(_ visits: [MonitoredVisit], answeredAt: String, now: String? = nil) throws -> Shown {
        let station = try joinville()
        let departures = PRIMDeparturesProvider.departures(from: visits, at: [station])
        let board = DepartureBoard(departures: departures, stations: [station], now: Fixture.date(answeredAt))
        let drawnAt = Fixture.date(now ?? answeredAt)
        let content = StationActivityAttributes.ContentState(
            station: station,
            trains: .departures(board, updatedAt: Fixture.date(answeredAt)),
            now: drawnAt
        )
        return Shown(
            liveActivity: (content.trains.linesPage?.lines ?? []).flatMap(\.directions).flatMap(\.trains),
            board: board.groups.flatMap { $0.upcomingTimes(after: drawnAt) }
        )
    }

    @Test func keepsATrainAtThePlatform7And40SecondsPastItsTimeAndDropsItWhenItsEntryGoes() throws {
        let time = Fixture.date(Self.boissy.expected)
        let calls = ["2026-11-02T18:10:50.559Z", "2026-11-02T18:11:22.684Z"]

        for call in calls {
            let visits = [Self.boissy.visit(atStop: true), Self.nextBoissy.visit(atStop: false)]
            let shown = try shown(visits, answeredAt: call)

            let standing = shown.liveActivity.first { $0.time == time }
            #expect(standing?.status == .atPlatform, "\(call)")
            #expect(shown.board.contains(time), "\(call)")
        }
        let afterItLeft = try shown([Self.nextBoissy.visit(atStop: false)], answeredAt: "2026-11-02T18:11:54.560Z")
        #expect(!afterItLeft.liveActivity.contains { $0.time == time })
        #expect(!afterItLeft.board.contains(time))
        #expect(afterItLeft.liveActivity.map(\.time) == [Fixture.date(Self.nextBoissy.expected)])
    }

    @Test func dropsATrainAtThePlatformAtOnceWhenItsFlagGoes() throws {
        let shown = try shown(
            [Self.boissy.visit(atStop: false), Self.nextBoissy.visit(atStop: false)],
            answeredAt: "2026-11-02T18:10:50.559Z"
        )

        #expect(!shown.liveActivity.contains { $0.time == Fixture.date(Self.boissy.expected) })
    }

    /// An answer with the values of TAXE61, 41 s past its time, stays on the screen until the next one: the app
    /// draws it again at the limit, with no new call, and the train goes.
    @Test(arguments: [
        ("2026-11-02T18:07:48.900Z", true),
        ("2026-11-02T18:07:49Z", false),
        ("2026-11-02T18:08:43.330Z", false)
    ])
    func dropsATrainThatPRIMKeepsAtThePlatformAt60SecondsPastItsTime(now: String, isShown: Bool) throws {
        let shown = try shown([Self.poissy.visit(atStop: true)], answeredAt: "2026-11-02T18:07:30Z", now: now)
        let time = Fixture.date(Self.poissy.expected)

        #expect(shown.liveActivity.contains { $0.time == time && $0.status == .atPlatform } == isShown)
        #expect(shown.board.contains(time) == isShown)
    }

    /// The answer in which the train first showed at the platform came 114 s past its time: the train never shows.
    @Test func neverShowsATrainFirstSeenAtThePlatformOver60SecondsPastItsTime() throws {
        let shown = try shown([Self.poissy.visit(atStop: true)], answeredAt: "2026-11-02T18:08:43.330Z")

        #expect(shown.liveActivity.isEmpty)
        #expect(shown.board.isEmpty)
    }

    /// The content goes stale at the end of the hold, not at the time of the train: iOS would else hide the train.
    /// The app asks again from the time of the train, so it learns soon when PRIM drops it.
    @Test func theContentOfAStandingTrainGoesStaleAtTheLimitAndAsksAgainAt30Seconds() throws {
        let station = try joinville()
        let answeredAt = Fixture.date("2026-11-02T18:10:50.559Z")
        let departures = PRIMDeparturesProvider.departures(from: [Self.boissy.visit(atStop: true)], at: [station])
        let board = DepartureBoard(departures: departures, stations: [station], now: answeredAt)
        let content = StationActivityAttributes.ContentState(
            station: station,
            trains: .departures(board, updatedAt: answeredAt),
            now: answeredAt
        )
        let time = Fixture.date(Self.boissy.expected)

        #expect(content.staleDate == time.addingTimeInterval(60))
        #expect(content.firstDepartureDate == time)
        #expect(BackgroundTrainsRefresh.delay(untilDeparture: content.firstDepartureDate, now: answeredAt) == 30)
        #expect(content.trains.linesPage?.nextRedrawDate(after: answeredAt) == time.addingTimeInterval(60))
    }

    /// Two real metro answers of Liège keep an entry at the platform 23 minutes past its time: a metro train
    /// still goes at its time from the Live Activity, and 30 s after it from the board, flag or not. Each answer is
    /// read at its own time, and as if it came 10 s after the time of that entry, within the hold of an RER train.
    @Test(arguments: [
        ("stop-monitoring-liege-170043", "2026-10-02T15:00:43Z"),
        ("stop-monitoring-liege-170558", "2026-10-02T15:05:58Z")
    ])
    func neverKeepsAMetroTrainThatARealAnswerSaysIsStillAtThePlatform(answer: String, time: String) throws {
        let liege = try #require(try StationCatalog.bundled().stations.first { $0.name == "Liège" })
        let departures = PRIMDeparturesProvider.departures(
            from: try StopMonitoringResponse.visits(from: Fixture.data(answer)),
            at: [liege]
        )
        let stale = departures.filter { $0.isAtStop && $0.time.addingTimeInterval(60) <= Fixture.date(time) }
        #expect(!stale.isEmpty, "the answer holds the stale entry")

        for departure in stale {
            for now in [Fixture.date(time), departure.time.addingTimeInterval(10)] {
                let board = DepartureBoard(departures: departures, stations: [liege], now: now)
                let content = StationActivityAttributes.ContentState(
                    station: liege,
                    trains: .departures(board, updatedAt: now),
                    now: now
                )
                let shown = (content.trains.linesPage?.lines ?? []).flatMap(\.directions).flatMap(\.trains)
                let onTheBoard = board.groups.contains { $0.upcomingTimes(after: now).contains(departure.time) }

                #expect(!shown.contains { $0.time == departure.time }, "\(now)")
                #expect(onTheBoard == (now < departure.time.addingTimeInterval(30)), "\(now)")
            }
        }
    }
}

extension StandingRERTrainTests {
    /// The debug log and the walk record say what the Live Activity does with a train held at the platform: kept
    /// while it shows, also from 30 s past its time, when the board drops a train that goes at its time.
    @Test(arguments: [
        ("2026-11-02T18:10:50Z", "kept, at the platform past its time"),
        ("2026-11-02T18:11:22Z", "kept, at the platform past its time"),
        ("2026-11-02T18:11:42Z", "dropped, at the platform 60 s or more past its time")
    ])
    func theLogSaysAHeldTrainIsKeptUntilTheLimit(now: String, fate: String) throws {
        let answer = PRIMDeparturesProvider.Answer(
            stopRequest: PRIMDeparturesProvider.StopRequest(monitoringRef: Self.stopArea, lineCodes: ["C01742"]),
            visits: .success([Self.boissy.visit(atStop: true)])
        )

        let lines = PRIMAnswerLog.lines(of: [answer], at: [try joinvilleStation()], now: Fixture.date(now))

        #expect(lines.contains { $0.contains("| entry 1 | \(fate) |") }, "\(lines)")
    }

    private func joinvilleStation() throws -> Station {
        try #require(try StationCatalog.bundled().stations.first { $0.name == "Joinville-le-Pont" })
    }
}

extension StandingRERTrainTests {
    /// PRIM flags an RER train only once it stands there, so its first flag often comes in an answer past its time.
    /// The answer before it, built as the call 32 s before the first flagged one (the spacing of the recording),
    /// holds NOTE54 with no flag, as it had not arrived yet. Drawn again at its time, before the next answer, the
    /// train stays at the platform: else it would go at its time, then come back with the flag a few seconds later.
    /// It still goes at 60 s past its time when no newer answer comes.
    @Test(arguments: [
        ("2026-11-02T18:10:30Z", true),
        ("2026-11-02T18:10:42Z", true),
        ("2026-11-02T18:10:47Z", true),
        ("2026-11-02T18:11:42Z", false)
    ])
    func keepsATrainAtThePlatformAtItsTimeUntilAnAnswerCanFlagIt(now: String, isShown: Bool) throws {
        let visits = [Self.boissy.visit(atStop: false), Self.nextBoissy.visit(atStop: false)]
        let shown = try shown(visits, answeredAt: "2026-11-02T18:10:18.500Z", now: now)
        let time = Fixture.date(Self.boissy.expected)

        #expect(shown.liveActivity.contains { $0.time == time && $0.status == .atPlatform } == isShown, "\(now)")
    }

    /// The rule waits only for a flag that PRIM could not give yet: a metro train, a train that was not at the
    /// platform at its time, and a train that an answer taken past its time does not flag go at their time.
    @Test func dropsAtItsTimeATrainThatNoLaterAnswerCanFlag() throws {
        let time = Fixture.date(Self.boissy.expected)
        var noArrival = Self.boissy
        noArrival.arrival = Self.boissy.expected

        let notThereAtItsTime = try shown([noArrival.visit(atStop: false)], answeredAt: "2026-11-02T18:10:18.500Z",
                                          now: "2026-11-02T18:10:47Z")
        let answeredPastItsTime = try shown([Self.boissy.visit(atStop: false)], answeredAt: "2026-11-02T18:10:43Z",
                                            now: "2026-11-02T18:10:47Z")

        #expect(!notThereAtItsTime.liveActivity.contains { $0.time == time })
        #expect(!answeredPastItsTime.liveActivity.contains { $0.time == time })
    }
}
