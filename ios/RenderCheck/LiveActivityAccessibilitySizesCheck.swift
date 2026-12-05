import TROMECore
import SwiftUI
import XCTest

/// Proves that the Live Activity draws at the accessibility text sizes exactly as at XXXL, so the render check of
/// every station at XXXL also holds for a rider who uses a larger text size.
///
/// iOS does not hold that limit for us: in the iOS 27 Simulator, the text of a Live Activity kept growing past XXXL,
/// which cut the station names on the lock screen and the trains of the expanded island. The views hold it.
@MainActor
final class LiveActivityAccessibilitySizesCheck: XCTestCase {
    /// A fork, metro strips, and RER rows at a hub: the pages that were cut at the accessibility sizes.
    static let stations = ["Liège", "Lamarck - Caulaincourt", "Châtelet - Les Halles"]
    static let sizes: [(name: String, size: DynamicTypeSize)] = [("AX1", .accessibility1), ("AX5", .accessibility5)]

    /// What the text size changes in a drawing: its height, and the top and the height of each text. The widths and
    /// the left edges are left out, as a wait that counts down between two drawings can change its width.
    struct Drawing: Equatable {
        let height: CGFloat
        let texts: [[CGFloat]]
    }

    private let recorder = DrawnTextRecorder()

    func testTheAccessibilitySizesDrawAsXXXL() async throws {
        let catalog = try StationCatalog.bundled()
        for name in Self.stations {
            let station = try XCTUnwrap(catalog.stations.first { $0.name == name }, "\(name) left the station list")
            let hub = catalog.hubStations(of: station)
            let now = Date()
            let fake = try XCTUnwrap(FakeDeparturesProvider.ifAsked(by: ["--fake-trains"]))
            let board = DepartureBoard(departures: try await fake.departures(at: hub), stations: hub, now: now)
            var index = 0
            var page = 0
            repeat {
                let state = StationActivityAttributes.ContentState(
                    station: station,
                    trains: .departures(board, updatedAt: now),
                    now: now,
                    firstLineIndex: index
                )
                try checkEverySurface(of: state, named: "\(name) page \(page)")
                guard let linesPage = state.trains.linesPage else { break }
                index = linesPage.nextFirstIndex
                page += 1
            } while index != 0 && page < LiveActivityRenderCheck.maxPages
        }
    }

    private func checkEverySurface(of state: StationActivityAttributes.ContentState, named name: String) throws {
        for isStale in [false, true] {
            for surface in LiveActivityRenderCheck.surfaces {
                let atXXXL = try drawing(of: state, isStale: isStale, on: surface, at: .xxxLarge)
                for size in Self.sizes {
                    XCTAssertEqual(
                        try drawing(of: state, isStale: isStale, on: surface, at: size.size), atXXXL,
                        "\(name), \(surface.name), stale \(isStale): \(size.name) does not draw as XXXL"
                    )
                }
            }
        }
    }

    private func drawing(
        of state: StationActivityAttributes.ContentState,
        isStale: Bool,
        on surface: LiveActivityRenderCheck.Surface,
        at size: DynamicTypeSize
    ) throws -> Drawing {
        let content = Group {
            if surface.isIsland {
                ExpandedIslandBottomRegion(state: state, isStale: isStale)
            } else {
                LockScreenView(state: state, isStale: isStale)
            }
        }
        .frame(width: surface.width)
        .environment(\.dynamicTypeSize, size)
        .environment(\.colorScheme, .dark)
        recorder.reset()
        let recorder = recorder
        // A new renderer for each drawing: one renderer that draws the same texts again does not record them again.
        let renderer = ImageRenderer(content: AnyView(
            content.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in recorder.record(layouts, in: proxy) }
            }
        ))
        // The same room as the render check gives the drawing at XXXL.
        renderer.proposedSize = ProposedViewSize(
            width: surface.width,
            height: surface.heightLimit(at: surface.isIsland ? "XXXL" : "L")
        )
        var height: CGFloat = 0
        renderer.render(rasterizationScale: LiveActivityRenderCheck.scale) { size, _ in
            height = size.height
        }
        XCTAssertGreaterThan(height, 0, "Nothing was drawn")
        XCTAssertFalse(recorder.texts.isEmpty, "No text was recorded, so the drawings cannot be compared")
        return Drawing(
            height: height,
            texts: recorder.texts.map { [$0.top, $0.height] }
        )
    }
}
