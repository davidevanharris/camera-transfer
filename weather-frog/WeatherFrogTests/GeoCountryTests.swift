import XCTest
@testable import WeatherFrog

/// Geography Animals, the country page (specification 2.1, 3.4, 3.6, 3.7, 3.9): the ten parts, the flag drawn in
/// code, "Bigger or smaller", the climate graph and live weather. Pure functions only: nothing here makes a request
/// or touches the app's real saved data (live weather copies go to a folder of the test's own).
final class GeoCountryTests: XCTestCase {
    private typealias Reading = AnimalHomeWeather.Reading

    /// Panama: the country file when it exists, else the template (a small, true Panama).
    private var panama: GeoCountry {
        get throws { try XCTUnwrap(GeoLibrary.country("pa"), "geo-pa.json or geo-country-template.json should be bundled") }
    }

    // MARK: Parts

    func testTenPartsInOrder() {
        XCTAssertEqual(GeoPartInfo.ids, ["where", "map", "land", "climate", "animals", "people", "landuse", "history", "flag", "words"])
        for id in GeoPartInfo.ids {
            XCTAssertNotNil(GeoPartInfo.defaultTitles[id], id)
            XCTAssertNotNil(GeoPartInfo.symbols[id], id)
        }
    }

    func testPanamaShowsItsPartsInOrder() throws {
        let country = try panama
        for band in GeoBand.allCases {
            let shown = GeoPartInfo.shown(country, band: band)
            XCTAssertFalse(shown.isEmpty, "band \(band)")
            // Always a subsequence of the ten, in the same order.
            let order = shown.compactMap { GeoPartInfo.ids.firstIndex(of: $0) }
            XCTAssertEqual(order, order.sorted(), "band \(band)")
            XCTAssertTrue(shown.contains("where"))
            XCTAssertTrue(shown.contains("flag"))
        }
    }

    func testAnEmptyCountryShowsNoPartsAndDoesNotCrash() {
        let empty = GeoCountry()
        XCTAssertEqual(GeoPartInfo.shown(empty, band: .b4), [])
        XCTAssertEqual(GeoPartInfo.title(empty, "where"), "Where is it?")
        XCTAssertEqual(GeoPartInfo.facts(empty, "people", band: .b2), [])
    }

    func testPartTitlesComeFromTheData() throws {
        let country = try panama
        if let own = country.parts.history?.title, !own.isEmpty {
            XCTAssertEqual(GeoPartInfo.title(country, "history"), own)
        }
        XCTAssertEqual(GeoPartInfo.title(country, "map"), "Map")
    }

    func testFactsFollowTheBand() {
        var country = GeoCountry()
        country.parts.people = GeoFactsPart(title: nil, facts: [
            GeoFact(id: "a", text: GeoText(b1: "One."), minBand: nil, maxBand: nil, place: nil, pic: nil, src: "x (2024)"),
            GeoFact(id: "b", text: GeoText(b1: "Two."), minBand: 3, maxBand: nil, place: nil, pic: nil, src: "x (2024)"),
        ])
        XCTAssertEqual(GeoPartInfo.facts(country, "people", band: .b1).map(\.id), ["a"])
        XCTAssertEqual(GeoPartInfo.facts(country, "people", band: .b3).map(\.id), ["a", "b"])
    }

    func testHistoryForTheYoungestHasAtMostThreeStepsAndNoDates() {
        let steps = (1...6).map { GeoHistoryStep(id: "h\($0)", when: "\(1800 + $0 * 20)", year: 1800 + $0 * 20, text: GeoText(b1: "Step \($0)."), src: "x") }
        let few = GeoPartInfo.historySteps(steps, band: .b1)
        XCTAssertEqual(few.count, 3)
        XCTAssertEqual(few.first?.id, "h1")
        XCTAssertEqual(few.last?.id, "h6")
        XCTAssertEqual(GeoPartInfo.historySteps(steps, band: .b2).count, 6)
        XCTAssertNil(GeoPartInfo.when(steps[0], band: .b1, thisYear: 2026))
    }

