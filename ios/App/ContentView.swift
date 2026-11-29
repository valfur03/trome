import TROMECore
import SwiftUI

struct ContentView: View {
    let nearestStationModel: NearestStationModel
    let permissions: PermissionsModel
    let primConfiguration: PRIMConfiguration?
    #if DEBUG
    var showsTestingToolsLink = true
    #endif

    @Environment(LocationService.self) private var locationService
    @Environment(AutoLiveActivityModel.self) private var autoLiveActivity
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appName) private var appName

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NightLook.cardSpacing) {
                    Text(verbatim: appName)
                        .font(NightLook.Fonts.screenTitle)
                        .foregroundStyle(NightLook.text)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("appTitle")
                        .padding(.horizontal, NightLook.pageTextInset)
                    ServerOutSection()
                    UpdateTheAppSection()
                    LiveActivityStateSection()
                    ExampleRow()
                    AutomaticModeSection()
                    PermissionsSection(permissions: permissions, nearestStationModel: nearestStationModel)
                    #if DEBUG
                    if case .fake(let fakePosition) = locationService.source {
                        Label("Fake position: \(fakePosition.name)", systemImage: "location.slash.fill")
                            .font(NightLook.Fonts.smallMark)
                            .foregroundStyle(NightLook.attention)
                            .accessibilityIdentifier("fakePositionBanner")
                            .padding(.horizontal, NightLook.pageTextInset)
                    }
                    #endif
                    AboutSection()
                    VStack(alignment: .leading, spacing: NightLook.Spacing.medium) {
                        TrainDataSourceNotice()
                        StationDataSourceNotice()
                    }
                    .font(NightLook.Fonts.explanation)
                    .foregroundStyle(NightLook.secondaryText)
                    .tint(NightLook.link)
                    .padding(.horizontal, NightLook.pageTextInset)
                }
                .padding(.horizontal, NightLook.pageMargin)
                .padding(.bottom, NightLook.pageMargin)
            }
            .background(NightLook.page.ignoresSafeArea())
            #if WAKE_LOG && !DEBUG
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    WakeLogLink()
                }
            }
            #endif
            #if DEBUG
            .toolbar {
                if showsTestingToolsLink {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink("Testing tools") {
                            TestingToolsView(
                                nearestStationModel: nearestStationModel,
                                primConfiguration: primConfiguration
                            )
                        }
                        .accessibilityIdentifier("testingTools")
                    }
                }
            }
            #endif
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            UITestScenePhaseMark(isActive: scenePhase == .active)
        }
        #endif
        .onChange(of: scenePhase, initial: true) {
            autoLiveActivity.setAppPhase(AppPhase(scenePhase))
            guard scenePhase == .active else { return }
            Task { await permissions.refresh() }
            Task {
                await nearestStationModel.refresh()
                await autoLiveActivity.appDidBecomeActive()
            }
        }
        .onChange(of: autoLiveActivity.hasAskedNotificationQuestion) {
            Task { await permissions.refresh() }
        }
    }
}

private extension AppPhase {
    init(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .active: self = .active
        case .inactive: self = .inactive
        default: self = .background
        }
    }
}
