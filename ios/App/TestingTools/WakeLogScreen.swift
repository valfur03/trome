#if WAKE_LOG
import TROMECore
import SwiftUI

/// The Wake log: what iOS woke the app for and what the app decided, newest first, with the settings that can stop
/// a wake, under the test of the start (`StartTestRow`), the switch of the held session (`HeldSessionRow`) and the
/// mark of a swipe (`SwipeMarkRow`).
/// A debug build opens it from the Testing tools, and a build for a walk from the main screen.
/// Its texts are verbatim, in English but for the test row: a Release build for a walk must add nothing to the String
/// Catalogs.
struct WakeLogScreen: View {
    @Environment(WakeLog.self) private var wakeLog: WakeLog?
    @Environment(LocationService.self) private var locationService
    @State private var phoneState: [String] = []
    @State private var asksToClear = false

    var body: some View {
        List {
            Section {
                StartTestRow()
                HeldSessionRow()
                SwipeMarkRow()
            }
            Section {
                ForEach(phoneState, id: \.self) { line in
                    Text(line)
                }
            } header: {
                Text(verbatim: "Phone now")
            }
            Section {
                if entries.isEmpty {
                    Text(verbatim: "Nothing yet")
                        .foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    WakeLogRow(entry: entry)
                }
            } header: {
                Text(verbatim: "Newest first")
            }
        }
        .navigationTitle(Text(verbatim: "Wake log"))
        // The log may be the only record of a walk, and the trash sits next to Share: one slip must not erase it, so
        // iOS asks first. An alert, not a confirmation dialog: iOS 26 shows a dialog as a popover over the toolbar,
        // where its button covers Share, so a second tap aimed at Share would erase the log.
        .alert(Text(verbatim: "Clear the Wake log?"), isPresented: $asksToClear) {
            Button(role: .cancel) {} label: {
                Text(verbatim: "Cancel")
            }
            Button(role: .destructive) {
                wakeLog?.clear()
            } label: {
                Text(verbatim: "Clear")
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: wakeLog?.report(phone: phoneState) ?? "")
                    .disabled(entries.isEmpty)
                Button(role: .destructive) {
                    asksToClear = true
                } label: {
                    Label { Text(verbatim: "Clear") } icon: { Image(systemName: "trash") }
                }
                .disabled(entries.isEmpty)
                .accessibilityIdentifier("wakeLogClear")
            }
        }
        .task {
            phoneState = await PhoneStateReport.lines(locationSource: locationService.source)
        }
    }

    private var entries: [WakeLogEntry] {
        wakeLog?.entries ?? []
    }
}

private struct WakeLogRow: View {
    let entry: WakeLogEntry

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: NightLook.Spacing.xxSmall) {
                Text(entry.text)
                Text(WakeLog.time(of: entry))
                    .font(NightLook.Fonts.toolCaption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(colour)
        }
    }

    private var icon: String {
        switch entry.kind {
        case .launch: "power"
        case .system: "location.circle"
        case .regions: "map"
        case .decision: "arrow.triangle.branch"
        case .notification: "bell"
        case .silentStart: "dot.radiowaves.up.forward"
        case .trains: "tram"
        case .prim: "doc.text.magnifyingglass"
        }
    }

    private var colour: Color {
        switch entry.kind {
        case .launch: NightLook.Tools.wakeLaunch
        case .system: NightLook.Tools.wakeSystem
        case .regions: NightLook.Tools.wakeRegions
        case .decision: NightLook.Tools.wakeDecision
        case .notification: NightLook.Tools.wakeNotification
        case .silentStart: NightLook.Tools.wakeSilentStart
        case .trains: NightLook.Tools.wakeTrains
        case .prim: NightLook.Tools.wakePRIM
        }
    }
}
#endif