    func testHistoryDatesByBand() {
        let republic = GeoHistoryStep(id: "r", when: "1903", year: 1903, text: GeoText(b1: "x"), src: nil)
        XCTAssertEqual(GeoPartInfo.when(republic, band: .b2, thisYear: 2026), "About 120 years ago")
        XCTAssertEqual(GeoPartInfo.when(republic, band: .b3, thisYear: 2026), "1903")
        let longAgo = GeoHistoryStep(id: "l", when: "Long ago", year: nil, text: GeoText(b1: "x"), src: nil)
        XCTAssertEqual(GeoPartInfo.when(longAgo, band: .b2, thisYear: 2026), "Long ago")
        let century = GeoHistoryStep(id: "c", when: "1500s", year: nil, text: GeoText(b1: "x"), src: nil)
        XCTAssertEqual(GeoPartInfo.when(century, band: .b2, thisYear: 2026), "Long ago")
        let spain = GeoHistoryStep(id: "s", when: "1500s", year: 1501, text: GeoText(b1: "x"), src: nil)
        XCTAssertEqual(GeoPartInfo.when(spain, band: .b2, thisYear: 2026), "About 500 years ago")
        let recent = GeoHistoryStep(id: "n", when: "2024", year: 2024, text: GeoText(b1: "x"), src: nil)
        XCTAssertEqual(GeoPartInfo.when(recent, band: .b2, thisYear: 2026), "A few years ago")
    }

    func testLanguageNames() {
        XCTAssertEqual(GeoPartInfo.languageName("es"), "Spanish")
        XCTAssertNil(GeoPartInfo.languageName(nil))
        XCTAssertNil(GeoPartInfo.languageName(""))
    }

    // MARK: Flag

    func testPanamaFlagHasSixPaintableShapes() throws {
        let flag = try XCTUnwrap(try panama.parts.flag)
        XCTAssertEqual(flag.shapes.count, 6)
        XCTAssertEqual(GeoFlagDraw.paintable(flag).count, 6)
        XCTAssertEqual(GeoFlagDraw.ratio(flag), CGSize(width: 3, height: 2))
        XCTAssertEqual(Set(GeoFlagDraw.potOrder(flag)), Set(flag.colors.keys))
        for shape in flag.shapes {
            XCTAssertNotNil(GeoFlagDraw.path(shape, scale: 100), shape.id)
            XCTAssertNotNil(GeoFlagDraw.color(hex: flag.colors[shape.fill]), shape.id)
        }
    }

    func testPaintingIsCompleteOnlyWithTheTrueColours() throws {
        let flag = try XCTUnwrap(try panama.parts.flag)
        var paint: [String: String] = [:]
        XCTAssertFalse(GeoFlagDraw.isComplete(flag, paint: paint))
        for shape in flag.shapes where shape.paint { paint[shape.id] = shape.fill }
        XCTAssertTrue(GeoFlagDraw.isComplete(flag, paint: paint))
        // Another colour simply stays: it is the child's painting, and the flag is just not finished yet.
        if let first = flag.shapes.first(where: \.paint), let other = flag.colors.keys.first(where: { $0 != first.fill }) {
            paint[first.id] = other
            XCTAssertFalse(GeoFlagDraw.isComplete(flag, paint: paint))
        }
        XCTAssertFalse(GeoFlagDraw.isComplete(GeoFlag(), paint: [:]), "nothing to paint is never 'done'")
    }

    func testTappingTheFlagFindsTheTopmostShape() {
        let flag = GeoFlag(title: nil, ratio: [3, 2], colors: ["white": "#ffffff", "blue": "#072357"], shapes: [
            GeoFlagShape(id: "back", t: "rect", fill: "white", paint: true, label: "back", x: 0, y: 0, w: 3, h: 2),
            GeoFlagShape(id: "star", t: "star", fill: "blue", paint: true, label: "star", cx: 1.5, cy: 1, r: 0.5, points: 5),
        ], facts: [])
        XCTAssertEqual(GeoFlagDraw.hit(flag, at: CGPoint(x: 1.5, y: 1))?.id, "star")
        XCTAssertEqual(GeoFlagDraw.hit(flag, at: CGPoint(x: 0.2, y: 0.2))?.id, "back")
        XCTAssertNil(GeoFlagDraw.hit(flag, at: CGPoint(x: 5, y: 5)))
    }

