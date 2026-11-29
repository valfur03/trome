import Foundation
import Testing
@testable import TROMECore

/// The walk record says, for each RER train that the Live Activity kept at the platform past its time, how long it
/// stayed and why it went (PRIM dropped its entry, PRIM dropped its flag, or the 60 s limit), so that a walk checks
/// the limit. The answers are built by hand from the values of the recording at Joinville-le-Pont
/// (`StandingRERTrainTests`), at the real times of its calls.
@Suite(.bounded)
@MainActor
struct PRIMWalkRecordHeldTrainTests {
    private static let title = "PRIM, kept at the platform past its time, then went: Joinville-le-Pont"
    private let storage = InMemoryKeyValueStore()

    private func joinville() throws -> Station {
        try #require(try StationCatalog.bundled().stations.first { $0.name == "Joinville-le-Pont" })
    }

    /// Records one refresh of Joinville-le-Pont, whose stop answered with `visits` at `call`.
    private func refresh(_ log: WakeLog, with visits: [MonitoredVisit], at call: String) throws {
        let station = try joinville()
        let request = try #require(PRIMDeparturesProvider.stopRequests(for: [station]).first)
        let answer = PRIMDeparturesProvider.Answer(
            stopRequest: request,
            visits: .success(visits),
            answeredAt: Fixture.date(call),
            askedAt: Fixture.date(call)
        )
        log.record([answer], at: [station], now: Fixture.date(call))
    }

    private func went(_ log: WakeLog) -> [String] {
        log.entries.filter { $0.kind == .prim && $0.text.hasPrefix(Self.title + "\n") }
            .flatMap { $0.text.split(separator: "\n").dropFirst().map(String.init) }
    }

    private var boissy: StandingRERTrainTests.Train { StandingRERTrainTests.boissy }
    private var next: MonitoredVisit { StandingRERTrainTests.nextBoissy.visit(atStop: false) }

    /// The real case: at the platform 8 and 40 s past its time, then gone from the answer 72 s past it.
    /// The app took it off at the limit, before that answer.
    @Test func writesATrainThatStayedToTheLimitWhilePRIMKeptItsEntry() throws {
        let log = WakeLog(storage: storage)

        try refresh(log, with: [boissy.visit(atStop: true), next], at: "2026-11-02T18:10:50.559Z")
        try refresh(log, with: [boissy.visit(atStop: true), next], at: "2026-11-02T18:11:22.684Z")
        #expect(went(log).isEmpty, "a train still held has no line yet")
        try refresh(log, with: [next], at: "2026-11-02T18:11:54.560Z")

        let lines = went(log)
        #expect(lines.count == 1)
        #expect(lines.first?.contains("journey \(boissy.journey)") == true)
        #expect(lines.first?.hasSuffix(
            " | stayed 60 s past its time, went: the 60 s limit, PRIM then: entry dropped"
                + " | last said at the platform 40 s past its time"
        ) == true, "\(lines)")
    }

    @Test(arguments: [
        (true, "entry dropped"),
        (false, "flag gone")
    ])
    func writesATrainThatPRIMDroppedBeforeTheLimit(dropsTheEntry: Bool, reason: String) throws {
        let log = WakeLog(storage: storage)

        try refresh(log, with: [boissy.visit(atStop: true), next], at: "2026-11-02T18:10:50.559Z")
        let after = dropsTheEntry ? [next] : [boissy.visit(atStop: false), next]
        try refresh(log, with: after, at: "2026-11-02T18:11:22.684Z")

        #expect(went(log).count == 1)
        #expect(went(log).first?.hasSuffix(
            " | stayed 40 s past its time, went: \(reason) | last said at the platform 8 s past its time"
        ) == true, "\(went(log))")
    }

    /// TAXE61 first came at the platform 114 s past its time: the Live Activity never showed it, so no line says
    /// that it stayed; the case of a train at the platform past its time says it was hidden.
    @Test func writesNothingOfATrainThatNeverStayed() throws {
        let log = WakeLog(storage: storage)

        try refresh(log, with: [StandingRERTrainTests.poissy.visit(atStop: true)], at: "2026-11-02T18:08:43.330Z")
        try refresh(log, with: [], at: "2026-11-02T18:10:18.563Z")

        #expect(went(log).isEmpty)
        let standing = log.entries.first { $0.text.hasPrefix("PRIM, at the platform past its time: Joinville") }
        #expect(standing?.text.contains(" | 114 s past its time, hidden") == true)
    }
}
