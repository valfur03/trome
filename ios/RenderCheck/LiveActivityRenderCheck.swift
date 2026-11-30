import TROMECore
import SwiftUI
import XCTest

@MainActor
final class LiveActivityRenderCheck: XCTestCase {
    struct Surface {
        let name: String
        let width: CGFloat
        let isIsland: Bool
        let heightLimits: [String: CGFloat]

        func heightLimit(of state: StationActivityAttributes.ContentState, at size: String) -> CGFloat? {
            if isIsland, state.trains.linesPage?.showsSeveralLines == true { return nil }
            return heightLimits[size]
        }
    }

    struct Render {
        let station: Station
        let page: Int
        let state: StationActivityAttributes.ContentState
        let isStale: Bool
        let surface: Surface
        let sizeName: String
        let size: DynamicTypeSize
    }

    static let surfaces = [
        Surface(name: "lock17", width: 373, isIsland: false, heightLimits: ["L": 160, "XXXL": 195]),
        Surface(name: "lockSE", width: 355, isIsland: false, heightLimits: ["L": 160, "XXXL": 195]),
        Surface(name: "island17", width: 338, isIsland: true, heightLimits: ["L": 87])
    ]
    static let sizes: [(name: String, size: DynamicTypeSize)] = [("L", .large), ("XXXL", .xxxLarge)]
    static let imageStations = [
        "Saint-Lazare", "Châtelet - Les Halles", "Châtelet", "Place de Clichy", "Cité Universitaire",
        "Sartrouville", "Abbesses", "Opéra", "Boigneville", "Haussmann Saint-Lazare",
        "Avenue du Président Kennedy Maison de Radio France", "Saint-Quentin en Yvelines - Montigny-le-Bretonneux",
        "Nation", "République", "Gare du Nord",
        "Lamarck - Caulaincourt", "Brochant", "Asnières - Gennevilliers - Les Courtilles",
        "École Vétérinaire de Maisons-Alfort", "Chevilly-Larue (Marché International)",
        "Villejuif Paul Vaillant-Couturier", "Boulogne Jean Jaurès", "Pont de Levallois - Bécon", "Pelleport",
        "Botzaris", "Liège", "Tolbiac", "La Fourche", "Aubervilliers - Pantin - Quatre Chemins",
        "Pigalle", "Maison Blanche", "Bibliothèque François Mitterrand", "Palais Royal - Musée du Louvre",
        "Invalides", "Gare de Lyon", "Auber", "Magenta"
    ]
    static let maxPages = 12
    static let scale: CGFloat = 3

    private let renderer = ImageRenderer(content: AnyView(EmptyView()))
    private let recorder = DrawnTextRecorder()
    private var imageTexts: [ImageTexts] = []
    private var headerNameCuts = ["station,page,stale,surface,size,shown,needed"]
    private var catalog = StationCatalog(stations: [])

    func testRenderEveryStationPage() async throws {
        let started = Date()
        let language = try checkLanguage()
        let catalog = try StationCatalog.bundled()
        self.catalog = catalog
        let outDir = try outputDirectory()
        let missing = Self.imageStations.filter { name in !catalog.stations.contains { $0.name == name } }
        XCTAssertEqual(missing, [], "Stations of the image set that the station list no longer has")
        var rows = ["station,page,stale,surface,size,height,limit,over"]
        for station in catalog.stations {
            let hub = catalog.hubStations(of: station)
            let now = Date()
            let board = DepartureBoard(departures: try await fakeTrains(at: hub), stations: hub, now: now)
            var index = 0
            var page = 0
            repeat {
                let state = StationActivityAttributes.ContentState(
                    station: station,
                    trains: .departures(board, updatedAt: now),
                    now: now,
                    firstLineIndex: index
                )
                rows += try drawEveryVariant(of: state, at: station, page: page, into: outDir)
                guard let linesPage = state.trains.linesPage else { break }
                index = linesPage.nextFirstIndex
                page += 1
            } while index != 0 && page < Self.maxPages
        }
        let stripStation = try XCTUnwrap(catalog.stations.first { $0.name == Self.stripStatesStation })
        for (page, state) in Self.stripStates(at: stripStation, now: Date()).enumerated() {
            let pageNumber = Self.firstStripStatesPage + page
            rows += try drawEveryVariant(of: state, at: stripStation, page: pageNumber, into: outDir)
        }
        let forkStation = try XCTUnwrap(catalog.stations.first { $0.name == Self.forkStatesStation })
        let forkHub = try XCTUnwrap(catalog.stations.first { $0.name == Self.forkStatesHub })
        for (page, state) in Self.forkGroupStates(at: forkStation, hub: forkHub, now: Date()).enumerated() {
            let pageNumber = Self.firstForkStatesPage + page
            rows += try drawEveryVariant(of: state, at: forkStation, page: pageNumber, into: outDir)
        }
        rows += try drawTheGoneTrainStates(at: stripStation, into: outDir) + drawTheRERStates(of: catalog, into: outDir)
        rows += try await drawTheServerOutStates(of: catalog, into: outDir)
        rows += try drawTheNoTimesStates(of: catalog, into: outDir)
        try rows.joined(separator: "\n").write(
            to: outDir.appendingPathComponent("heights.csv"), atomically: true, encoding: .utf8
        )
        try headerNameCuts.joined(separator: "\n").write(
            to: outDir.appendingPathComponent("cut-station-names.csv"), atomically: true, encoding: .utf8
        )
        try JSONEncoder().encode(imageTexts).write(to: outDir.appendingPathComponent("texts.json"))
        let seconds = Int(Date().timeIntervalSince(started))
        print(
            "RENDER-CHECK language=\(language) stations=\(catalog.stations.count) renders=\(rows.count - 1)"
                + " seconds=\(seconds)"
        )
    }

