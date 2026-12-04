import Foundation

/// The question of iOS for notifications. The app sends no notification of its own: it asks, after the location
/// questions, because the start of the Live Activity by the server may need it.
@MainActor
public protocol NotificationPermission: AnyObject {
    func requestAuthorization() async
}

@MainActor
public protocol StationRegionWatcher: AnyObject {
    func watch(_ regions: [WatchedRegion]) async
    /// What iOS holds for each area that it keeps for the app; empty when iOS watches none. Only the Wake log reads it.
    func holds() async -> [String: RegionHold]
}

/// The coarse moves and the visits that iOS delivers, in every build: iOS wakes a suspended app for them more often
/// than for the area of a station, so the model decides an arrival on their position, and writes them in the Wake log.
@MainActor
public protocol WakeTriggerWatcher: AnyObject {
    /// Each event, with the background time that iOS still gave the app when it came. It gives back the decision on
    /// the event, which may wait for a position and an ask to the server: the app keeps running in the background
    /// until it ends, as for the area of a station, since iOS suspends an app soon after it wakes it.
    var onEvent: (@MainActor (WakeTriggerEvent, _ backgroundTimeRemaining: TimeInterval) -> Task<Void, Never>?)? {
        get set
    }
    /// Which triggers are on: once at the start, then at each change.
    var onStatus: (@MainActor (WakeTriggerStatus) -> Void)? { get set }
    func start()
}

/// The areas that iOS watches for the app: the identifiers that iOS keeps, also the ones it refused to watch.
@MainActor
public protocol RegionMonitor: AnyObject {
    var identifiers: [String] { get async }
    func add(_ region: WatchedRegion) async
    func remove(_ id: String) async
}

/// Keeps the app running in the background while a Live Activity shows, and gives its positions.
/// iOS stops the position stream of `LocationService` about 10 seconds after the app leaves the screen,
/// unless the app still counts as in use; the updates of the keeper go on with the location Always,
/// so the switch and the end use them.
@MainActor
public protocol BackgroundLocationKeeper: AnyObject {
    var onPosition: (@MainActor (PositionFix) -> Void)? { get set }
    func begin()
    func end()
}

public struct AutoLiveActivityStore {
    public static let key = "autoLiveActivity.state"
    static let planKey = "autoLiveActivity.regionPlan"

    private let storage: any KeyValueStore

    public init(storage: any KeyValueStore) {
        self.storage = storage
    }

    public func load() -> AutoLiveActivityState {
        guard let data = storage.data(forKey: Self.key),
              let state = try? JSONDecoder().decode(AutoLiveActivityState.self, from: data) else {
            return AutoLiveActivityState()
        }
        return state
    }

    public func save(_ state: AutoLiveActivityState) {
        storage.set(try? JSONEncoder().encode(state), forKey: Self.key)
    }

    /// Where the areas that iOS keeps were chosen: nil before the first plan, and with a fake position on.
    func loadPlan() -> RegionPlanKey? {
        storage.data(forKey: Self.planKey).flatMap { try? JSONDecoder().decode(RegionPlanKey.self, from: $0) }
    }

    func savePlan(_ plan: RegionPlanKey?) {
        storage.set(plan.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.planKey)
    }
}

extension AutoLiveActivityModel {
    public struct Inputs {
        public let locationService: LocationService
        public let permission: any LocationPermission
        public let screenTrains: NextTrainsModel
        public let liveActivityTrains: NextTrainsModel
        public let automaticMode: AutomaticModeModel

        public init(
            locationService: LocationService,
            permission: any LocationPermission,
            screenTrains: NextTrainsModel,
            liveActivityTrains: NextTrainsModel,
            automaticMode: AutomaticModeModel
        ) {
            self.locationService = locationService
            self.permission = permission
            self.screenTrains = screenTrains
            self.liveActivityTrains = liveActivityTrains
            self.automaticMode = automaticMode
        }
    }

    public struct Services {
        public let notifications: any NotificationPermission
        public let regionWatcher: any StationRegionWatcher
        public let locationKeeper: any BackgroundLocationKeeper
        public let liveActivityChanges: any LiveActivityWatcher
        public let wakeLog: WakeLog?
        /// Nil in a build with no push code (a free Apple ID, or a Release build until the silent start is on),
        /// and in a build with no server: no Live Activity then starts in the background, and the wake log says so.
        public let silentStart: SilentStart?
        /// Nil in a build with no Wake log, which asks iOS for no coarse move and no visit.
        public let wakeTriggers: (any WakeTriggerWatcher)?

        public init(
            notifications: any NotificationPermission,
            regionWatcher: any StationRegionWatcher,
            locationKeeper: any BackgroundLocationKeeper,
            liveActivityChanges: any LiveActivityWatcher,
            wakeLog: WakeLog? = nil,
            silentStart: SilentStart? = nil,
            wakeTriggers: (any WakeTriggerWatcher)? = nil
        ) {
            self.notifications = notifications
            self.regionWatcher = regionWatcher
            self.locationKeeper = locationKeeper
            self.liveActivityChanges = liveActivityChanges
            self.wakeLog = wakeLog
            self.silentStart = silentStart
            self.wakeTriggers = wakeTriggers
        }
    }

    public struct Configuration {
        public let store: AutoLiveActivityStore
        public let rules: AutoLiveActivityRules
        public let now: @Sendable () -> Date
        public let sleep: @Sendable (Duration) async throws -> Void

        public init(
            store: AutoLiveActivityStore,
            rules: AutoLiveActivityRules = AutoLiveActivityRules(),
            now: @escaping @Sendable () -> Date = { Date() },
            sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        ) {
            self.store = store
            self.rules = rules
            self.now = now
            self.sleep = sleep
        }
    }
}
