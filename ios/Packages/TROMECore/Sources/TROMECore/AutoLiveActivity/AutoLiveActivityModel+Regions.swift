import Foundation

extension AutoLiveActivityModel {
    public func handleRegionEvent(_ event: RegionEvent, lastKnownFix: PositionFix?) async {
        guard inputs.locationService.source == .realGPS else {
            services.wakeLog?.record(.decision, "Ignored: a fake position is on")
            return
        }
        endSecondChance(leaving: event)
        if let stationId = event.leftStopStationId {
            await apply(
                configuration.rules.leaveStopArea(of: stationId, state: state, catalog: catalog),
                logsEveryOutcome: true
            )
        }
        if let station = event.enteredRegionId.flatMap(WatchedRegion.arrivalStationId(inRegionId:))
            .flatMap(catalog.station(withId:)) {
            await handleArrival(reportedAt: station, lastKnownFix: lastKnownFix)
            return
        }
        guard let fix = await recentPosition(lastKnownFix: lastKnownFix) else {
            logNoRecentPosition(lastKnownFix)
            return
        }
        if let stationId = event.leftStopStationId, isInsideStopArea(of: stationId, fix) {
            logPositionBeforeLeaving()
            return
        }
        await handle(
            fix,
            maximumAge: AutoLiveActivityRules.maximumMonitoredPositionAge,
            logsEveryOutcome: true,
            leftTheArea: event == .left(regionId: WatchedRegion.refreshId)
        )
    }

    /// The app follows no position in the background, so the plan of the areas changes only at a wake: when the last
    /// position of iOS is too old, the app asks iOS for a new one, as for a reported arrival, to plan again from
    /// where the phone is now.
    private func recentPosition(lastKnownFix: PositionFix?) async -> PositionFix? {
        if let fix = WatchedRegion.recentFix(lastKnownFix, now: configuration.now()) {
            return fix
        }
        let fresh = await freshPosition(waitingAtMost: ReportedArrivalRules.maximumWait)
        return WatchedRegion.recentFix(fresh, now: configuration.now())
    }

    /// A position inside the stop area that iOS says the phone left is older than the exit: deciding on it
    /// would take the rider back to the station, and start a second time as they leave.
    private func isInsideStopArea(of stationId: String, _ fix: PositionFix) -> Bool {
        guard let station = catalog.station(withId: stationId) else { return false }
        return fix.coordinate.distance(to: station.coordinate) <= AutoLiveActivityRules.stopRadiusMeters
    }

    /// Looks at the plan of the areas from a position (`RegionReplanRules`): it chooses the stations around it again,
    /// or keeps them. With `logsAKeptPlan`, a wake that keeps them says why, so that no wake that looks at the plan
    /// stays silent in the record. `leftTheArea` says that iOS just reported the exit of the area around the rider.
    func refreshRegions(around fix: PositionFix?, logsAKeptPlan: Bool = false, leftTheArea: Bool = false) async {
        guard inputs.locationService.source == .realGPS else {
            guard plannedRegions != nil || !hasClearedRegions else { return }
            plannedRegions = nil
            hasClearedRegions = true
            services.wakeLog?.record(.regions, "No region watched: a fake position is on")
            await services.regionWatcher.watch([])
            return
        }
        guard let fix else { return }
        hasClearedRegions = false
        let stopStationId = state.shown?.stationId ?? state.arrivalStationId
        let verdict = RegionReplanRules.verdict(
            position: fix.coordinate,
            accuracyMeters: fix.accuracyMeters,
            stopStationId: stopStationId,
            plan: plannedRegions,
            leftTheArea: leftTheArea
        )
        switch verdict {
        case .keep(let line):
            if logsAKeptPlan {
                services.wakeLog?.record(.regions, line)
            }
        case .plan(let center, let accuracyMeters, let areaAtLeast):
            let regions = StationRegionPlan.regions(
                around: center,
                stopStation: stopStationId.flatMap(catalog.station(withId:)),
                catalog: catalog,
                areaAtLeast: areaAtLeast
            )
            plannedRegions = RegionPlanKey(
                center: center,
                stopStationId: stopStationId,
                accuracyMeters: accuracyMeters,
                areaRadiusMeters: regions.first { $0.id == WatchedRegion.refreshId }?.radiusMeters ?? areaAtLeast
            )
            logPlan(regions, around: center)
            await services.regionWatcher.watch(regions)
        }
    }
}
