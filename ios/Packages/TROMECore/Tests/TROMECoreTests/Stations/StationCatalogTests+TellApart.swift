import Testing
@testable import TROMECore

/// The Live Activity header cuts the longest station names at the largest text size, on both phone widths:
/// "Avenue du Président Kennedy Maison de Radio France" shows 37 characters at least, and
/// "Pont du Garigliano - Hôpital Européen G. Pompidou" 40 (the render check, `cut-station-names.csv`).
/// A cut name must still read as its own station, never as another one that shares its first words.
@Suite(.bounded)
struct StationCatalogTellApartTests {
    private let catalog: StationCatalog

    init() throws {
        catalog = try StationCatalog.bundled()
    }

    @Test func avenueDuPresidentKennedyIsToldApartFromTheOtherAvenuesByItsD() {
        // Avenue Foch, Avenue Henri Martin and Avenue Émile Zola share "Avenue ", and no other name "Avenue d".
        #expect(catalog.charactersThatTellApart("Avenue du Président Kennedy Maison de Radio France") == 8)
    }

    @Test func pontDuGariglianoIsToldApartFromThePontDeStationsByItsU() {
        // Pont de Levallois - Bécon, Pont de Neuilly, Pont de Sèvres... share "Pont d", and no other name "Pont du".
        #expect(catalog.charactersThatTellApart("Pont du Garigliano - Hôpital Européen G. Pompidou") == 7)
    }

    @Test func aNameThatAnotherNameStartsWithNeedsAllOfItsCharacters() {
        #expect(catalog.charactersThatTellApart("Châtelet") == 8)
        #expect(catalog.charactersThatTellApart("Châtelet - Les Halles") == 9)
    }

    @Test func theCaseAndTheAccentsDoNotTellTwoNamesApart() {
        let catalog = StationCatalog(stations: [
            station("Saint-Rémy"), station("SAINT-REMY-lès-Chevreuse"), station("Sainte-Anne")
        ])

        #expect(catalog.charactersThatTellApart("Saint-Rémy") == 10)
        #expect(catalog.charactersThatTellApart("SAINT-REMY-lès-Chevreuse") == 11)
    }

    @Test func aStationOfTheSameNameIsNotAnotherName() {
        let catalog = StationCatalog(stations: [station("Nation"), station("Nation"), station("Nanterre")])

        #expect(catalog.charactersThatTellApart("Nation") == 3)
    }

    private func station(_ name: String) -> Station {
        Station(id: name, name: name, coordinate: Coordinate(48.86, 2.35), lines: [])
    }
}
