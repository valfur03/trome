import Foundation
import Observation

public struct WakeLogEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case launch
        case system
        case regions
        case decision
        /// Written only by earlier builds, which sent the arrival notification: kept so that their lines still read.
        case notification
        case silentStart
        case trains
        /// A group of PRIM entries of `PRIMWalkRecord`.
        case prim
    }

    public let id: UUID
    public let date: Date
    public let kind: Kind
    public let text: String

    public init(id: UUID = UUID(), date: Date, kind: Kind, text: String) {
        self.id = id
        self.date = date
        self.kind = kind
        self.text = text
    }
}

@MainActor
@Observable
public final class WakeLog {
    public static let key = "testingTools.wakeLog"
    public static let maximumEntries = 500

    public private(set) var entries: [WakeLogEntry]
    /// When this process made the log: its launch, as the composition root makes the log at once.
    /// For a launch that iOS prepared in advance, the moment that iOS resumed it (`recordLaunchResumed`).
    /// The lines of a wake and of the start token count their seconds from it.
    public internal(set) var launchedAt: Date
    @ObservationIgnored let storage: any KeyValueStore
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored var launchStart = LaunchStart()
    /// Set from a launch that iOS prepared in advance to the moment that iOS resumes it.
    @ObservationIgnored var waitsForResume = false
    /// The events of this process, shared by every trigger, so that only the first one reads as a fresh launch.
    @ObservationIgnored var process: WakeProcess?
    /// The trigger of the first event of a fresh launch: the launch line names it.
    @ObservationIgnored var launchTrigger: WakeTrigger?
    /// What the lines of how this launch began add in brackets: "held session on" (`HeldSessionArm`).
    @ObservationIgnored var launchMark: String?
    /// The RER trains that the Live Activity keeps at the platform past their time, followed from one refresh to
    /// the next (`PRIMWalkRecord.heldTrains`); in memory only, so a train held when the app stops has no line.
    @ObservationIgnored var heldAtThePlatform: [PRIMWalkRecord.HeldTrain] = []
    /// This run, kept at each sign of life, and the run before it, as the launch found it (`AppRun`).
    @ObservationIgnored var run: AppRun
    @ObservationIgnored let previousRun: AppRun?
    /// When the rider marked a swipe in this run (`markSwipe`).
    public internal(set) var swipeMarkedAt: Date?

    public init(storage: any KeyValueStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.storage = storage
        self.now = now
        let launchedAt = now()
        self.launchedAt = launchedAt
        entries = storage.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([WakeLogEntry].self, from: $0) } ?? []
        previousRun = storage.data(forKey: Self.runKey).flatMap { try? JSONDecoder().decode(AppRun.self, from: $0) }
        run = AppRun(lastSeen: launchedAt)
    }

    /// Writes a line, and keeps the 500 newest; with `keepingAtMost`, also only that many newest lines of its kind
    /// that `alike` matches, so that the other lines of the kind keep their place.
    public func record(
        _ kind: WakeLogEntry.Kind,
        _ text: String,
        unlessRepeated: Bool = false,
        keepingAtMost kindLimit: Int? = nil,
        alike: (WakeLogEntry) -> Bool = { _ in true }
    ) {
        markAlive()
        if unlessRepeated, entries.first(where: { $0.kind == kind })?.text == text {
            return
        }
        entries.insert(WakeLogEntry(date: now(), kind: kind, text: text), at: 0)
        if let kindLimit {
            let older = Set(entries.filter { $0.kind == kind && alike($0) }.dropFirst(kindLimit).map(\.id))
            entries.removeAll { older.contains($0.id) }
        }
        if entries.count > Self.maximumEntries {
            entries.removeLast(entries.count - Self.maximumEntries)
        }
        save()
    }

    public func clear() {
        entries = []
        save()
    }

    private func save() {
        storage.set(try? JSONEncoder().encode(entries), forKey: Self.key)
    }
}
