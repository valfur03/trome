import Testing
@testable import TROMECore

@Suite(.bounded)
struct TestPlacesTests {
    @Test func showsFarFromAnyStationWithFiveDecimals() {
        #expect(TestPlaces.farFromAnyStation.coordinate.formatted == "48.42000, 2.63000")
    }
}
