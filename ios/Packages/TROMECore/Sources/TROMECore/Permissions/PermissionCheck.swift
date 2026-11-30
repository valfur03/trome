/// What the main screen shows for one permission: whether it is fine, and the way to fix it.
public struct PermissionCheck: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case granted
        case needsAction
        /// The app asks for it by itself, later: nothing to do now.
        case waiting
    }

    public enum Fix: Equatable, Sendable {
        /// Only the Settings app can change the answer.
        case openSettings
        /// iOS has not asked yet: the app asks its question now.
        case ask
    }

    public let status: Status
    public let fix: Fix?
    /// The rider must choose Always in Settings: the Live Activity starts by itself only with it.
    public let asksForAlways: Bool

    init(status: Status, fix: Fix? = nil, asksForAlways: Bool = false) {
        self.status = status
        self.fix = fix
        self.asksForAlways = asksForAlways
    }

    public static func of(_ access: LocationAccess) -> PermissionCheck {
        switch access {
        case .always:
            PermissionCheck(status: .granted)
        case .whileUsing, .denied:
            PermissionCheck(status: .needsAction, fix: .openSettings, asksForAlways: true)
        case .notDecided:
            PermissionCheck(status: .needsAction, fix: .ask)
        }
    }

    public static func of(_ access: NotificationAccess) -> PermissionCheck {
        switch access {
        case .allowed:
            PermissionCheck(status: .granted)
        case .denied:
            PermissionCheck(status: .needsAction, fix: .openSettings)
        case .notDecided:
            PermissionCheck(status: .waiting)
        }
    }
}
