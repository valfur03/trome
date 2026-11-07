import Foundation
import Testing
@testable import TROMECore

/// A walk build reads from one line which trigger iOS gave the app, where the phone was and how late iOS gave it, in
/// the words of the station area lines; the line holds a distance to a station, never a position.
@Suite(.bounded)
struct WakeTriggerEventTests {
    typealias Places = AutoTestPlaces
    /// 7 November 2026 at 14:46:40 in Paris: iOS gives no event date before 2001 (`RegionCrossingTime.seen`).
    let now = Date(timeIntervalSince1970: 1_794_059_200)
    let paris = TimeZone(identifier: "Europe/Paris")!

    private func line(_ event: WakeTriggerEvent, catalog: StationCatalog = Places.catalog) -> String {
        event.wakeLine(now: now, catalog: catalog, timeZone: paris)
    }

    @Test func tellsACoarseMoveWithTheNearestStationTheAccuracyAndWhenIOSSawIt() {
        let event = WakeTriggerEvent(
            kind: .coarseMove, place: Places.fiftyMetersFromA, accuracyMeters: 65, date: now - 125
        )

        #expect(line(event)
            == "iOS: coarse move (phone 50 m from Station A, ±65 m), seen 14:44:35, given 2 min later")
    }

    @Test func tellsACoarseMoveGivenAtOnceOrWithNoTime() {
        let atOnce = WakeTriggerEvent(kind: .coarseMove, place: Places.atB, accuracyMeters: 1_414, date: now)
        let noTime = WakeTriggerEvent(
            kind: .coarseMove, place: Places.atB, accuracyMeters: 1_414, date: Date(timeIntervalSinceReferenceDate: 0)
        )

        #expect(line(atOnce)
            == "iOS: coarse move (phone 0 m from Station B, ±1414 m), seen 14:46:40, given at once")
        #expect(line(noTime) == "iOS: coarse move (phone 0 m from Station B, ±1414 m), no time from iOS")
    }

    @Test func tellsAVisitWithItsArrivalAndItsDeparture() {
        let left = WakeTriggerEvent(
            kind: .visit(arrival: now - 3_600, departure: now - 30),
            place: Places.twoHundredMetersFromA, accuracyMeters: 70, date: nil
        )
        let staying = WakeTriggerEvent(
            kind: .visit(arrival: now - 4, departure: nil),
            place: Places.twoHundredMetersFromA, accuracyMeters: 70, date: nil
        )
        let unknown = WakeTriggerEvent(
            kind: .visit(arrival: nil, departure: nil),
            place: Places.twoHundredMetersFromA, accuracyMeters: 70, date: nil
        )

        #expect(line(left) == """
            iOS: visit (phone 200 m from Station A, ±70 m), arrived 13:46:40, left 14:46:10, given 30 s later
            """)
        #expect(line(staying) == """
            iOS: visit (phone 200 m from Station A, ±70 m), arrived 14:46:36, not left yet, given 4 s later
            """)
        #expect(line(unknown) == """
            iOS: visit (phone 200 m from Station A, ±70 m), arrival unknown, not left yet, no time from iOS
            """)
    }

    @Test func givesTheDayOfADateThatIsNotTheDayOfTheLine() {
        let event = WakeTriggerEvent(
            kind: .visit(arrival: now - 86_400, departure: nil),
            place: Places.fiftyMetersFromA, accuracyMeters: 70, date: nil
        )

        #expect(line(event).contains("arrived 6 Nov 14:46:40, not left yet, given 24 h 00 min later"))
    }

    @Test func tellsOnlyTheAccuracyWithNoStation() {
        let event = WakeTriggerEvent(kind: .coarseMove, place: Places.atB, accuracyMeters: 500, date: now)

        #expect(line(event, catalog: StationCatalog(stations: []))
            == "iOS: coarse move (phone ±500 m), seen 14:46:40, given at once")
    }

    @Test func holdsNoPosition() {
        let place = Coordinate(48.852_345, 2.351_234)
        let lines = [
            line(WakeTriggerEvent(kind: .coarseMove, place: place, accuracyMeters: 65, date: now)),
            line(WakeTriggerEvent(
                kind: .visit(arrival: now, departure: now), place: place, accuracyMeters: 65, date: nil
            ))
        ]

        for text in lines {
            #expect(!text.contains("48.85") && !text.contains("2.35") && !text.contains("48,85"))
        }
    }
}