    func testStarPointsStartStraightUp() {
        let pts = GeoFlagDraw.starPoints(cx: 0, cy: 0, r: 1, points: 5)
        XCTAssertEqual(pts.count, 10)
        XCTAssertEqual(pts[0].x, 0, accuracy: 1e-9)
        XCTAssertEqual(pts[0].y, -1, accuracy: 1e-9)
        XCTAssertEqual(hypot(pts[1].x, pts[1].y), 0.382, accuracy: 1e-9)
    }

    func testFlagColours() {
        XCTAssertNotNil(GeoFlagDraw.color(hex: "#da121a"))
        XCTAssertNotNil(GeoFlagDraw.color(hex: "072357"))
        XCTAssertNil(GeoFlagDraw.color(hex: "red"))
        XCTAssertNil(GeoFlagDraw.color(hex: nil))
        XCTAssertNil(GeoFlagDraw.color(hex: "#12345"))
    }

    func testABadShapeIsLeftOutNotDrawnWrong() {
        XCTAssertNil(GeoFlagDraw.path(GeoFlagShape(id: "x", t: "rect", fill: "white"), scale: 10))
        XCTAssertNil(GeoFlagDraw.path(GeoFlagShape(id: "y", t: "emblem", fill: "white"), scale: 10))
        XCTAssertNil(GeoFlagDraw.path(GeoFlagShape(id: "z", t: "poly", fill: "white", pts: [[0, 0], [1, 1]]), scale: 10))
    }

    // MARK: Climate graph

    private let rain: [Double] = [30, 10, 15, 65, 225, 235, 170, 220, 255, 330, 250, 105]

    func testWettestAndDriestMonths() {
        XCTAssertEqual(GeoClimateMath.wettest(rain), [10])
        XCTAssertEqual(GeoClimateMath.driest(rain), [2])
        XCTAssertEqual(GeoClimateMath.name(10), "October")
        XCTAssertEqual(GeoClimateMath.name(13), "")
    }

    func testDrySeasonComesFromTheSeasonsWithLessRain() {
        let seasons = [
            GeoSeason(id: "dry", name: "Dry season", months: [1, 2, 3, 4], text: nil, src: nil),
            GeoSeason(id: "rainy", name: "Rainy season", months: Array(5...12), text: nil, src: nil),
        ]
        XCTAssertEqual(GeoClimateMath.drySeason(seasons, rain: rain), [1, 2, 3, 4])
        // With no seasons: the months with at most a quarter of the wettest month's rain.
        XCTAssertEqual(GeoClimateMath.drySeason([], rain: rain), [1, 2, 3, 4])
    }

    func testMonthWordsForVoiceOver() {
        XCTAssertEqual(GeoClimateMath.spoken(month: 10, rainMm: 330, tempC: 27, units: .metric),
                       "October: 330 millimetres of rain, 27 degrees")
        XCTAssertEqual(GeoClimateMath.spoken(month: 10, rainMm: 330, tempC: 27, units: .imperial),
                       "October: 13.0 inches of rain, 81 degrees")
        XCTAssertEqual(GeoClimateMath.spoken(month: 10, rainMm: 330, tempC: 27, units: .metric, both: true),
                       "October: 330 millimetres of rain, 27 degrees (13.0 inches, 81 degrees)")
        XCTAssertEqual(GeoClimateMath.difference(10, 2, rain: rain, units: .metric),
                       "October has 320 millimetres more rain than February.")
    }

