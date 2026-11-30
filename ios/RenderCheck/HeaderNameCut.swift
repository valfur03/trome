import CoreGraphics

/// Finds a cut station name in the header of a drawing, for every station, also those with no image: the station
/// name is the one text of the top row that can be cut, as the badge, "1st" and "2nd" and "+N" are short.
enum HeaderNameCut {
    /// The top row holds the texts whose top is this close to the highest text; the rows below start at least
    /// 40 points lower, as the header is a button of at least 44 points.
    static let topRowBand: CGFloat = 12

    /// The number of characters that the header shows of its cut name, or nil when it shows the whole name.
    static func visibleCharacters(in texts: [DrawnText]) -> Int? {
        guard let top = texts.map(\.top).min() else { return nil }
        return texts.filter { $0.top < top + topRowBand && $0.isTruncated }.map(\.visibleCharacters).max()
    }
}
