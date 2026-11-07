/// Which of the three triggers are on, as the Wake log writes it at each launch: a walk with no launch reads from it
/// which services iOS was asked for.
public struct WakeTriggerStatus: Equatable, Sendable {
    public enum Service: Equatable, Sendable {
        /// The app asks iOS for it.
        case asked
        /// Its switch is off in the code (`WakeTriggerSwitches`).
        case offInTheCode
        /// iOS says that this phone cannot give it.
        case unavailable
    }

    /// iOS brings back a closed app for a trigger only with the location Always: with less, none is on.
    public let hasAlways: Bool
    public let coarseMoves: Service
    public let visits: Service

    public init(hasAlways: Bool, coarseMoves: Service, visits: Service) {
        self.hasAlways = hasAlways
        self.coarseMoves = coarseMoves
        self.visits = visits
    }

    /// "Wake triggers on: regions, coarse moves, visits", with the ones that are off and why.
    public var line: String {
        guard hasAlways else { return "Wake triggers off: location is not Always" }
        let services = [("coarse moves", coarseMoves), ("visits", visits)]
        let asked = ["regions"] + services.filter { $0.1 == .asked }.map(\.0)
        let offInTheCode = services.filter { $0.1 == .offInTheCode }.map(\.0)
        let unavailable = services.filter { $0.1 == .unavailable }.map(\.0)
        var line = "Wake triggers on: " + asked.joined(separator: ", ")
        if !offInTheCode.isEmpty {
            line += "; off in the code: " + offInTheCode.joined(separator: ", ")
        }
        if !unavailable.isEmpty {
            line += "; not available on this phone: " + unavailable.joined(separator: ", ")
        }
        return line
    }
}