    func testClimateNumbersMustBeTwelveOfEach() {
        XCTAssertFalse(GeoClimateMath.usable(nil))
        XCTAssertFalse(GeoClimateMath.usable(GeoMonths(place: nil, tempC: [27], rainMm: rain, check: false, src: nil)))
        XCTAssertTrue(GeoClimateMath.usable(GeoMonths(place: "x", tempC: Array(repeating: 27, count: 12), rainMm: rain, check: true, src: nil)))
        XCTAssertEqual(GeoClimateMath.niceTop(330), 500)
        XCTAssertEqual(GeoClimateMath.niceTop(13), 20)
        XCTAssertEqual(GeoClimateMath.niceTop(0), 10)
    }

    // MARK: Bigger or smaller

    func testDistancesAreOnTheSphere() {
        // London to Paris is about 340 km.
        let km = GeoCompareMath.distanceKm(lat1: 51.51, lon1: -0.13, lat2: 48.86, lon2: 2.35)
        XCTAssertEqual(km, 343, accuracy: 6)
        XCTAssertEqual(GeoCompareMath.distanceKm(lat1: 8.98, lon1: -79.52, lat2: 8.98, lon2: -79.52), 0, accuracy: 1e-9)
        XCTAssertEqual(GeoCompareMath.bearing(lat1: 0, lon1: 0, lat2: 10, lon2: 0), 0, accuracy: 1e-6)
        XCTAssertEqual(GeoCompareMath.bearing(lat1: 0, lon1: 0, lat2: 0, lon2: 10), 90, accuracy: 1e-6)
        // Colón to Panama City is south-east.
        let deg = GeoCompareMath.bearing(lat1: 9.36, lon1: -79.90, lat2: 8.98, lon2: -79.52)
        XCTAssertEqual(GeoCompareMath.direction(deg), "south-east")
        XCTAssertEqual(GeoCompareMath.direction(359), "north")
        XCTAssertEqual(GeoCompareMath.direction(270), "west")
    }

    func testRoundedDistanceWords() {
        XCTAssertEqual(GeoCompareMath.twoFigures(5234), 5200)
        XCTAssertEqual(GeoCompareMath.twoFigures(87), 87)
        XCTAssertEqual(GeoCompareMath.twoFigures(0.4), 0)
        XCTAssertEqual(GeoCompareMath.distanceWords(km: 5234, units: .metric), "about 5,200 km")
        XCTAssertEqual(GeoCompareMath.distanceWords(km: 5234, units: .imperial), "about 3,300 miles")
    }

    func testPeopleDotsNeverPassForty() {
        let d = GeoCompareMath.dots(4_064_780, 52_000_000)
        XCTAssertLessThanOrEqual(max(d.a, d.b), 40)
        XCTAssertEqual(d.perDot, 2_000_000)
        XCTAssertEqual(d.a, 2)
        XCTAssertEqual(d.b, 26)
        let huge = GeoCompareMath.dots(1, 1_400_000_000)
        XCTAssertLessThanOrEqual(huge.b, 40)
        XCTAssertEqual(huge.a, 1, "a country with people always gets a dot")
        XCTAssertEqual(GeoCompareMath.dots(0, 10).a, 0)
    }

    func testSizeWordsAndDensity() {
        XCTAssertEqual(GeoCompareMath.sizeWord(75_417, 1_141_748), "smaller than")
        XCTAssertEqual(GeoCompareMath.sizeWord(100, 95), "about the same size as")
        XCTAssertEqual(GeoCompareMath.sizeWord(200, 100), "bigger than")
        XCTAssertEqual(GeoCompareMath.sizeWord(0, 100), "")
        XCTAssertEqual(GeoCompareMath.peopleWord(4, 52), "fewer people than")
        XCTAssertEqual(GeoCompareMath.times(75_417, 1_141_748), 15)
        XCTAssertNil(GeoCompareMath.times(100, 150))
        XCTAssertEqual(GeoCompareMath.density(pop: 4_000_000, areaKm2: 75_000), 53)
        XCTAssertEqual(GeoCompareMath.density(pop: 10, areaKm2: 0), 0)
    }

