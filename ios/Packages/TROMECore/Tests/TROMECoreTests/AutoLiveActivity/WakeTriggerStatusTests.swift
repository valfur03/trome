import Testing
@testable import TROMECore

/// Each launch of a walk build says which of the three triggers iOS was asked for, so that a walk with no launch is
/// read against the triggers that were really on, and a build that tries one trigger at a time says which one.
@Suite(.bounded)
struct WakeTriggerStatusTests {
    @Test func namesTheThreeTriggersWhenAllAreOn() {
        let status = WakeTriggerStatus(hasAlways: true, coarseMoves: .asked, visits: .asked)

        #expect(status.line == "Wake triggers on: regions, coarse moves, visits")
    }

    @Test func namesATriggerThatIsOffInTheCode() {
        let status = WakeTriggerStatus(hasAlways: true, coarseMoves: .offInTheCode, visits: .asked)

        #expect(status.line == "Wake triggers on: regions, visits; off in the code: coarse moves")
    }

    @Test func namesATriggerThatThePhoneCannotGive() {
        let status = WakeTriggerStatus(hasAlways: true, coarseMoves: .unavailable, visits: .offInTheCode)

        #expect(status.line == """
            Wake triggers on: regions; off in the code: visits; not available on this phone: coarse moves
            """)
    }

    @Test func saysThatNoneIsOnWithoutTheLocationAlways() {
        let status = WakeTriggerStatus(hasAlways: false, coarseMoves: .asked, visits: .asked)

        #expect(status.line == "Wake triggers off: location is not Always")
    }
}
