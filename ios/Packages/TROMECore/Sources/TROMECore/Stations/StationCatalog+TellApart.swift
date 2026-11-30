import Foundation

extension StationCatalog {
    /// The fewest first characters of `name` that no other station name of the list starts with, so that a name cut
    /// after them, with its "…", still reads as one station only.
    ///
    /// A header that cuts a long station name must show at least these characters: "Avenue du Président Ken…" is
    /// fine only while no other station starts with "Avenue du Président Ken". The case and the accents do not count,
    /// as a rider who glances at the name does not read them. A name that another name starts with ("Châtelet", of
    /// "Châtelet - Les Halles") needs all of its characters, as any cut of it reads as the longer name too.
    public func charactersThatTellApart(_ name: String) -> Int {
        let others = Set(stations.map(\.name)).subtracting([name]).map(Self.folded)
        for count in 1..<max(name.count, 1) {
            let start = Self.folded(String(name.prefix(count)))
            if !others.contains(where: { $0.hasPrefix(start) }) {
                return count
            }
        }
        return name.count
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