    func testOutlineBoxInKilometres() {
        let box = GeoCompareMath.boxKm([[(lon: 0, lat: 0), (lon: 1, lat: 0), (lon: 1, lat: 1), (lon: 0, lat: 1)]])
        XCTAssertEqual(box.width, 111.3, accuracy: 0.5)
        XCTAssertEqual(box.height, 110.6, accuracy: 0.5)
        XCTAssertEqual(GeoCompareMath.boxKm([]), .zero)
    }

    // MARK: Live weather

    func testLiveWeatherSentence() {
        let there = Reading(temperature: 31.2, code: 63, isDay: true, precipitation: 1)
        let here = Reading(temperature: 4, code: 3, isDay: false, precipitation: 0)
        XCTAssertEqual(GeoLiveWeather.sentence(name: "Panama City", there: there, here: nil),
                       "Right now in Panama City it is 31° and raining. It is day there.")
        XCTAssertEqual(GeoLiveWeather.sentence(name: "Panama City", there: there, here: here),
                       "Right now in Panama City it is 31° and raining. It is day there. Where you are it is 4° and cloudy.")
        let night = Reading(temperature: -2, code: 0, isDay: false, precipitation: nil)
        XCTAssertEqual(GeoLiveWeather.sentence(name: "", there: night, here: nil),
                       "Right now there it is \u{2212}2° and clear. It is night there.")
        XCTAssertEqual(GeoLiveWeather.source, "Weather: Open-Meteo.")
    }

    func testLiveWeatherIsKeptForOneHourAndNeverFromTheFuture() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let r = Reading(temperature: 30, code: 1, isDay: true, precipitation: 0)
        XCTAssertTrue(GeoLiveWeather.isFresh(.init(at: now.addingTimeInterval(-3599), there: r), now: now))
        XCTAssertFalse(GeoLiveWeather.isFresh(.init(at: now.addingTimeInterval(-3600), there: r), now: now))
        XCTAssertFalse(GeoLiveWeather.isFresh(.init(at: now.addingTimeInterval(60), there: r), now: now))
        XCTAssertFalse(GeoLiveWeather.isFresh(nil, now: now))
        XCTAssertEqual(GeoLiveWeather.fileName(iso2: "PA", units: .metric), "geo-wx-pa-metric.json")
        XCTAssertEqual(GeoLiveWeather.fileName(iso2: "p/a", units: .imperial), "geo-wx-pa-imperial.json")
    }

    func testLiveWeatherUsesTheSavedCopyAndAsksForNothingWhenToldNotTo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GeoCountryTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let original = GeoLiveWeather.folder
        GeoLiveWeather.folder = folder
        defer {
            GeoLiveWeather.folder = original
            try? FileManager.default.removeItem(at: folder)
        }
        let point = GeoLivePoint(name: "Panama City", lat: 8.98, lon: -79.52)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let none = await GeoLiveWeather.reading(iso2: "pa", point: point, units: .metric, ask: false, now: now)
        XCTAssertNil(none, "no saved copy and no asking: no card")

        let kept = Reading(temperature: 29, code: 2, isDay: true, precipitation: 0)
        GeoLiveWeather.save(.init(at: now.addingTimeInterval(-600), there: kept), iso2: "pa", units: .metric)
        let fresh = await GeoLiveWeather.reading(iso2: "pa", point: point, units: .metric, ask: false, now: now)
        XCTAssertEqual(fresh, kept)
        let otherUnits = await GeoLiveWeather.reading(iso2: "pa", point: point, units: .imperial, ask: false, now: now)
        XCTAssertNil(otherUnits, "each choice of units has its own copy")
        let stale = await GeoLiveWeather.reading(iso2: "pa", point: point, units: .metric, ask: false, now: now.addingTimeInterval(7200))
        XCTAssertNil(stale)
        let offEarth = await GeoLiveWeather.reading(iso2: "pa", point: GeoLivePoint(name: "x", lat: 200, lon: 0), units: .metric, ask: false, now: now)
        XCTAssertNil(offEarth)
    }
}
