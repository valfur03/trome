import Foundation

extension AutoLiveActivityModel {
    /// Asks iOS to show the Live Activity of the station, and writes its answer after the line of the decision; for a
    /// start that iOS took, the state in which iOS holds it a few seconds later. Two lines at most for each request.
    func startLiveActivity(at station: Station, trains: NextTrainsState, example: Bool = false) async {
        let askedAt = configuration.now()
        guard let answer = await liveActivity.start(station: station, trains: trains),
              let wakeLog = services.wakeLog else {
            return
        }
        wakeLog.record(.decision, answer.line(at: station) + (example ? ", example" : ""))
        guard case .shown(let id) = answer else { return }
        checkLater(LiveActivityShowCheck(station: station, start: .app(activityID: id), askedAt: askedAt))
    }

    /// The ids of the Live Activities that iOS holds before the server's push: the one that the push brings is new.
    func heldBeforeTheServersStart() -> Set<String> {
        services.wakeLog == nil ? [] : Set(liveActivity.heldStates().keys)
    }

    func checkTheServersStart(at station: Station, heldBefore: Set<String>, askedAt: Date) {
        checkLater(LiveActivityShowCheck(station: station, start: .server(heldBefore: heldBefore), askedAt: askedAt))
    }

    /// The line comes when the app runs after the wait: iOS may suspend a woken app before, and the line then says
    /// how late it was read.
    private func checkLater(_ check: LiveActivityShowCheck) {
        guard let wakeLog = services.wakeLog else { return }
        Task { [weak self, sleep = configuration.sleep] in
            do {
                try await sleep(LiveActivityShowCheck.delay)
            } catch {
                return
            }
            guard let self else { return }
            wakeLog.record(check.kind, check.line(
                held: liveActivity.heldStates(),
                activitiesAreEnabled: liveActivity.activitiesAreEnabledNow,
                now: configuration.now()
            ))
        }
    }
}
