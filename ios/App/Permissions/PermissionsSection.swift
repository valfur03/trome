import TROMECore
import SwiftUI
import UIKit

struct PermissionsSection: View {
    let permissions: PermissionsModel
    let nearestStationModel: NearestStationModel

    var body: some View {
        let rows = [locationRow] + (permissions.notifications.map { [notificationsRow($0)] } ?? [])
        NightCard(isProblem: permissions.needsAction) {
            ForEach(rows.indices, id: \.self) { index in
                if index > 0 {
                    NightDivider()
                }
                rows[index]
            }
        }
    }

    private var locationRow: PermissionRow {
        PermissionRow(
            title: "Location",
            state: locationState,
            check: permissions.locationCheck,
            kind: .location,
            ask: {
                Task {
                    await nearestStationModel.refresh()
                    await permissions.refresh()
                }
            }
        )
    }

    private var locationState: LocalizedStringKey {
        switch permissions.location {
        case .always: "Always"
        case .whileUsing: "While Using the App"
        case .denied: "Off"
        case .notDecided: "Not asked yet"
        }
    }

    private func notificationsRow(_ notifications: NotificationAccess) -> PermissionRow {
        let state: LocalizedStringKey = switch notifications {
        case .allowed: "On"
        case .denied: "Off"
        case .notDecided: "Not asked yet"
        }
        return PermissionRow(title: "Notifications", state: state, check: .of(notifications), kind: .notifications)
    }
}

private struct PermissionRow: View {
    enum Kind: String {
        case location
        case notifications
    }

    let title: LocalizedStringKey
    let state: LocalizedStringKey
    let check: PermissionCheck
    let kind: Kind
    var ask: () -> Void = {}

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: NightLook.Spacing.medium) {
            StateRow(state: state, kind: pill) {
                Text(title)
                    .font(NightLook.Fonts.rowTitle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("\(kind.rawValue)PermissionStatus")
            if check.asksForAlways {
                Text("Choose Always")
                    .font(NightLook.Fonts.explanation)
                    .foregroundStyle(NightLook.secondaryText)
                    .accessibilityIdentifier("\(kind.rawValue)PermissionHint")
            }
            fixButton
                .buttonStyle(.problem)
        }
    }

    private var pill: StatePill.Kind {
        switch check.status {
        case .granted: .fine
        case .needsAction: .problem
        case .waiting: .neutral(systemImage: "hourglass")
        }
    }

    @ViewBuilder
    private var fixButton: some View {
        switch check.fix {
        case .openSettings:
            Button("Open Settings") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(url)
            }
            .accessibilityIdentifier("\(kind.rawValue)SettingsButton")
        case .ask:
            Button("Continue", action: ask)
                .accessibilityIdentifier("\(kind.rawValue)FixButton")
        case nil:
            EmptyView()
        }
    }
}
