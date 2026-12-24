import XCTest
@testable import WeatherFrog

/// Geography Animals, the advanced layer (docs/geography-advanced-spec.md 9): the bundled template decodes, the
/// nearest-lower text rule, the store is active only with "Older", and the same arithmetic cases as the web.
/// Every store test uses its own UserDefaults suite.
final class GeoAdvancedTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "GeoAdvancedTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func pt(_ lon: Double, _ lat: Double) -> GeoLonLat { GeoLonLat(lon: lon, lat: lat) }

    // MARK: Data

    func testTemplateDecodes() throws {
        let template = try XCTUnwrap(GeoAdvLibrary.template, "geo-country-advanced-template.json should be in the app")
        XCTAssertEqual(template.format, 1)
        XCTAssertEqual(template.iso2, "pa")
        XCTAssertTrue(template.template)
        XCTAssertTrue(template.isValid(for: "PA"))
        XCTAssertEqual(Set(template.sections.keys), Set(GeoAdvLibrary.sectionOrder))
        let items = template.sections.values.flatMap(\.items)
        XCTAssertEqual(items.count, 17)
        XCTAssertEqual(template.glossary.count, 6)
        XCTAssertEqual(template.open.count, 3)
        XCTAssertEqual(template.seminar.count, 2)
        XCTAssertEqual(template.problems.count, 4)
        for item in items + template.open + template.seminar {
            XCTAssertFalse(item.text.b5.isEmpty, "\(item.id) has no b5")
            XCTAssertFalse((item.src ?? "").isEmpty, "\(item.id) has no src")
            for ref in item.refs { XCTAssertNotNil(ref.year, "\(item.id): \(ref.who) has no year") }
        }
        for problem in template.problems {
            XCTAssertFalse(problem.q.b5.isEmpty)
            XCTAssertFalse(problem.answer.b5.isEmpty, "\(problem.id) has no answer")
        }
        XCTAssertTrue(items.contains { $0.disputed }, "the isthmus closure should be marked disputed")
        let tools = try XCTUnwrap(template.tools)
        XCTAssertFalse(tools.layers["b5"]?.isEmpty ?? true)
        XCTAssertEqual(tools.stations.first?.from, "base")
        XCTAssertNil(tools.stations.first { $0.id == "colon" }?.rainMm, "unfilled station figures read as nil")
        let water = try XCTUnwrap(tools.water)
        for (key, p) in water {
            XCTAssertTrue(p.min <= p.v && p.v <= p.max, "\(key) start value is outside its range")
            XCTAssertTrue(["fact", "assumption"].contains(p.is_), "\(key) is neither fact nor assumption")
        }
    }

    func testTemplateHasNoLinks() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "geo-country-advanced-template", withExtension: "json"))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.lowercased().contains("http"))
    }

    func testLibraryFindsPanamaOnly() {
        XCTAssertEqual(GeoAdvLibrary.country("PA")?.iso2, "pa")
        XCTAssertNil(GeoAdvLibrary.country("zz"))
        XCTAssertNil(GeoAdvLibrary.country(""))
    }

    func testDecodingIsLenient() throws {
        // Missing sections, a bare-string text, a damaged item and a damaged ref never sink the file.
        let json = """
        {"format": 1, "iso2": "XX", "_note": "x",
         "sections": {"tectonics": {"items": [{"id": "a", "text": "Plain words", "src": "s"},
                                               {"id": "bad"},
                                               {"id": "b", "text": {"b5": "Five", "b7": "Seven"}, "refs": [{"year": 2000}, {"who": "Someone", "year": 1999}]}]}},
         "problems": [{"id": "p", "q": {"b5": "Q"}, "steps": [{"b5": "S1"}, 7], "answer": "A"}],
         "tools": {"waterBudget": {"defaults": {"basinKm2": {"v": 10, "min": 0, "max": 20, "is": "fact"}, "broken": {"min": 1}}},
                   "climateCompare": {"stations": [{"id": "s", "name": "S", "rainMm": [1, 2, 3]}]}}}
        """
        let doc = try XCTUnwrap(GeoAdvLibrary.decode(Data(json.utf8)))
        XCTAssertEqual(doc.iso2, "xx")
        XCTAssertTrue(doc.isValid(for: "xx"))
        XCTAssertFalse(doc.isValid(for: "pa"))
        let items = try XCTUnwrap(doc.sections["tectonics"]?.items)
        XCTAssertEqual(items.map(\.id), ["a", "b"])
        XCTAssertEqual(items[0].text.text(7), "Plain words")
        XCTAssertEqual(items[1].refs.map(\.who), ["Someone"])
        XCTAssertEqual(doc.problems.first?.steps.count, 1)
        XCTAssertEqual(doc.problems.first?.answer.text(5), "A")
        XCTAssertEqual(doc.tools?.water?.keys.sorted(), ["basinKm2"])
        XCTAssertNil(doc.tools?.stations.first?.rainMm)
        XCTAssertTrue(doc.glossary.isEmpty)
        XCTAssertNil(GeoAdvLibrary.decode(Data("not json".utf8)))
        XCTAssertNil(GeoAdvLibrary.decode(Data("{\"format\":1}".utf8)))
    }

    // MARK: Text rule

    func testNearestLowerText() {
        let t = GeoAdvText(b5: "five", b6: nil, b7: "seven")
        XCTAssertEqual(t.text(4), "five")
        XCTAssertEqual(t.text(5), "five")
        XCTAssertEqual(t.text(6), "five")
        XCTAssertEqual(t.text(7), "seven")
        XCTAssertEqual(t.text(9), "seven")
        XCTAssertEqual(GeoAdvText(b5: "a", b6: "  ", b7: nil).text(7), "a")
        XCTAssertEqual(GeoAdvText(b5: "").text(6), "")
    }

    func testItemShows() {
        let item = GeoAdvItem(id: "x", text: GeoAdvText(b5: "x"), minBand: 6)
        XCTAssertFalse(item.shows(5))
        XCTAssertTrue(item.shows(6))
        XCTAssertTrue(item.shows(7))
        XCTAssertTrue(GeoAdvItem(id: "y", text: GeoAdvText(b5: "y")).shows(5))
    }

    // MARK: Store

    @MainActor
    func testStoreActiveOnlyWithOlder() {
        let store = GeoAdvStore(defaults: defaults)
        XCTAssertFalse(store.isActive(pick: .older), "nothing chosen yet")
        store.choose(.b6)
        XCTAssertEqual(store.band, 6)
        XCTAssertTrue(store.isActive(pick: .older))
        XCTAssertNotNil(defaults.string(forKey: GeoAdvStore.key))

        // A second store reading the same defaults agrees.
        let other = GeoAdvStore(defaults: defaults)
        XCTAssertEqual(other.chosen, .b6)
        XCTAssertEqual(other.band, 6)

        // Picking an age later switches it off and clears the record.
        XCTAssertFalse(store.isActive(pick: .age(9)))
        XCTAssertNil(store.chosen)
        XCTAssertNil(defaults.string(forKey: GeoAdvStore.key))
        XCTAssertFalse(store.isActive(pick: .older))
    }

    @MainActor
    func testStoreClearsForGradeAndNone() {
        let store = GeoAdvStore(defaults: defaults)
        store.choose(.b5)
        XCTAssertFalse(store.isActive(pick: .grade(3)))
        XCTAssertNil(store.chosen)
        store.choose(.b7)
        XCTAssertFalse(store.isActive(pick: nil))
        XCTAssertNil(store.band)
    }

    @MainActor
    func testSetBandIsClampedAndNeedsAChoice() {
        let store = GeoAdvStore(defaults: defaults)
        store.setBand(6)
        XCTAssertNil(store.band, "no band before a choice")
        store.choose(.b5)
        store.setBand(9)
        XCTAssertEqual(store.band, 7)
        store.setBand(1)
        XCTAssertEqual(store.band, 4)
        XCTAssertEqual(GeoAdvStore.read(defaults.string(forKey: GeoAdvStore.key)).band, 4)
        XCTAssertEqual(store.chosen, .b5)
    }

    func testReadDamagedRecord() {
        XCTAssertNil(GeoAdvStore.read(nil).chosen)
        XCTAssertNil(GeoAdvStore.read("{").chosen)
        XCTAssertNil(GeoAdvStore.read("{\"v\":1,\"chosen\":3}").chosen)
        let r = GeoAdvStore.read("{\"v\":1,\"chosen\":7,\"band\":12}")
        XCTAssertEqual(r.chosen, .b7)
        XCTAssertEqual(r.band, 7)
    }

    // MARK: Arithmetic (the same cases as web/tests/test_geo_advanced.py)

    func testPolyAreaOfOneDegreeSquare() {
        let square = [pt(0, 0), pt(1, 0), pt(1, 1), pt(0, 1)]
        let area = GeoAdvMath.polyAreaKm2(square)
        XCTAssertEqual(area, 12_364, accuracy: 12_364 * 0.005)
        XCTAssertEqual(GeoAdvMath.polyAreaKm2(square + [pt(0, 0)]), area, accuracy: 1e-6, "a closing point changes nothing")
        XCTAssertEqual(GeoAdvMath.polyAreaKm2(square.reversed()), area, accuracy: 1e-6)
        XCTAssertEqual(GeoAdvMath.polyAreaKm2([pt(0, 0), pt(1, 1)]), 0)
        let flat = GeoAdvMath.projectedAreaKm2(square, GeoProjection(kind: "equirect", lon0: 0, lat0: 0, k: 1, shift360: false))
        XCTAssertEqual(flat, 12_364, accuracy: 12_364 * 0.005)
    }

    func testPerimeterAndPath() {
        let square = [pt(0, 0), pt(1, 0), pt(1, 1), pt(0, 1)]
        let leg = GeoMath.haversineKm(pt(0, 0), pt(1, 0))
        XCTAssertEqual(GeoAdvMath.pathKm([pt(0, 0), pt(1, 0)]), leg, accuracy: 1e-9)
        XCTAssertEqual(GeoAdvMath.perimeterKm(square), 4 * leg, accuracy: 1)
        XCTAssertEqual(GeoAdvMath.perimeterKm(square, closed: false), 3 * leg, accuracy: 1)
        XCTAssertEqual(GeoAdvMath.pathKm([pt(0, 0)]), 0)
    }

    func testScaleFactor() {
        let proj = GeoProjection(kind: "equirect", lon0: -80, lat0: 8.4, k: cos(8.4 * .pi / 180), shift360: false)
        XCTAssertEqual(GeoAdvMath.scaleFactorEW(lat: 9.7, proj), 0.9964, accuracy: 0.0002)
    }

    func testSeasonality() throws {
        XCTAssertEqual(try XCTUnwrap(GeoAdvMath.seasonalityIndex(Array(repeating: 100, count: 12))), 0, accuracy: 1e-12)
        XCTAssertNil(GeoAdvMath.seasonalityIndex(Array(repeating: 0, count: 12)))
        XCTAssertNil(GeoAdvMath.seasonalityIndex([1, 2, 3]))
        // The base template's Panama City months (spec 9: about 0.598).
        let rain: [Double] = [30, 10, 15, 65, 225, 235, 170, 220, 255, 330, 250, 105]
        let si = try XCTUnwrap(GeoAdvMath.seasonalityIndex(rain))
        XCTAssertEqual(si, 0.598, accuracy: 0.001)
        XCTAssertEqual(GeoAdvMath.seasonalityClass(si), "rather seasonal with a short drier season")
        XCTAssertEqual(GeoAdvMath.seasonalityClass(0.1), "very equable")
        XCTAssertEqual(GeoAdvMath.seasonalityClass(1.5), "extreme, almost all rain in 1-2 months")
        XCTAssertEqual(GeoAdvMath.annualTotal(rain), 1910)
        let wd = try XCTUnwrap(GeoAdvMath.wettestDriest(rain))
        XCTAssertEqual(wd.wet, 10)
        XCTAssertEqual(wd.dry, 2)
    }

    func testSeasonalityOfBundledBaseMonths() throws {
        // Whatever the base file holds, a twelve-month record gives an index between 0 and 2 (11/6 at most).
        guard let months = GeoLibrary.country("pa")?.parts.climate?.months, months.rainMm.count == 12 else { return }
        let si = try XCTUnwrap(GeoAdvMath.seasonalityIndex(months.rainMm))
        XCTAssertTrue(si >= 0 && si <= 11.0 / 6.0)
    }

    func testClassBreaks() {
        let values: [Double] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, .nan]
        let quantile = GeoAdvMath.classBreaks(values, n: 5, quantile: true)
        XCTAssertEqual(quantile.count, 6)
        XCTAssertEqual(quantile.first, 1)
        XCTAssertEqual(quantile.last, 10)
        XCTAssertEqual(quantile, quantile.sorted())
        let equal = GeoAdvMath.classBreaks([0, 10], n: 5)
        XCTAssertEqual(equal.count, 6)
        for (edge, want) in zip(equal, [0.0, 2, 4, 6, 8, 10]) { XCTAssertEqual(edge, want, accuracy: 1e-9) }
        XCTAssertEqual(GeoAdvMath.classBreaks([], n: 5), [])
        XCTAssertEqual(GeoAdvMath.classOf(0, equal), 0)
        XCTAssertEqual(GeoAdvMath.classOf(3, equal), 1)
        XCTAssertEqual(GeoAdvMath.classOf(10, equal), 4)
        XCTAssertEqual(GeoAdvMath.classOf(nil, equal), -1)
        XCTAssertEqual(GeoAdvMath.classOf(5, []), -1)
    }

    func testDeriveRate() {
        let rate = GeoAdvMath.deriveRate(["a": 100, "b": 50, "c": 10], ["a": 4, "b": 0, "d": 1])
        XCTAssertEqual(rate, ["a": 25])
    }

    func testWaterBudget() throws {
        let template = try XCTUnwrap(GeoAdvLibrary.template)
        var p = (template.tools?.water ?? [:]).mapValues(\.v)
        p["transitsPerDay"] = 0
        p["townM3PerDay"] = 0
        p["evapMm"] = 0
        let b = GeoAdvMath.waterBudget(p)
        XCTAssertEqual(b.locksKm3, 0)
        XCTAssertEqual(b.townKm3, 0)
        XCTAssertEqual(b.evapKm3, 0)
        XCTAssertGreaterThan(b.balanceKm3, 0)
        XCTAssertGreaterThan(b.lakeCmPerDay, 0)

        // Hand-worked case: 1,000 km2 x 1,000 mm x 0.5 = 0.5 km3 in; 10 Panamax transits a day of 100,000 m3.
        let hand = GeoAdvMath.waterBudget(["basinKm2": 1000, "basinRainMm": 1000, "runoffFrac": 0.5, "lakeKm2": 100,
                                           "evapMm": 1000, "transitsPerDay": 10, "m3PerPanamax": 100_000, "neoShare": 0])
        XCTAssertEqual(hand.inflowKm3, 0.5, accuracy: 1e-12)
        XCTAssertEqual(hand.evapKm3, 0.1, accuracy: 1e-12)
        XCTAssertEqual(hand.locksKm3, 0.365, accuracy: 1e-12)
        XCTAssertEqual(hand.balanceKm3, 0.035, accuracy: 1e-12)
        XCTAssertEqual(hand.lakeCmPerDay, 0.035e9 / 365 / 100e6 * 100, accuracy: 1e-9)
        XCTAssertEqual(GeoAdvMath.waterBudget([:]).lakeCmPerDay, 0)
    }

    func testImperialArea() {
        XCTAssertEqual(GeoAdvMath.toImperialArea(100), 38.6102, accuracy: 1e-4)
    }

    func testStartLayersFollowBand() throws {
        let template = try XCTUnwrap(GeoAdvLibrary.template)
        let b5 = GeoAdvLayers.start(template, band: 5)
        let b7 = GeoAdvLayers.start(template, band: 7)
        XCTAssertTrue(b5.contains(.regions))
        XCTAssertFalse(b5.contains(.seas))
        XCTAssertTrue(b7.contains(.seas))
        XCTAssertEqual(GeoAdvLayers.start(nil, band: 6), .all)
    }

    func testNoScoreWords() {
        // The tool and card wording never counts or marks.
        let words = [GeoAdvWaterBudgetTool.firstLine, GeoAdvancedAgeChoices.line] + GeoAdvToolID.allCases.map(\.title)
            + Array(GeoAdvLibrary.sectionTitles.values)
        for w in words {
            XCTAssertNil(w.range(of: #"score|streak|points|correct|wrong|\d+\s*/\s*\d+"#, options: [.regularExpression, .caseInsensitive]), w)
        }
    }
}
