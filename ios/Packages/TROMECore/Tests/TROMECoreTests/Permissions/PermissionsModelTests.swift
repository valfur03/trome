import Testing
@testable import TROMECore

/// The Location and Notifications rows of the main screen: each state, whether it turns the card orange, and its fix
/// (the screen shows the state of each permission, with a way to fix it).
@MainActor
@Suite(.bounded)
struct PermissionsModelTests {
    @Test func showsTheLocationAccessOfLaunch() {
        let location = FakeLocationAccess(.whileUsing)

        let model = PermissionsModel(location: location, notifications: FakeNotificationAccess(.allowed))

        #expect(model.location == .whileUsing)
    }

    @Test func showsNoNotificationStateBeforeItIsRead() {
        let model = PermissionsModel(
            location: FakeLocationAccess(.always), notifications: FakeNotificationAccess(.denied)
        )

        #expect(model.notifications == nil)
        #expect(model.notificationsCheck == nil)
    }

    @Test func followsEachLocationAnswerOfTheRider() {
        let location = FakeLocationAccess(.notDecided)
        let model = PermissionsModel(location: location, notifications: FakeNotificationAccess(.allowed))

        location.change(to: .whileUsing)
        #expect(model.location == .whileUsing)

        location.change(to: .always)
        #expect(model.location == .always)
    }

    @Test(arguments: [NotificationAccess.notDecided, .denied, .allowed])
    func readsBothAccessesOnRefresh(notifications: NotificationAccess) async {
        let location = FakeLocationAccess(.notDecided)
        let model = PermissionsModel(location: location, notifications: FakeNotificationAccess(notifications))
        location.access = .denied

        await model.refresh()

        #expect(model.location == .denied)
        #expect(model.notifications == notifications)
    }

    @Test func locationAlwaysIsFine() {
        #expect(PermissionCheck.of(LocationAccess.always) == PermissionCheck(status: .granted))
    }

    @Test(arguments: [LocationAccess.whileUsing, .denied])
    func locationWithoutAlwaysSendsTheRiderToSettingsToChooseAlways(access: LocationAccess) {
        #expect(
            PermissionCheck.of(access) == PermissionCheck(status: .needsAction, fix: .openSettings, asksForAlways: true)
        )
    }

    @Test func locationNotAskedYetAsksTheQuestionOfIOS() {
        #expect(PermissionCheck.of(LocationAccess.notDecided) == PermissionCheck(status: .needsAction, fix: .ask))
    }

    @Test func notificationsOnAreFine() {
        #expect(PermissionCheck.of(NotificationAccess.allowed) == PermissionCheck(status: .granted))
    }

    @Test func notificationsOffSendTheRiderToSettings() {
        #expect(
            PermissionCheck.of(NotificationAccess.denied) == PermissionCheck(status: .needsAction, fix: .openSettings)
        )
    }

    /// The app asks for notifications by itself, after the location questions: nothing for the rider to do yet.
    @Test func notificationsNotAskedYetWaitWithNoFix() {
        #expect(PermissionCheck.of(NotificationAccess.notDecided) == PermissionCheck(status: .waiting))
    }

    @Test(arguments: [
        (LocationAccess.always, NotificationAccess?.none, false),
        (.always, .allowed, false),
        (.always, .notDecided, false),
        (.always, .denied, true),
        (.whileUsing, .allowed, true),
        (.denied, nil, true),
        (.notDecided, .notDecided, true)
    ])
    func turnsTheCardOrangeWhenARowAsksTheRiderToAct(
        location: LocationAccess, notifications: NotificationAccess?, needsAction: Bool
    ) async {
        let model = PermissionsModel(
            location: FakeLocationAccess(location),
            notifications: FakeNotificationAccess(notifications ?? .allowed)
        )
        if notifications != nil {
            await model.refresh()
        }

        #expect(model.needsAction == needsAction)
    }
}

@MainActor
private final class FakeLocationAccess: LocationAccessReader {
    var access: LocationAccess
    var onAccessChange: (() -> Void)?

    init(_ access: LocationAccess) {
        self.access = access
    }

    func change(to access: LocationAccess) {
        self.access = access
        onAccessChange?()
    }
}

@MainActor
private final class FakeNotificationAccess: NotificationAccessReader {
    let answer: NotificationAccess

    init(_ answer: NotificationAccess) {
        self.answer = answer
    }

    func access() async -> NotificationAccess {
        answer
    }
}
