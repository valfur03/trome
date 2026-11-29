import AppIntents
import TROMECore
import SwiftUI
import UIKit

@main
struct TROMEApp: App {
    #if SILENT_START
    @UIApplicationDelegateAdaptor private var pushRegistration: PushRegistrationAppDelegate
    #endif
    @State private var locationService: LocationService
    @State private var nearestStationModel: NearestStationModel
    @State private var permissionsModel: PermissionsModel
    @State private var currentStationModel: CurrentStationModel
    @State private var nextTrainsModel: NextTrainsModel
    @State private var liveActivityModel: StationLiveActivityModel
    @State private var autoLiveActivityModel: AutoLiveActivityModel
    @State private var automaticModeModel: AutomaticModeModel
    #if WAKE_LOG
    @State private var heldSessionArm: HeldSessionArm
    #endif
    private let stationCatalog: StationCatalog
    private let regionWatcher: CoreLocationStationRegionWatcher
    private let primConfiguration = Self.primConfigurationOfThisBuild()
    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ""

    init() {
        let locationService = LocationService.makeForThisBuild()
        let stationCatalog = Self.loadStationCatalog()
        let permission = CoreLocationPermission()
        let currentStationModel = CurrentStationModel(
            catalog: stationCatalog,
            store: CurrentStationStore(storage: UserDefaults.standard)
        )
        let regionWatcher = Self.makeRegionWatcher(catalog: stationCatalog, locationService: locationService)
        #if WAKE_LOG
        let heldSessionArm = Self.makeHeldSessionArm(wakeLog: regionWatcher.wakeLog)
        #endif
        let departuresProvider = Self.departuresProvider(primConfiguration, walkRecord: regionWatcher.wakeLog)
        let nextTrainsModel = NextTrainsModel(provider: departuresProvider, catalog: stationCatalog)
        let liveActivityClient = ActivityKitStationLiveActivityClient()
        let liveActivityModel = Self.makeLiveActivityModel(client: liveActivityClient)
        let automaticModeModel = AutomaticModeModel(store: AutomaticModeStore(storage: UserDefaults.standard))
        let autoLiveActivityModel = Self.makeAutoLiveActivityModel(
            catalog: stationCatalog,
            liveActivity: liveActivityModel,
            inputs: .init(
                locationService: locationService,
                permission: permission,
                screenTrains: nextTrainsModel,
                liveActivityTrains: NextTrainsModel(provider: departuresProvider, catalog: stationCatalog),
                automaticMode: automaticModeModel
            ),
            regionWatcher: regionWatcher,
            liveActivityChanges: liveActivityClient
        )
        Self.connectSystemEvents(
            to: autoLiveActivityModel, liveActivity: liveActivityModel, regionWatcher: regionWatcher
        )

        #if DEBUG
        autoLiveActivityModel.endLiveActivityIfAsked(by: ProcessInfo.processInfo.arguments)
        #endif
        self.stationCatalog = stationCatalog
        _permissionsModel = State(initialValue: PermissionsModel(locationPermission: permission))
        self.regionWatcher = regionWatcher
        _locationService = State(initialValue: locationService)
        _nearestStationModel = State(
            initialValue: NearestStationModel(
                permission: permission,
                locationService: locationService,
                catalog: stationCatalog
            )
        )
        _currentStationModel = State(initialValue: currentStationModel)
        _nextTrainsModel = State(initialValue: nextTrainsModel)
        _liveActivityModel = State(initialValue: liveActivityModel)
        _autoLiveActivityModel = State(initialValue: autoLiveActivityModel)
        _automaticModeModel = State(initialValue: automaticModeModel)
        #if WAKE_LOG
        _heldSessionArm = State(initialValue: heldSessionArm)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            mainScreen
            .environment(locationService)
            .environment(currentStationModel)
            .environment(nextTrainsModel)
            .environment(liveActivityModel)
            .environment(autoLiveActivityModel)
            .environment(automaticModeModel)
            .environment(\.stationCatalog, stationCatalog)
            .environment(\.appName, appName)
            #if WAKE_LOG
            .environment(regionWatcher.wakeLog)
            .environment(heldSessionArm)
            #endif
        }
    }

    private var mainScreen: ContentView {
        var screen = ContentView(
            nearestStationModel: nearestStationModel,
            permissions: permissionsModel,
            primConfiguration: primConfiguration
        )
        #if DEBUG
        screen.showsTestingToolsLink = TestingToolsLink.isShown(launchArguments: ProcessInfo.processInfo.arguments)
        #endif
        return screen
    }

    private static func loadStationCatalog() -> StationCatalog {
        do {
            return try StationCatalog.bundled()
        } catch {
            fatalError("The bundled station list cannot be read: \(error)")
        }
    }

    private static func makeLiveActivityModel(
        client: ActivityKitStationLiveActivityClient
    ) -> StationLiveActivityModel {
        var sendsAsTheServer = false
        #if DEBUG
        sendsAsTheServer = ProcessInfo.processInfo.arguments.contains(StationLiveActivityModel.sendsAsTheServerArgument)
        #endif
        return StationLiveActivityModel(
            client: client,
            store: StationLiveActivityInputsStore(storage: UserDefaults.standard),
            pageChoices: LinesPageChoiceStore.ofThisApp(),
            sendsAsTheServer: sendsAsTheServer
        )
    }

    private static func makeAutoLiveActivityModel(
        catalog: StationCatalog,
        liveActivity: StationLiveActivityModel,
        inputs: AutoLiveActivityModel.Inputs,
        regionWatcher: CoreLocationStationRegionWatcher,
        liveActivityChanges: ActivityKitStationLiveActivityClient
    ) -> AutoLiveActivityModel {
        AutoLiveActivityModel(
            catalog: catalog,
            liveActivity: liveActivity,
            inputs: inputs,
            services: .init(
                notifications: UserNotificationPermission(),
                regionWatcher: regionWatcher,
                locationKeeper: CoreLocationBackgroundLocationKeeper(),
                liveActivityChanges: liveActivityChanges,
                wakeLog: regionWatcher.wakeLog,
                silentStart: silentStartOfThisBuild(wakeLog: regionWatcher.wakeLog),
                wakeTriggers: wakeTriggersOfThisBuild()
            ),
            configuration: .init(
                store: AutoLiveActivityStore(storage: UserDefaults.standard),
                rules: AutoLiveActivityRules(
                    maximumDuration: liveActivityMaximumDuration(),
                    exampleDuration: exampleDuration()
                )
            )
        )
    }

    private static func connectSystemEvents(
        to autoLiveActivityModel: AutoLiveActivityModel,
        liveActivity: StationLiveActivityModel,
        regionWatcher: CoreLocationStationRegionWatcher
    ) {
        AppDependencyManager.shared.add(dependency: autoLiveActivityModel)
        AppDependencyManager.shared.add(dependency: liveActivity)
        regionWatcher.onWake = { [weak autoLiveActivityModel] event, lastKnownFix in
            await autoLiveActivityModel?.handleRegionEvent(event, lastKnownFix: lastKnownFix)
        }
        Task { await regionWatcher.resume() }
    }

    private static func makeRegionWatcher(
        catalog: StationCatalog,
        locationService: LocationService
    ) -> CoreLocationStationRegionWatcher {
        let regionWatcher = CoreLocationStationRegionWatcher()
        #if WAKE_LOG
        let wakeLog = WakeLog(storage: UserDefaults.standard)
        wakeLog.recordLaunch(locationSource: locationService.source)
        regionWatcher.wakeLog = wakeLog
        regionWatcher.catalog = catalog
        #endif
        return regionWatcher
    }

    #if WAKE_LOG
    /// The test switch that holds a location session (`ios/guide/testing-tools.md`): made at the start of each launch,
    /// so that a launch that iOS made in the background holds the session again at once, as Apple asks.
    private static func makeHeldSessionArm(wakeLog: WakeLog?) -> HeldSessionArm {
        let arm = HeldSessionArm(
            storage: UserDefaults.standard,
            session: CoreLocationHeldSession(),
            wakeLog: wakeLog,
            install: CoreLocationHeldSession.install()
        )
        arm.launch()
        NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak arm] _ in
            MainActor.assumeIsolated {
                arm?.appWillTerminate()
            }
        }
        return arm
    }
    #endif

    private static func primConfigurationOfThisBuild() -> PRIMConfiguration? {
        #if DEBUG
        PRIMConfiguration(infoDictionary: Bundle.main.infoDictionary)
        #else
        nil
        #endif
    }

    /// The provider of the train times. With the Wake log, it writes there the few PRIM entries of `PRIMWalkRecord`.
    private static func departuresProvider(
        _ primConfiguration: PRIMConfiguration?,
        walkRecord: WakeLog?
    ) -> (any DeparturesProvider)? {
        #if DEBUG
        let fakeTrains = FakeTrainsStore(storage: UserDefaults.standard).launch(with: ProcessInfo.processInfo.arguments)
        fakeTrains.log(hasTrainDataKey: primConfiguration != nil)
        if let fakeProvider = fakeTrains.provider {
            return fakeProvider
        }
        return primConfiguration.map {
            PRIMDeparturesProvider.loggingEachAnswer(apiKey: $0.apiKey, walkRecord: walkRecord)
        }
        #else
        return TrainServerConfiguration(infoDictionary: Bundle.main.infoDictionary).map { server in
            PRIMDeparturesProvider(
                source: .server(server),
                httpClient: URLSession(configuration: .ephemeral),
                walkRecord: walkRecord
            )
        }
        #endif
    }

    /// The start of the Live Activity through the server, with no notification and no tap. Its push code is compiled
    /// only into a build that a paid team signs: every Release build, and a Debug build with `TROME_SILENT_START` in
    /// `ios/Config/Local.xcconfig`. A free Apple ID cannot sign the push capability, so its builds start the Live
    /// Activity only with the app open.
    /// Such a build asks iOS for the start token at every launch, with no server too (`ActivityKitStartTokens`).
    private static func silentStartOfThisBuild(wakeLog: WakeLog?) -> SilentStart? {
        #if SILENT_START
        let tokens = ActivityKitStartTokens.listen(wakeLog: wakeLog)
        guard let server = TrainServerConfiguration(infoDictionary: Bundle.main.infoDictionary) else {
            wakeLog?.record(.silentStart, "Silent start off: this build has no server")
            return nil
        }
        return SilentStart(
            starter: ServerLiveActivityStarter(server: server, httpClient: URLSession(configuration: .ephemeral)),
            tokens: tokens,
            wakeLog: wakeLog,
            backgroundTimeRemaining: { UIApplication.shared.backgroundTimeRemaining }
        )
        #else
        nil
        #endif
    }

    /// The coarse moves and visits that a walk build asks iOS for, to learn which one brings a swiped app back
    /// (`ios/guide/testing-tools.md`). Each switch turns one off alone; the app decides nothing on their events.
    /// A build with no Wake log asks for neither.
    private static func wakeTriggersOfThisBuild() -> (any WakeTriggerWatcher)? {
        #if WAKE_LOG
        return CoreLocationWakeTriggers(switches: WakeTriggerSwitches(coarseMoves: true, visits: true))
        #else
        CoreLocationWakeTriggers.stopTheOnesThatAWalkBuildLeftOn()
        return nil
        #endif
    }

    private static func liveActivityMaximumDuration() -> TimeInterval {
        #if DEBUG
        let override = UserDefaults.standard.double(forKey: "liveActivityMaximumDuration")
        if override > 0 {
            return override
        }
        #endif
        return AutoLiveActivityRules.defaultMaximumDuration
    }

    private static func exampleDuration() -> TimeInterval {
        #if DEBUG
        let override = UserDefaults.standard.double(forKey: "exampleDuration")
        if override > 0 {
            return override
        }
        #endif
        return AutoLiveActivityRules.defaultExampleDuration
    }
}
