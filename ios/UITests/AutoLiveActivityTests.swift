// Seam: the position that iOS gives (set with XCUIDevice.location, read by our Core Location code)
// reaches the rules, and ActivityKit really starts, switches and ends the Live Activity that the
// rider sees in the Notification Center. The switch and the end happen as in a pocket: the location
// "Always", and the app in the background, in its second process since the grant of "Always", as a rider's
// app runs after iOS ended it. No launch argument of the tests keeps the app awake or following the position.
// The position reaches the rules by either source, the position stream or the keeper's updates: iOS goes on
// sending the stream in the background in some runs, so this test cannot tell which one decided, and no wait
// changes that. The keeper's feed stays with the unit tests (AutoLiveActivityKeeperPositionTests) and the wake
// log of a walk, which names the source of each switch.
// Why not cheaper: unit tests check the rules with a fake position provider and a fake ActivityKit
// client; only the Simulator shows that iOS still sends positions and that the real Live Activity follows them.
import CoreLocation
import XCTest

final class AutoLiveActivityTests: E2ETestCase {
    private static let pigalle = CLLocation(latitude: 48.882213, longitude: 2.337713)
    private static let anvers = CLLocation(latitude: 48.882869, longitude: 2.344155)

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
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: UITestTimeout.element))
        openNotificationCenter(over: springboard)
        XCTAssertTrue(waitFor(liveActivityStation("Pigalle")))

        moveThePhone(to: Self.anvers)
        XCTAssertTrue(waitFor(liveActivityStation("Anvers")), "The Live Activity did not switch in the pocket")
        XCTAssertFalse(liveActivityStation("Pigalle").exists)

        moveThePhone(to: Self.farFromAnyStation)
        XCTAssertTrue(waitForNo(liveActivity), "The Live Activity did not end in the pocket")
        closeNotificationCenter()
    }
}
