import Foundation
import Observation

/// A location session that the app holds with no position asked: Core Location's way to keep an app "in use" in the
/// background. The app adapter holds it (`CoreLocationHeldSession`, a walk build only).
@MainActor
public protocol HeldLocationSession: AnyObject {
    func hold()
    func release()
}

/// The test switch of a walk build that holds a location session, with no position asked, to learn whether iOS brings
/// back an app swiped from the App Switcher while it holds one. A record only: the app decides nothing on it.
/// Off by default, and off again after each install or update: Apple's forum reports a location indicator stuck until a
/// restart after an update with a session held. On, the session is held again at once at each launch, as Apple asks
/// of an app that iOS launched in the background, and each launch says in the Wake log that it came with the switch on.
@MainActor
@Observable
public final class HeldSessionArm {
    public static let key = "testingTools.heldSession"

    struct State: Codable, Equatable {
        var isOn = false
        var lastOn: Date?
        var lastOff: Date?
        /// The install that turned the switch on: another one turns it off.
        var install: String?
        /// When iOS announced the end of the app while the switch was on: a swipe from the App Switcher.
        var lastSwipe: Date?
    }

    private(set) var state: State
    @ObservationIgnored private let storage: any KeyValueStore
    @ObservationIgnored private let session: any HeldLocationSession
    @ObservationIgnored private let wakeLog: WakeLog?
    /// This install of the app: it changes with each install or update.
    @ObservationIgnored private let install: String
    @ObservationIgnored private let now: @Sendable () -> Date

    public init(
        storage: any KeyValueStore,
        session: any HeldLocationSession,
        wakeLog: WakeLog?,
        install: String,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.storage = storage
        self.session = session
        self.wakeLog = wakeLog
        self.install = install
        self.now = now
        state = storage.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    public var isOn: Bool { state.isOn }
    public var lastOn: Date? { state.lastOn }
    public var lastOff: Date? { state.lastOff }

    /// At each launch, before anything else. With the switch off, it does nothing and writes nothing.
    public func launch() {
        guard state.isOn else { return }
        guard state.install == install else {
            state.isOn = false
            state.lastOff = now()
            state.lastSwipe = nil
            save()
            // The install before may have left its session held: joining it and letting it go ends it, so that no
            // indicator stays from it.
            session.hold()
            session.release()
            wakeLog?.record(.system, "Held session off: the app was installed or updated")
            return
        }
        session.hold()
        wakeLog?.launchMark = "held session on"
        let swipe = state.lastSwipe.map { "swiped away \(WakeProcess.duration(now().timeIntervalSince($0))) before" }
        state.lastSwipe = nil
        save()
        let onFor = state.lastOn.map { " for \(WakeProcess.duration(now().timeIntervalSince($0)))" } ?? ""
        wakeLog?.record(.system, "Held session on\(onFor): held again at launch; \(swipe ?? "no swipe seen before")")
    }

    /// The switch of the Wake log. On holds the session at once, off lets it go at once.
    public func turn(on wanted: Bool) {
        guard wanted != state.isOn else { return }
        state.isOn = wanted
        if wanted {
            state.lastOn = now()
            state.install = install
            session.hold()
            wakeLog?.record(.system, "Held session on: the app holds a location session, and asks for no position")
        } else {
            state.lastOff = now()
            state.lastSwipe = nil
            session.release()
            wakeLog?.record(.system, "Held session off")
        }
        save()
    }

    /// iOS ends the app and says so: a swipe from the App Switcher of an app that runs in the background. A suspended
    /// app hears nothing. The session is not let go: Apple's engineers name a session invalidated at the end of the
    /// app as a cause of an app that iOS does not bring back.
    public func appWillTerminate() {
        guard state.isOn else { return }
        state.lastSwipe = now()
        save()
        wakeLog?.record(.launch, "App swiped away: iOS ends it (held session on)")
    }

    private func save() {
        storage.set(try? JSONEncoder().encode(state), forKey: Self.key)
    }
}
