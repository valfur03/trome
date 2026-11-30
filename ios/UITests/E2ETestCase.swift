import CoreLocation
import XCTest

class E2ETestCase: XCTestCase {
    static let farFromAnyStation = CLLocation(latitude: 48.42, longitude: 2.63)
    private static let notificationCenterIdentifier = "lockscreen-date-view"
    private static let liveActivityIdentifier = "activity-content-view"
    private static let locationPromptAnswer = "Allow While Using App"
    static let alwaysPromptAnswer = "Keep Only While Using"
    private static let permissionAnswers = [locationPromptAnswer, alwaysPromptAnswer, "Allow"]
    static let allowedLocationLabels = ["Location, Always", "Location, While Using the App"]
    /// "Allow" the first time; "Always Allow" when iOS later asks whether to continue to allow them.
    private static let liveActivitiesPromptAnswers = ["Allow", "Always Allow"]
    @MainActor static var permissionsAreSettled = false

    override class func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            SimulatorNotificationService.waitUntilItAnswers()
        }
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// One instance per test, so a helper can tell it from the app under test (`===`).
    @MainActor
    lazy var springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    @MainActor
    func makeApp() -> XCUIApplication {
        moveThePhone(to: Self.farFromAnyStation)
        let app = XCUIApplication()
        app.launchArguments += ["--reset-location-source", "--end-live-activity"]
        terminateWithItsRelaunches(app)
        return app
    }

    @MainActor
    func terminateWithItsRelaunches(_ app: XCUIApplication) {
        endTheLocationWork(of: app)
        for _ in 0..<3 where app.state != .notRunning {
            app.terminate()
            _ = app.wait(for: .runningBackground, timeout: 1)
        }
    }

    @MainActor
    func resetLocationAuthorization(of app: XCUIApplication) {
        terminateWithItsRelaunches(app)
        app.resetAuthorizationStatus(for: .location)
        _ = app.wait(for: .runningBackground, timeout: 1)
        terminateWithItsRelaunches(app)
    }

    @MainActor
    func launch(_ app: XCUIApplication) {
        app.launch()
        XCTAssertTrue(waitFor(app.staticTexts["appTitle"]))
        if Self.permissionsAreSettled {
            answerPermissionPrompt()
        } else {
            settlePermissions(in: app, resettingRefusedLocation: true)
        }
    }

    @MainActor
    func answerPermissionPrompts(in app: XCUIApplication) {
        XCTAssertTrue(waitFor(app.staticTexts["appTitle"]))
        settlePermissions(in: app, resettingRefusedLocation: false, expectingLocationPrompt: true)
    }

    @MainActor
    func settlePermissions(
        in app: XCUIApplication,
        resettingRefusedLocation: Bool,
        expectingLocationPrompt: Bool = false,
        alwaysAnswer: String = E2ETestCase.alwaysPromptAnswer,
        locationLabels: [String] = E2ETestCase.allowedLocationLabels
    ) {
        let answersToGive = [Self.locationPromptAnswer, alwaysAnswer, "Allow"]
        let location = locationStatus(in: app)
        let notifications = notificationsStatus(in: app)
        let screen = app.scrollViews.firstMatch
        var mayResetLocation = resettingRefusedLocation
        var answers: [String] = []
        // Each look answers the popups that show, then takes one step toward the settled screen.
        let settled = waitUntil {
            answers += self.answerPermissionPrompt(with: answersToGive)
            guard app.state == .runningForeground, screen.exists else {
                if app.state != .runningForeground {
                    app.activate()
                }
                return false
            }
            guard location.exists, notifications.exists else {
                screen.swipeUp()
                return false
            }
            let askedForLocation = expectingLocationPrompt || answers.contains(Self.locationPromptAnswer)
            let locationPromptsAnswered = !askedForLocation || answers.contains(alwaysAnswer)
            if locationPromptsAnswered, locationLabels.contains(location.label),
               notifications.label == "Notifications, On" {
                return true
            }
            if mayResetLocation, location.label == "Location, Off" {
                mayResetLocation = false
                self.resetLocationAuthorization(of: app)
                app.launch()
            }
            return false
        }
        XCTAssertTrue(settled, "The location and notification permissions did not settle: \(answers)")
        if expectingLocationPrompt {
            assertLocationPromptsCameFirst(in: answers, alwaysAnswer: alwaysAnswer)
        }
        Self.permissionsAreSettled = true
        scrollToTop(of: app)
    }

    @MainActor
    @discardableResult
    private func answerPermissionPrompt(with permissionAnswers: [String] = E2ETestCase.permissionAnswers) -> [String] {
        var answers: [String] = []
        for answer in permissionAnswers where springboard.buttons[answer].exists {
            let button = springboard.buttons[answer]
            button.tap()
            _ = button.waitForNonExistence(timeout: 2)
            answers.append(answer)
        }
        return answers
    }

    private func assertLocationPromptsCameFirst(in answers: [String], alwaysAnswer: String) {
        let locationPrompts = [Self.locationPromptAnswer, alwaysAnswer]
        XCTAssertEqual(
            Array(answers.prefix(2)),
            locationPrompts,
            "The app did not ask for Always right after the first location question: \(answers)"
        )
    }

    @MainActor
    private func scrollToTop(of app: XCUIApplication) {
        let title = app.staticTexts["appTitle"]
        for _ in 0..<3 where !(title.exists && title.isHittable) {
            app.swipeDown()
        }
        XCTAssertTrue(waitFor(title))
    }

    @MainActor
    func waitFor(_ element: XCUIElement) -> Bool {
        element.exists || element.waitForExistence(timeout: UITestTimeout.element)
    }

    @MainActor
    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(waitFor(element), "\(element) did not show", file: file, line: line)
        element.tap()
    }

    @MainActor
    func waitForNo(_ element: XCUIElement) -> Bool {
        !element.exists || element.waitForNonExistence(timeout: UITestTimeout.element)
    }

    @MainActor
    func waitForFirst(of elements: [XCUIElement]) -> XCUIElement? {
        _ = waitUntil { elements.contains(where: \.exists) }
        return elements.first(where: \.exists)
    }

    /// Waits until `holds` is true, with the waiter of XCTest, which asks about once a second; `holds` may take one
    /// step toward it each time (a tap). For one element, use `waitFor(_:)`; for a signal of the app, an expectation.
    @MainActor
    func waitUntil(_ holds: @escaping @MainActor () -> Bool) -> Bool {
        let predicate = NSPredicate { _, _ in MainActor.assumeIsolated { holds() } }
        let holdsNow = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        return holds() || XCTWaiter().wait(for: [holdsNow], timeout: UITestTimeout.element) == .completed
    }

    @MainActor
    func shownStation(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts["liveActivityStationName"]
    }

    @MainActor
    func waitUntilTheLaunchEndedTheLiveActivity(in app: XCUIApplication) {
        XCTAssertTrue(
            waitForNo(shownStation(in: app)),
            "The Live Activity of the last test still shows after a launch with --end-live-activity"
        )
    }

    @MainActor
    func openNotificationCenter(over app: XCUIApplication, expectingALiveActivity: Bool = true) {
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.001))
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7))
        top.press(forDuration: 0.05, thenDragTo: middle, withVelocity: .fast, thenHoldForDuration: 0)
        let notificationCenter = springboard.otherElements[Self.notificationCenterIdentifier]
        XCTAssertTrue(
            waitFor(notificationCenter),
            "The Notification Center did not open, or iOS renamed its SpringBoard element "
                + "'\(Self.notificationCenterIdentifier)'"
        )
        // iOS shows the Notification Center before it ends its move over the app, and drops a Home press in that
        // move; the app goes to the background only at its end.
        if app !== springboard {
            XCTAssertTrue(
                app.wait(for: .runningBackground, timeout: UITestTimeout.element),
                "The Notification Center did not finish its move over the app"
            )
        }
        guard expectingALiveActivity else { return }
        // iOS asks its Live Activities question on the card, and draws it with the card: so the look that finds the
        // card finds the question too, and a test never taps the question in place of a button of the card.
        let card = liveActivity
        let shown = waitForFirst(of: Self.liveActivitiesPromptAnswers.map { springboard.buttons[$0] } + [card])
        XCTAssertNotNil(
            shown,
            "No Live Activity showed in the Notification Center, or iOS renamed its SpringBoard element "
                + "'\(Self.liveActivityIdentifier)'"
        )
        if let answer = shown, answer !== card {
            answer.tap()
            XCTAssertTrue(waitForNo(answer), "iOS kept its Live Activities question after '\(answer.label)'")
        }
    }

    /// Closes it as iOS does on a Home press; a test that taps the app next brings it to the front first, which waits
    /// until iOS lets the app take taps again.
    @MainActor
    func closeNotificationCenter(file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(
            waitForNo(springboard.otherElements[Self.notificationCenterIdentifier]),
            "The Notification Center did not close after the Home press",
            file: file,
            line: line
        )
    }

    @MainActor
    func bringToFront(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: UITestTimeout.element), file: file, line: line)
        XCTAssertTrue(
            waitForNo(springboard.otherElements[Self.notificationCenterIdentifier]),
            "The Notification Center still covers the app, so iOS would drop a tap on it",
            file: file,
            line: line
        )
        waitUntilIOSMakesActive(app, file: file, line: line)
    }

    @MainActor
    var liveActivity: XCUIElement {
        springboard.otherElements[Self.liveActivityIdentifier]
    }

    @MainActor
    func liveActivityStation(_ name: String) -> XCUIElement {
        liveActivity.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR label CONTAINS %@", name, ", \(name), ")
        ).firstMatch
    }

    @MainActor
    var liveActivityPager: XCUIElement {
        liveActivity.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Show the next line")).firstMatch
    }

    @MainActor
    func liveActivityElement(containing text: String) -> XCUIElement {
        liveActivity.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    func moveThePhone(to location: CLLocation) {
        XCUIDevice.shared.location = XCUILocation(location: location)
    }

    @MainActor
    private func locationStatus(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["locationPermissionStatus"]
    }

    @MainActor
    private func notificationsStatus(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["notificationsPermissionStatus"]
    }
}
