import XCTest
@testable import WeatherFrog

/// Geography Animals, stability: the bundled files a tap on Panama needs, and the small guards that keep odd data
/// (a number that is not a number, a repeated id, a short list) from stopping the app. Pure checks only: nothing
/// here makes a request or touches the app's real saved data.
final class StabilityGeographyTests: XCTestCase {

    // MARK: The files behind "tap Panama"

    func testPanamaFileLoadsAsTheRealCountry() throws {
        let panama = try XCTUnwrap(GeoLibrary.country("pa"), "geo-pa.json should be bundled and readable")
        XCTAssertEqual(panama.iso2, "pa")
        XCTAssertEqual(panama.name, "Panama")
        XCTAssertFalse(panama.template, "the full geo-pa.json, not the small template, should be found")
        XCTAssertFalse(panama.map.outline.isEmpty, "Panama has an outline to draw")
        XCTAssertFalse(panama.map.regions.isEmpty)
        XCTAssertFalse(panama.map.places.isEmpty)
        for band in GeoBand.allCases {
            XCTAssertFalse(GeoPartInfo.shown(panama, band: band).isEmpty, "band \(band) shows parts")
        }
    }

    func testPanamaLooksTheSameHoweverItIsAskedFor() throws {
        // The continent list asks with the world file's code, the "Start here" card with the ready list.
        let lower = try XCTUnwrap(GeoLibrary.country("pa"))
        XCTAssertEqual(GeoLibrary.country("PA"), lower)
        XCTAssertEqual(GeoLibrary.country(" pa "), lower)
        XCTAssertNil(GeoLibrary.country(""))
        XCTAssertNil(GeoLibrary.country("zz"))
    }

    func testWorldFileListsPanamaAsReady() throws {
        let world = try XCTUnwrap(GeoLibrary.world, "geo-world.json should be bundled and readable")
        XCTAssertTrue(world.ready.contains("pa"))
        XCTAssertEqual(world.continents.count, 7)
        XCTAssertTrue(world.continents.contains { $0.id == "north-america" })
        let entry = try XCTUnwrap(world.countries.first { $0.a2.lowercased() == "pa" })
        XCTAssertEqual(entry.continent, "north-america")
        XCTAssertTrue(GeoLibrary.isReady(entry.a2, in: world))
        XCTAssertEqual(Set(world.continents.map(\.id)).count, world.continents.count, "continent ids are unique")
    }

    func testWorldShapesFileLoads() throws {
        let shapes = try XCTUnwrap(GeoLibrary.shapes, "geo-world-shapes.json should be bundled and readable")
        XCTAssertEqual(shapes.continents.count, 7)
        for continent in shapes.continents {
            XCTAssertFalse(continent.polys.isEmpty, continent.id)
        }
    }

    func testPrewarmIsSafeToRepeatAndKeepsTheSameAnswers() throws {
        let before = GeoLibrary.country("pa")
        GeoLibrary.prewarm()
        GeoLibrary.prewarm()
        XCTAssertEqual(GeoLibrary.country("pa"), before)
    }

