import Foundation
import Testing
@testable import TROMECore

/// Every stop of the station failed, each in its own way: the rider must read the same error at each refresh,
/// whatever call ends first.
extension PRIMDeparturesProviderTests {
    /// The order of the task: the app token, the key, the quota, the network, then the service.
    static let shownFirst: [NextTrainsError] = [
        .appTokenRefused, .keyRejected, .quotaExceeded, .unreachable, .serviceFailure
    ]

    static var errorPairs: [(NextTrainsError, NextTrainsError)] {
        shownFirst.indices.flatMap { first in
            shownFirst.indices.filter { $0 > first }.map { (shownFirst[first], shownFirst[$0]) }
        }
    }

    static func failedAnswer(_ error: any Error, at monitoringRef: String) -> PRIMDeparturesProvider.Answer {
        .init(stopRequest: .init(monitoringRef: monitoringRef, lineCodes: ["C01382"]), visits: .failure(error))
    }

    @Test(arguments: errorPairs)
    func showsTheSameErrorWhicheverStopFailsFirst(shown: NextTrainsError, other: NextTrainsError) {
        let shownFirstOrder = [Self.failedAnswer(shown, at: "a"), Self.failedAnswer(other, at: "b")]
        let otherFirstOrder = [Self.failedAnswer(other, at: "b"), Self.failedAnswer(shown, at: "a")]

        #expect(PRIMDeparturesProvider.error(of: shownFirstOrder) as? NextTrainsError == shown)
        #expect(PRIMDeparturesProvider.error(of: otherFirstOrder) as? NextTrainsError == shown)
    }

    @Test func showsAKnownErrorBeforeAnUnknownOne() {
        let answers = [
            Self.failedAnswer(CancellationError(), at: "a"),
            Self.failedAnswer(NextTrainsError.serviceFailure, at: "b")
        ]

        #expect(PRIMDeparturesProvider.error(of: answers) as? NextTrainsError == .serviceFailure)
    }

    @Test(arguments: [false, true])
    func showsTheRefusedKeyWhenTheOtherStopOfTheStationIsUnreachable(refusedAtTheFirstQuay: Bool) async {
        let refusedQuay = refusedAtTheFirstQuay ? "STIF:StopPoint:Q:22059:" : "STIF:StopPoint:Q:463116:"
        let (provider, client) = provider { request in
            guard monitoringRef(of: request) == refusedQuay else { throw URLError(.notConnectedToInternet) }
            return (Data(), 401)
        }

        await #expect(throws: NextTrainsError.keyRejected) { try await provider.departures(at: [abbessesByQuay]) }
        #expect(client.requests.count == 2)
    }
}
