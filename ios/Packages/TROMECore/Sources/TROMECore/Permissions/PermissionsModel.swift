import Observation

public enum NotificationAccess: Equatable, Sendable {
    case notDecided
    case denied
    case allowed
}

/// The location access that iOS gives the app, and a call each time it changes.
@MainActor
public protocol LocationAccessReader: AnyObject {
    var access: LocationAccess { get }
    var onAccessChange: (() -> Void)? { get set }
}

/// The notification access that iOS gives the app.
@MainActor
public protocol NotificationAccessReader: AnyObject {
    func access() async -> NotificationAccess
}

/// The permissions that the main screen shows, each with its check: whether it is fine, and the way to fix it.
@MainActor
@Observable
public final class PermissionsModel {
    public private(set) var location: LocationAccess
    /// `nil` until the first `refresh()`, so that the screen shows no notification state that it has not read.
    public private(set) var notifications: NotificationAccess?

    private let locationReader: any LocationAccessReader
    private let notificationReader: any NotificationAccessReader

    public init(location: any LocationAccessReader, notifications: any NotificationAccessReader) {
        locationReader = location
        notificationReader = notifications
        self.location = location.access
        location.onAccessChange = { [weak self] in
            guard let self else { return }
            self.location = self.locationReader.access
        }
    }

    public var locationCheck: PermissionCheck {
        .of(location)
    }

    public var notificationsCheck: PermissionCheck? {
        notifications.map(PermissionCheck.of)
    }

    /// Whether a permission that the screen shows asks the rider to act, which turns its card orange.
    public var needsAction: Bool {
        locationCheck.status == .needsAction || notificationsCheck?.status == .needsAction
    }

    public func refresh() async {
        location = locationReader.access
        notifications = await notificationReader.access()
    }
}
