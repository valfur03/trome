import ActivityKit
import Foundation
import TROMECore
import Synchronization

@MainActor
final class ActivityKitStationLiveActivityClient: StationLiveActivityClient {
    private nonisolated static var runningActivities: [Activity<StationActivityAttributes>] {
        Activity<StationActivityAttributes>.activities.filter {
            $0.activityState == .active || $0.activityState == .stale
        }
    }

    private nonisolated let idsEndedByTheApp = Mutex<Set<String>>([])
    private var followedIds: Set<String> = []
    /// The last Live Activity that the app followed, and the end state that its updates gave: the end state of the
    /// one that the app finds gone.
    private var lastFollowed: Activity<StationActivityAttributes>?
    private var reportedEndStates: [String: LiveActivityEndState] = [:]
    private var idsStartedByTheApp: Set<String> = []
    private var onRemoval: (@MainActor (LiveActivityRemoval) -> Void)?
    private var onAppearance: (@MainActor () -> Void)?

    init() {
        #if DEBUG
        Self.logLaunch(Activity<StationActivityAttributes>.activities)
        #endif
        Activity<StationActivityAttributes>.activities.forEach(follow)
        Task { [weak self] in
            for await activity in Activity<StationActivityAttributes>.activityUpdates {
                self?.follow(activity)
                self?.reportAppearance(of: activity)
            }
        }
    }

    var isShowing: Bool {
        !Self.runningActivities.isEmpty
    }

    var shownContent: StationActivityAttributes.ContentState? {
        Self.runningActivities.first?.content.state
    }

    var shownActivityID: String? {
        Self.runningActivities.first?.id
    }

    var areActivitiesEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func start(_ content: StationActivityAttributes.ContentState) throws -> String {
        guard areActivitiesEnabled else {
            throw StationLiveActivityError.turnedOff
        }
        let activity: Activity<StationActivityAttributes>
        do {
            activity = try Activity.request(
                attributes: StationActivityAttributes(),
                content: ActivityContent(state: content, staleDate: content.staleDate),
                pushType: nil
            )
        } catch let error as ActivityAuthorizationError {
            throw LiveActivityRequestError(isRefusal: true, reason: Self.reason(of: error))
        } catch {
            let error = error as NSError
            throw LiveActivityRequestError(isRefusal: false, reason: "\(error.domain) \(error.code)")
        }
        idsStartedByTheApp.insert(activity.id)
        #if DEBUG
        Self.log(content, sentBy: "start")
        #endif
        return activity.id
    }

    func heldStates() -> [String: LiveActivityHeldState] {
        Dictionary(
            Activity<StationActivityAttributes>.activities.map { ($0.id, LiveActivityHeldState($0.activityState)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    nonisolated func update(_ content: StationActivityAttributes.ContentState) async {
        let activities = Self.runningActivities
        #if DEBUG
        if !activities.isEmpty {
            Self.log(content, sentBy: "update")
        }
        #endif
        for activity in activities {
            await activity.update(ActivityContent(state: content, staleDate: content.staleDate))
        }
    }

    nonisolated func end() async {
        let activities = Activity<StationActivityAttributes>.activities
        #if DEBUG
        Self.logEnd(of: activities)
        #endif
        idsEndedByTheApp.withLock { $0.formUnion(activities.map(\.id)) }
        for activity in activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func follow(_ activity: Activity<StationActivityAttributes>) {
        guard followedIds.insert(activity.id).inserted else { return }
        lastFollowed = activity
        #if DEBUG
        Self.logFollowed(activity)
        #endif
        Task { [weak self] in
            var isReported = false
            for await state in activity.activityStateUpdates {
                #if DEBUG
                Self.log(state, of: activity.id)
                #endif
                guard let endState = LiveActivityEndState(state) else { continue }
                self?.reportedEndStates[activity.id] = endState
                guard !isReported else { continue }
                isReported = true
                self?.reportRemoval(of: activity.id)
            }
            #if DEBUG
            Self.logEndOfStateUpdates(of: activity.id)
            #endif
        }
    }

    /// A Live Activity that the app did not start, while it runs: the one that the server's push started.
    private func reportAppearance(of activity: Activity<StationActivityAttributes>) {
        guard !idsStartedByTheApp.contains(activity.id), activity.activityState == .active else { return }
        onAppearance?()
    }

    private func reportRemoval(of id: String) {
        let endedByTheApp = idsEndedByTheApp.withLock { $0.contains(id) }
        onRemoval?(
            LiveActivityRemoval(
                endedByTheApp: endedByTheApp,
                activitiesAreEnabled: ActivityAuthorizationInfo().areActivitiesEnabled
            )
        )
    }
}

extension ActivityKitStationLiveActivityClient: LiveActivityWatcher {
    var endState: LiveActivityEndState? {
        guard let activity = lastFollowed else { return nil }
        return reportedEndStates[activity.id] ?? LiveActivityEndState(activity.activityState)
    }

    func watchRemovals(_ onRemoval: @escaping @MainActor (LiveActivityRemoval) -> Void) {
        self.onRemoval = onRemoval
    }

    func watchAppearances(_ onAppearance: @escaping @MainActor () -> Void) {
        self.onAppearance = onAppearance
    }
}

private extension LiveActivityHeldState {
    init(_ state: ActivityState) {
        switch state {
        case .pending: self = .pending
        case .active: self = .active
        case .stale: self = .stale
        case .ended: self = .ended
        case .dismissed: self = .dismissed
        @unknown default: self = .unknown("\(state)")
        }
    }
}

private extension ActivityKitStationLiveActivityClient {
    /// The name of the case that iOS gives: it never holds a position or a key.
    static let reasons: [ActivityAuthorizationError: String] = [
        .attributesTooLarge: "attributesTooLarge",
        .unsupported: "unsupported",
        .denied: "denied",
        .globalMaximumExceeded: "globalMaximumExceeded",
        .targetMaximumExceeded: "targetMaximumExceeded",
        .unsupportedTarget: "unsupportedTarget",
        .visibility: "visibility",
        .persistenceFailure: "persistenceFailure",
        .missingProcessIdentifier: "missingProcessIdentifier",
        .unentitled: "unentitled",
        .malformedActivityIdentifier: "malformedActivityIdentifier",
        .reconnectNotPermitted: "reconnectNotPermitted"
    ]

    static func reason(of error: ActivityAuthorizationError) -> String {
        reasons[error] ?? "ActivityAuthorizationError \((error as NSError).code)"
    }
}

private extension LiveActivityEndState {
    init?(_ state: ActivityState) {
        switch state {
        case .ended: self = .ended
        case .dismissed: self = .dismissed
        default: return nil
        }
    }
}
