import CoreLocation
import TROMECore
import UIKit

/// The two cheap triggers of iOS that can bring back a closed app with no GPS, besides the station areas: the
/// significant-change service (a coarse move, 500 m or more) and visits. iOS keeps both through the end of the app and
/// launches it in the background for their next event, so the app starts them again at each launch, as Apple asks.
/// Every build asks for them: iOS wakes a suspended app for them, and the app decides an arrival on their position.
/// Apple calls them its low-power services, and visits its most power-efficient one.
@MainActor
final class CoreLocationWakeTriggers: NSObject {
    var onEvent: (@MainActor (WakeTriggerEvent, _ backgroundTimeRemaining: TimeInterval) -> Task<Void, Never>?)?
    var onStatus: (@MainActor (WakeTriggerStatus) -> Void)?

    private let manager = CLLocationManager()
    private let switches: WakeTriggerSwitches
    private var status: WakeTriggerStatus?

    init(switches: WakeTriggerSwitches) {
        self.switches = switches
        super.init()
        manager.delegate = self
    }
}

extension CoreLocationWakeTriggers: WakeTriggerWatcher {
    func start() {
        apply()
    }

    /// Starts the services that the switches leave on once the location is Always, which iOS needs to launch the app
    /// for them, and stops a service whose switch is off. Writes the status when it changes.
    private func apply() {
        let hasAlways = manager.authorizationStatus == .authorizedAlways
        let status = WakeTriggerStatus(
            hasAlways: hasAlways,
            coarseMoves: Self.service(
                isOn: switches.coarseMoves,
                isAvailable: CLLocationManager.significantLocationChangeMonitoringAvailable()
            ),
            visits: Self.service(isOn: switches.visits, isAvailable: true)
        )
        if !switches.coarseMoves {
            manager.stopMonitoringSignificantLocationChanges()
        }
        if !switches.visits {
            manager.stopMonitoringVisits()
        }
        if hasAlways, status.coarseMoves == .asked {
            manager.startMonitoringSignificantLocationChanges()
        }
        if hasAlways, status.visits == .asked {
            manager.startMonitoringVisits()
        }
        guard status != self.status else { return }
        self.status = status
        onStatus?(status)
    }

    private static func service(isOn: Bool, isAvailable: Bool) -> WakeTriggerStatus.Service {
        guard isOn else { return .offInTheCode }
        return isAvailable ? .asked : .unavailable
    }

    /// Keeps the app running in the background until the app has decided on the event.
    private func deliver(_ event: WakeTriggerEvent) {
        let wakeTime = WakeTriggerTime()
        let decision = onEvent?(event, UIApplication.shared.backgroundTimeRemaining)
        Task {
            await decision?.value
            wakeTime.end()
        }
    }
}

extension CoreLocationWakeTriggers: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let events = locations.compactMap { location in
            Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude).map {
                WakeTriggerEvent(
                    kind: .coarseMove,
                    place: $0,
                    accuracyMeters: location.horizontalAccuracy,
                    date: location.timestamp
                )
            }
        }
        MainActor.assumeIsolated {
            events.forEach(deliver)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        guard let place = Coordinate(latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude) else {
            return
        }
        let event = WakeTriggerEvent(
            kind: .visit(
                arrival: visit.arrivalDate == .distantPast ? nil : visit.arrivalDate,
                departure: visit.departureDate == .distantFuture ? nil : visit.departureDate
            ),
            place: place,
            accuracyMeters: visit.horizontalAccuracy,
            date: nil
        )
        MainActor.assumeIsolated {
            deliver(event)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {}

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            apply()
        }
    }
}

/// Asks iOS for time to decide on a coarse move or a visit, as the area of a station does: the app may wait several
/// seconds for a position, then ask the server, and iOS suspends an app soon after it wakes it.
@MainActor
private final class WakeTriggerTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    init() {
        task = UIApplication.shared.beginBackgroundTask(withName: "Wake trigger") { [weak self] in
            self?.end()
        }
    }

    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
