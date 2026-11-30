import Foundation
import TROMECore

/// Finds a cut station name in the header of a drawing, for every station, also those with no image: the station
/// name is the one text of the top row that can be cut, as the badge, "1st" and "2nd" and "+N" are short.
enum HeaderNameCut {
    /// The top row holds the texts whose top is this close to the highest text; the rows below start at least
    /// 40 points lower, as the header is a button of at least 44 points.
    static let topRowBand: CGFloat = 12

    /// The line of `cut-station-names.csv` for a drawing whose header cuts its station name, or nil.
    ///
    /// A page of the Dynamic Island at a station of one line has no header: its top row is a train, whose
    /// destination may be cut. The header of a page of strips or RER rows of another station shows the name of
    /// that station.
    @MainActor
    static func row(
        of render: LiveActivityRenderCheck.Render,
        texts: [DrawnText],
        catalog: StationCatalog
    ) -> String? {
        let page = render.state.trains.linesPage
        let hasAHeader = !render.surface.isIsland || page?.showsSeveralLines == true
        guard hasAHeader, let shown = visibleCharacters(in: texts) else { return nil }
        let headerLine = render.surface.isIsland ? nil : page?.panamStripsLine ?? page?.sielRowsLine
        let name = headerLine?.stationName ?? render.state.stationName
        return "\"\(render.station.name)\",\(render.page),\(render.isStale),\(render.surface.name),"
            + "\(render.sizeName),\(shown),\(catalog.charactersThatTellApart(name))"
    }

    /// The number of characters that the header shows of its cut name, or nil when it shows the whole name.
    static func visibleCharacters(in texts: [DrawnText]) -> Int? {
        guard let top = texts.map(\.top).min() else { return nil }
        return texts.filter { $0.top < top + topRowBand && $0.isTruncated }.map(\.visibleCharacters).max()
    }
}

extension LiveActivityRenderCheck {
    func write(_ lines: [String], to file: String, in outDir: URL) throws {
        try lines.joined(separator: "\n").write(
            to: outDir.appendingPathComponent(file), atomically: true, encoding: .utf8
        )
    }
}