    func testPrewarmFromManyThreadsAtOnce() {
        // LearnView reads the files on a background thread while the screen may ask for them too.
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            GeoLibrary.prewarm()
            XCTAssertNotNil(GeoLibrary.country("pa"))
        }
    }

    // MARK: Lists SwiftUI shows with ForEach (each id once)

    func testPanamaQuizzesHaveDistinctChoicesForEveryBand() throws {
        let panama = try XCTUnwrap(GeoLibrary.country("pa"))
        for part in GeoPartInfo.ids {
            for band in GeoBand.allCases {
                for item in GeoQuiz.items(panama, part: part, band: band) {
                    let ids = GeoQuiz.choices(item, band: band).map(\.id)
                    XCTAssertEqual(Set(ids).count, ids.count, "\(part) \(item.id) band \(band)")
                    let find = GeoQuiz.findChoices(item, country: panama, band: band).map(\.id)
                    XCTAssertEqual(Set(find).count, find.count, "\(part) \(item.id) band \(band)")
                }
            }
        }
    }

    func testRepeatedChoiceIdsBecomeOneButton() throws {
        let json = """
        {"id": "q", "kind": "choice", "q": "Which?",
         "choices": [{"id": "a", "text": "A"}, {"id": "a", "text": "A again"}, {"id": "b", "text": "B"}],
         "answer": "a"}
        """
        let item = try JSONDecoder().decode(GeoQuizItem.self, from: Data(json.utf8))
        let ids = GeoQuiz.choices(item, band: .b4).map(\.id)
        XCTAssertEqual(ids.sorted(), ["a", "b"])
    }

    func testPanamaMapIdsAreUnique() throws {
        let map = try XCTUnwrap(GeoLibrary.country("pa")).map
        XCTAssertEqual(Set(map.regions.map(\.id)).count, map.regions.count)
        XCTAssertEqual(Set(map.places.map(\.id)).count, map.places.count)
        XCTAssertEqual(Set(map.lines.map(\.id)).count, map.lines.count)
    }

    // MARK: Numbers that are not numbers

    func testHugeQuizAnswerNumberDoesNotStopTheApp() throws {
        // Int(1e20) would trap; such an answer is simply not a month.
        let huge = try? JSONDecoder().decode(GeoQuizAnswer.self, from: Data("1e20".utf8))
        if case .month? = huge { XCTFail("1e20 is not a month") }
        XCTAssertEqual(try JSONDecoder().decode(GeoQuizAnswer.self, from: Data("3".utf8)), .month(3))
        XCTAssertEqual(try JSONDecoder().decode(GeoQuizAnswer.self, from: Data("3.0".utf8)), .month(3))
        XCTAssertEqual(try JSONDecoder().decode(GeoQuizAnswer.self, from: Data("\"x\"".utf8)), .choice("x"))
    }

    func testCompassWordForANonNumberIsSafe() {
        XCTAssertEqual(GeoCompareMath.direction(.nan), "north")
        XCTAssertEqual(GeoCompareMath.direction(.infinity), "north")
        XCTAssertEqual(GeoCompareMath.direction(90), "east")
        XCTAssertEqual(GeoCompareMath.direction(-90), "west")
        XCTAssertEqual(GeoCompareMath.direction(359), "north")
    }

    func testClimateMonthsAlwaysTwelveFiniteNumbers() {
        XCTAssertEqual(GeoClimateChart.twelve([]), Array(repeating: 0, count: 12))
        XCTAssertEqual(GeoClimateChart.twelve([1, 2, 3]).count, 12)
        XCTAssertEqual(GeoClimateChart.twelve(Array(repeating: 5, count: 20)).count, 12)
        let odd = GeoClimateChart.twelve([.nan, .infinity, -.infinity, 4])
        XCTAssertEqual(odd.prefix(4), [0, 0, 0, 4])
        XCTAssertTrue(odd.allSatisfy(\.isFinite))
        XCTAssertEqual(GeoClimateMath.niceTop(.nan), 10)
        XCTAssertEqual(GeoClimateMath.niceTop(0), 10)
    }

    func testMotionUnitIsAlwaysBetweenZeroAndOne() {
        XCTAssertEqual(GeoMotion.unit(.nan), 0)
        XCTAssertEqual(GeoMotion.unit(-2), 0)
        XCTAssertEqual(GeoMotion.unit(0.5), 0.5)
        XCTAssertEqual(GeoMotion.unit(7), 1)
        XCTAssertEqual(GeoMotion.unit(.infinity), 0)
        XCTAssertNil(GeoMotion.animation(.default, reduceMotion: true))
        XCTAssertNotNil(GeoMotion.animation(.default, reduceMotion: false))
    }

    func testViewportStaysFiniteBeforeTheMapHasASize() {
        // The first layout pass can give a zero size; the map must still work out finite numbers.
        let box = CGRect(x: 0, y: 0, width: 100, height: 50)
        let zero = GeoMapViewport(size: .zero, box: box, zoom: .nan, pan: CGSize(width: CGFloat.nan, height: .infinity)).clamped()
        XCTAssertTrue(zero.zoom.isFinite)
        XCTAssertTrue(zero.pan.width.isFinite && zero.pan.height.isFinite)
        let p = zero.toScreen(CGPoint(x: 10, y: 10))
        XCTAssertTrue(p.x.isFinite && p.y.isFinite)
        let flat = GeoMapViewport(size: CGSize(width: 300, height: 200), box: .zero).focused(on: .zero)
        XCTAssertTrue(flat.zoom.isFinite && flat.scale.isFinite)
    }

    // MARK: Saved progress

    func testDamagedSavedProgressReadsAsEmpty() {
        XCTAssertEqual(GeoSavedState.read(nil), GeoSavedState())
        XCTAssertEqual(GeoSavedState.read(""), GeoSavedState())
        XCTAssertEqual(GeoSavedState.read("{not json"), GeoSavedState())
        XCTAssertEqual(GeoSavedState.read("[1,2,3]"), GeoSavedState())
        let odd = GeoSavedState.read(#"{"band": 1e300, "stamps": {"PA": "2026-01-01", "co": ""}, "seen": {"pa": ["where", "where", ""]}}"#)
        XCTAssertNil(odd.band)
        XCTAssertEqual(odd.stamps, ["pa": "2026-01-01"])
        XCTAssertEqual(odd.seen, ["pa": ["where"]])
    }
}
