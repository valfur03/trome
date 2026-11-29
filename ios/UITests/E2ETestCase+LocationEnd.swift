import XCTest

// Before a test kills the app, the app ends its location work (its background sessions and its position stream),
// and locationd gets the end. When the app is killed while it streams positions, locationd keeps the stream and
// starts the app again in the background to serve it. On a busy Mac that start can come seconds later, in the
// middle of the next launch, which then fails with "No such process". So the test sends the app to the background
// and posts `end` (a Darwin notification that Debug builds observe); the app ends its location work and posts
// `ended` once locationd has answered a request sent after the end.
extension E2ETestCase {
    private enum LocationEndSignal {
        static let end = "TROME.UITests.location.end"
        static let ended = "TROME.UITests.location.ended"
        static let streamStopped = "TROME.UITests.location.streamStopped"
    }

    /// Fulfilled when the position stream of the app gives no more positions: the app ended it, or iOS stopped it for
    /// an app no longer in use (debug builds). Make it before the Home press, and wait for it in the pocket.
    func positionStreamStopped() -> XCTestExpectation {
        let stopped = XCTDarwinNotificationExpectation(notificationName: LocationEndSignal.streamStopped)
        stopped.expectationDescription = "The position stream of the app stopped in the background"
        return stopped
    }

    @MainActor
    func endTheLocationWork(of app: XCUIApplication) {
        guard app.state != .notRunning else { return }
        // An app that iOS started by itself may be suspended, and would get the end only once it runs again.
        if app.state != .runningForeground {
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: UITestTimeout.element))
        }
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: UITestTimeout.element))
        let ended = XCTDarwinNotificationExpectation(notificationName: LocationEndSignal.ended)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(LocationEndSignal.end as CFString),
            nil,
            nil,
            true
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [ended], timeout: UITestTimeout.element),
            .completed,
            "The app did not confirm the end of its location work, so a kill could leave a position stream "
                + "that starts the app again"
        )
    }
}
