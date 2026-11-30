import SwiftUI

/// Gives a `ViewThatFits` of the expanded island the room of the island, when iOS asks for its height with no limit.
///
/// iOS measures the bottom region with no height, so a `ViewThatFits` alone picks its tallest view, and the island
/// grows to its 160 points, then lays it out in less room, where a shorter view shows above an empty band.
struct IslandRoomLayout: Layout {
    /// The bottom region at Large: the island is at most 160 points tall, less 36.67 points of the band of the camera
    /// and 18 points of margin under the page. It grows with the text, as the island does (211 points seen at XXXL).
    static let roomAtLarge: CGFloat = 105.3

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

    @ScaledMetric(relativeTo: .body) private var room = IslandRoomLayout.roomAtLarge

    var body: some View {
        IslandRoomLayout(room: room) {
            ViewThatFits(in: .vertical) {
                content
            }
        }
    }
}
