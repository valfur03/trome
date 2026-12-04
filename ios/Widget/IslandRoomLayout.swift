import SwiftUI

/// Gives a `ViewThatFits` of the expanded island the room of the island, when iOS asks for its height with no limit.
///
/// iOS measures the bottom region with no height, so a `ViewThatFits` alone picks its tallest view, and the island
/// grows to its 160 points, then lays it out in less room, where a shorter view shows above an empty band.
struct IslandRoomLayout: Layout {
    /// The height of the whole island at Large. It grows with the text (211 points seen at XXXL).
    static let islandAtLarge: CGFloat = 160
    /// The band of the camera above the bottom region (36.67 points) and the margin under the page (18 points): they
    /// keep their size at every text size.
    static let bandAndMargin: CGFloat = 54.67
    /// The bottom region at Large.
    static let roomAtLarge = islandAtLarge - bandAndMargin

    let room: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let height = min(proposal.height ?? .infinity, room)
        return view.sizeThatFits(ProposedViewSize(width: proposal.width, height: height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: min(bounds.height, room))
        )
    }
}

/// The views that the expanded island tries in order, in its room.
struct FirstThatFitsTheIsland<Content: View>: View {
    @ViewBuilder let content: Content

    /// The island grows with the text, not its camera band: scaling the room instead gave 138.67 points at XXXL for
    /// 156.3, and an RER page that fits with two trains lost its second ones.
    @ScaledMetric(relativeTo: .body) private var island = IslandRoomLayout.islandAtLarge

    var body: some View {
        IslandRoomLayout(room: island - IslandRoomLayout.bandAndMargin) {
            ViewThatFits(in: .vertical) {
                content
            }
        }
    }
}