    private func checkLanguage() throws -> String {
        let language = try XCTUnwrap(
            ProcessInfo.processInfo.environment["RENDER_LANGUAGE"],
            "Run it with make live-activity-render (it sets RENDER_LANGUAGE)"
        )
        XCTAssertEqual(
            Bundle.main.preferredLocalizations.first, language,
            "The views would draw in another language than \(language)"
        )
        if language == "fr" {
            XCTAssertEqual(
                String(localized: "Today"), "Aujourd’hui",
                "The texts of the widget are not in French: the String Catalog of the widget is not in the host app"
            )
        }
        return language
    }

    private func outputDirectory() throws -> URL {
        let path = try XCTUnwrap(
            ProcessInfo.processInfo.environment["RENDER_OUT"],
            "Run it with make live-activity-render (it sets RENDER_OUT)"
        )
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func drawTheRERStates(of catalog: StationCatalog, into outDir: URL) throws -> [String] {
        var rows: [String] = []
        for (page, rer) in Self.rerStates(at: catalog, now: Date()).enumerated() {
            let pageNumber = Self.firstRERStatesPage + page
            rows += try drawEveryVariant(of: rer.state, at: rer.station, page: pageNumber, into: outDir)
        }
        return rows
    }

    private func drawTheNoTimesStates(of catalog: StationCatalog, into outDir: URL) throws -> [String] {
        let samples = Self.noTimesStates(at: catalog, now: Date())
        XCTAssertEqual(samples.count, 2, "States with no times that the render check could not build")
        var rows: [String] = []
        for (page, sample) in samples.enumerated() {
            let pageNumber = Self.firstNoTimesStatesPage + page
            rows += try drawEveryVariant(of: sample.state, at: sample.station, page: pageNumber, into: outDir)
        }
        return rows
    }

    /// The fake trains of a new launch at each fetch: each page shows the times of a fresh launch (3 and 4 minutes),
    /// however long the check has run, so that two runs draw the same texts.
    func fakeTrains(at stations: [Station]) async throws -> [Departure] {
        let fake = try XCTUnwrap(FakeDeparturesProvider.ifAsked(by: ["--fake-trains"]))
        return try await fake.departures(at: stations)
    }

    private func drawTheServerOutStates(
        of catalog: StationCatalog,
        into outDir: URL
    ) async throws -> [String] {
        let now = Date()
        let hubStation = try XCTUnwrap(catalog.stations.first { $0.name == Self.serverOutHubStation })
        let hubDepartures = try await fakeTrains(at: catalog.hubStations(of: hubStation))
        let samples = Self.serverOutStates(at: catalog, hubDepartures: hubDepartures, now: now)
        XCTAssertEqual(samples.count, 4, "Server out states that the render check could not build")
        var rows: [String] = []
        for (page, sample) in samples.enumerated() {
            let pageNumber = Self.firstServerOutStatesPage + page
            rows += try drawEveryVariant(of: sample.state, at: sample.station, page: pageNumber, into: outDir)
        }
        for (page, sample) in Self.updateTheAppStates(from: samples).enumerated() {
            let pageNumber = Self.firstUpdateTheAppStatesPage + page
            rows += try drawEveryVariant(of: sample.state, at: sample.station, page: pageNumber, into: outDir)
        }
        return rows + (try await drawTheNoAnswerStates(of: catalog, into: outDir))
    }

    func drawEveryVariant(
        of state: StationActivityAttributes.ContentState,
        at station: Station,
        page: Int,
        into outDir: URL
    ) throws -> [String] {
        var rows: [String] = []
        for isStale in [false, true] {
            for surface in Self.surfaces {
                for size in Self.sizes {
                    let render = Render(
                        station: station, page: page, state: state, isStale: isStale,
                        surface: surface, sizeName: size.name, size: size.size
                    )
                    rows.append(try draw(render, into: outDir))
                }
            }
        }
        return rows
    }

    private func draw(_ render: Render, into outDir: URL) throws -> String {
        let savesImage = render.station.hubId != nil || Self.imageStations.contains(render.station.name)
        let content = Group {
            if render.surface.isIsland {
                ExpandedIslandBottomRegion(state: render.state, isStale: render.isStale)
            } else {
                LockScreenView(state: render.state, isStale: render.isStale)
            }
        }
        .frame(width: render.surface.width)
        .background(Color.black)
        .foregroundStyle(.white)
        .environment(\.dynamicTypeSize, render.size)
        .environment(\.colorScheme, .dark)
        recorder.reset()
        let recorder = recorder
        renderer.content = AnyView(
            content.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { proxy in recorder.record(layouts, in: proxy) }
            }
        )
        renderer.proposedSize = ProposedViewSize(
            width: render.surface.width,
            height: render.surface.heightLimit(of: render.state, at: "L")
        )
        renderer.scale = Self.scale
        let height: CGFloat
        if savesImage {
            let image = try XCTUnwrap(renderer.uiImage)
            height = image.size.height
            try XCTUnwrap(image.pngData()).write(to: outDir.appendingPathComponent(imageFile(of: render)))
            imageTexts.append(
                ImageTexts(
                    image: imageFile(of: render), station: render.station.name, page: render.page,
                    isStale: render.isStale, surface: render.surface.name, size: render.sizeName,
                    height: height, drawn: recorder.texts, expected: ExpectedText.all(of: render.state)
                )
            )
        } else {
            height = measuredHeight()
        }
        recordAHeaderNameCut(of: render)
        let limit = render.surface.heightLimit(of: render.state, at: render.sizeName)
        let over = limit.map { height > $0 + 0.5 } ?? false
        let limitText = limit.map { "\($0)" } ?? ""
        return "\"\(render.station.name)\",\(render.page),\(render.isStale),\(render.surface.name),"
            + "\(render.sizeName),\(height),\(limitText),\(over)"
    }

