/// Which of the two cheap triggers a build asks iOS for, besides the station areas: a switch in the code, set once in
/// the composition root, so that a walk build can try one trigger at a time. A build with no Wake log asks for neither.
public struct WakeTriggerSwitches: Equatable, Sendable {
    public static let none = WakeTriggerSwitches(coarseMoves: false, visits: false)

    public let coarseMoves: Bool
    public let visits: Bool

    public init(coarseMoves: Bool, visits: Bool) {
        self.coarseMoves = coarseMoves
        self.visits = visits
    }
}
