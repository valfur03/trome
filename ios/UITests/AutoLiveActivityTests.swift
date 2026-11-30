// Seam: the position that iOS gives (set with XCUIDevice.location, read by our Core Location code)
// reaches the rules, and ActivityKit really starts, switches and ends the Live Activity that the
// rider sees in the Notification Center. The switch and the end happen as in a pocket: the location
// "Always", the app sent to the background, and moved only once iOS stops counting it as in use: iOS then
// stops its position stream, so the keeper's positions decide. No API tells the app the end of that grace
// (about 10 s), so the run of the tests reads it from the log of locationd (ios/scripts/in-use-signal.py).
// The app runs in its second process since the grant of "Always", as a rider's app does after iOS ended it:
// in the first one, iOS still sent the stream in the background, and the bug did not show.
// No launch argument of the tests keeps the app awake or following the position.
// Why not cheaper: unit tests check the rules with a fake position provider and a fake ActivityKit
// client; only the Simulator shows that iOS still sends positions and that the real Live Activity follows them.
import CoreLocation
import XCTest

final class AutoLiveActivityTests: E2ETestCase {
    private static let pigalle = CLLocation(latitude: 48.882213, longitude: 2.337713)
    private static let anvers = CLLocation(latitude: 48.882869, longitude: 2.344155)
    /// Posted in the Simulator by ios/scripts/in-use-signal.py, which make e2e runs around the tests.
    private static let notInUseSignal = "TROME.UITests.location.notInUse"

    @MainActor
    func testLiveActivityStartsSwitchesAndStopsByItselfNearStationsInThePocket() {
        let app = makeApp()
        addTeardownBlock { @MainActor in self.resetLocationAuthorization(of: app) }
        launchWithLocationAlways(app)
        terminateWithItsRelaunches(app)
        launch(app)
        waitUntilTheLaunchEndedTheLiveActivity(in: app)

        moveThePhone(to: Self.pigalle)
        XCTAssertTrue(waitFor(shownStation(in: app)))
        let notInUse = iOSStopsCountingTheAppAsInUse()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: UITestTimeout.element))
        openNotificationCenter(over: springboard)
        XCTAssertTrue(waitFor(liveActivityStation("Pigalle")))
        XCTAssertEqual(
            XCTWaiter().wait(for: [notInUse], timeout: UITestTimeout.element),
            .completed,
            "iOS did not stop counting the app as in use, or in-use-signal.py did not see it in the log of locationd"
        )

        moveThePhone(to: Self.anvers)
        XCTAssertTrue(waitFor(liveActivityStation("Anvers")), "The Live Activity did not switch in the pocket")
        XCTAssertFalse(liveActivityStation("Pigalle").exists)

        moveThePhone(to: Self.farFromAnyStation)
        XCTAssertTrue(waitForNo(liveActivity), "The Live Activity did not end in the pocket")
        closeNotificationCenter()
    }

    /// Fulfilled when iOS stops counting the app as in use, the end of its grace after the app leaves the screen.
    /// Make it while the app is on screen, so that no drop of an earlier process fulfils it.
    private func iOSStopsCountingTheAppAsInUse() -> XCTestExpectation {
        let notInUse = XCTDarwinNotificationExpectation(notificationName: Self.notInUseSignal)
        notInUse.expectationDescription = "iOS stopped counting the app as in use"
        // Each location client of the app leaves the in-use levels in the same instant, and each drop posts once.
        notInUse.assertForOverFulfill = false
        return notInUse
    }
}