    /// A page of the Dynamic Island at a station of one line has no header: its top row is a train, whose destination
    /// may be cut. The header of a page of strips or RER rows of another station shows the name of that station.
    private func recordAHeaderNameCut(of render: Render) {
        let page = render.state.trains.linesPage
        let hasAHeader = !render.surface.isIsland || page?.showsSeveralLines == true
        guard hasAHeader, let shown = HeaderNameCut.visibleCharacters(in: recorder.texts) else { return }
        let headerLine = render.surface.isIsland ? nil : page?.panamStripsLine ?? page?.sielRowsLine
        let name = headerLine?.stationName ?? render.state.stationName
        headerNameCuts.append(
            "\"\(render.station.name)\",\(render.page),\(render.isStale),\(render.surface.name),"
                + "\(render.sizeName),\(shown),\(catalog.charactersThatTellApart(name))"
        )
    }

    private func measuredHeight() -> CGFloat {
        var height: CGFloat = 0
        renderer.render(rasterizationScale: Self.scale) { size, _ in
            height = (size.height * Self.scale).rounded(.up) / Self.scale
        }
        return height
    }

    private func imageFile(of render: Render) -> String {
        let stale = render.isStale ? "-stale" : ""
        return "\(render.station.name)-p\(render.page)\(stale)-\(render.surface.name)-\(render.sizeName).png"
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "/", with: "_")
    }
}
