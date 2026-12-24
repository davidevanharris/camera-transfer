import XCTest
@testable import WeatherFrog

/// Geography Animals: the age band, the parts seen and the stamps (docs/geography-animals-spec.md 1.2 and 4.5).
/// Every test uses its own UserDefaults suite and a clock it controls.
final class GeoStoreTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var clock: Clock!

    override func setUp() {
        super.setUp()
        suiteName = "GeoStoreTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        clock = Clock(day(2026, 12, 24))
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        clock = nil
        super.tearDown()
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var parts = DateComponents()
        parts.year = y; parts.month = m; parts.day = d; parts.hour = 12
        return Calendar(identifier: .gregorian).date(from: parts) ?? Date()
    }

    @MainActor
    private func makeStore() -> GeoStore {
        let clock = self.clock!
        return GeoStore(defaults: defaults, today: { clock.now })
    }

    // MARK: bandFor

    func testBandForEveryButtonOnTheCard() {
        let ages: [Int: GeoBand] = [5: .b1, 6: .b1, 7: .b2, 8: .b2, 9: .b3, 10: .b3, 11: .b3, 12: .b4, 13: .b4, 14: .b4]
        for (age, band) in ages { XCTAssertEqual(GeoPick.age(age).band, band, "age \(age)") }
        let grades: [Int: GeoBand] = [0: .b1, 1: .b1, 2: .b2, 3: .b2, 4: .b3, 5: .b3, 6: .b4, 7: .b4, 8: .b4]
        for (grade, band) in grades { XCTAssertEqual(GeoPick.grade(grade).band, band, "grade \(grade)") }
        XCTAssertEqual(GeoPick.older.band, .b4)
        // Age 11 is b3 and grade 6 is b4 on purpose (spec 1.2).
        XCTAssertEqual(GeoPick.age(11).band, .b3)
        XCTAssertEqual(GeoPick.grade(6).band, .b4)
    }

    @MainActor
    func testTheCardHasTheRightButtons() {
        XCTAssertEqual(GeoPick.ages, [5, 6, 7, 8, 9, 10, 11, 12, 13, 14])
        XCTAssertEqual(GeoPick.grades.map { GeoPick.grade($0).label }, ["K", "1", "2", "3", "4", "5", "6", "7", "8"])
        XCTAssertEqual(GeoPick.grade(0).spoken, "Kindergarten")
        XCTAssertEqual(GeoPick.older.label, "Older")
        XCTAssertTrue(GeoPick.age(9).isOnCard)
        XCTAssertFalse(GeoPick.age(30).isOnCard)
        XCTAssertEqual(GeoAgeCard.title, "How old are you?")
        XCTAssertEqual(GeoAgeCard.gradeTitle, "Or, what grade are you in?")
        XCTAssertTrue(GeoAgeCard.footnote.contains("It stays on this device."))
    }

    func testBandsCompareAndClamp() {
        XCTAssertTrue(GeoBand.b1 < .b2)
        XCTAssertTrue(GeoBand.b4 > .b3)
        XCTAssertEqual(GeoBand(clamping: 0), .b1)
        XCTAssertEqual(GeoBand(clamping: 9), .b4)
    }

    // MARK: Choosing and keeping

    @MainActor
    func testNoChoiceMeansTheAgeCard() {
        let store = makeStore()
        XCTAssertNil(store.pick)
        XCTAssertNil(store.band)
        XCTAssertTrue(store.stampList.isEmpty)
    }

    @MainActor
    func testTheChoiceSurvivesAReload() {
        let store = makeStore()
        store.choose(.grade(3))
        XCTAssertEqual(store.band, .b2)
        let again = makeStore()
        XCTAssertEqual(again.pick, .grade(3))
        XCTAssertEqual(again.band, .b2)
    }

    @MainActor
    func testNudgeMovesTheBandNotTheAgeAndStopsAtTheEnds() {
        let store = makeStore()
        store.choose(.age(6))
        store.nudge(1)
        XCTAssertEqual(store.band, .b2)
        XCTAssertEqual(store.pick, .age(6))
        store.nudge(-1); store.nudge(-1); store.nudge(-1)
        XCTAssertEqual(store.band, .b1)
        store.nudge(5); store.nudge(5); store.nudge(5); store.nudge(5)
        XCTAssertEqual(store.band, .b4)
        XCTAssertEqual(makeStore().band, .b4)
        // Choosing again on the card sets the band from the new choice.
        store.choose(.age(9))
        XCTAssertEqual(store.band, .b3)
    }

    // MARK: Parts and stamps

    @MainActor
    func testTheStampComesWhenEnoughDifferentPartsAreExplored() {
        let store = makeStore()
        store.choose(.age(8))
        for part in ["where", "map", "land", "climate"] {
            XCTAssertFalse(store.markSeen(part, in: "pa", need: 5))
        }
        // The same part again counts once.
        XCTAssertFalse(store.markSeen("map", in: "pa", need: 5))
        XCTAssertFalse(store.hasStamp("pa"))
        XCTAssertTrue(store.markSeen("animals", in: "PA", need: 5))
        XCTAssertTrue(store.hasStamp("pa"))
        XCTAssertEqual(store.stamps["pa"], "2026-12-24")
        // More parts change nothing about the stamp and never say "new" again.
        clock.now = day(2027, 1, 3)
        XCTAssertFalse(store.markSeen("people", in: "pa", need: 5))
        XCTAssertEqual(store.stamps["pa"], "2026-12-24")
        XCTAssertEqual(store.seenParts("pa"), ["where", "map", "land", "climate", "animals", "people"])
        // Kept for good.
        let again = makeStore()
        XCTAssertTrue(again.hasStamp("pa"))
        XCTAssertEqual(again.seen["pa"]?.count, 6)
    }

    @MainActor
    func testStampsAreListedNewestFirst() {
        let store = makeStore()
        clock.now = day(2026, 12, 20)
        store.markSeen("where", in: "pa", need: 1)
        clock.now = day(2027, 2, 1)
        store.markSeen("where", in: "cr", need: 1)
        XCTAssertEqual(store.stampList.map(\.iso2), ["cr", "pa"])
        XCTAssertEqual(store.stampList.first?.day, "2027-02-01")
    }

    @MainActor
    func testStartAgainClearsOnlyGeographyAnimals() {
        defaults.set("kept", forKey: "langplus.v1")
        let store = makeStore()
        store.choose(.older)
        store.markSeen("where", in: "pa", need: 1)
        store.reset()
        XCTAssertNil(store.band)
        XCTAssertTrue(store.stamps.isEmpty)
        XCTAssertNil(defaults.string(forKey: GeoStore.key))
        XCTAssertEqual(defaults.string(forKey: "langplus.v1"), "kept")
        XCTAssertNil(makeStore().pick)
    }

    // MARK: The saved shape (same as the web app's)

    @MainActor
    func testSavedShapeMatchesTheWebApp() throws {
        let store = makeStore()
        store.choose(.grade(0))
        store.markSeen("where", in: "pa", need: 5)
        let text = try XCTUnwrap(defaults.string(forKey: "geo.v1"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(object["v"] as? Int, 1)
        XCTAssertEqual(object["band"] as? Int, 1)
        let pick = try XCTUnwrap(object["pick"] as? [String: Any])
        XCTAssertEqual(pick["kind"] as? String, "grade")
        XCTAssertEqual(pick["value"] as? String, "K")
        XCTAssertEqual((object["seen"] as? [String: [String]])?["pa"], ["where"])
        XCTAssertEqual(Set(object.keys), ["v", "pick", "band", "seen", "stamps"])
    }

    @MainActor
    func testReadsWhatTheWebAppWritesAndSurvivesDamage() {
        defaults.set(#"{"v":1,"pick":{"kind":"age","value":10},"band":4,"seen":{"PA":["where","where","map"]},"stamps":{"pa":"2026-12-01"},"extra":true}"#,
                     forKey: GeoStore.key)
        let store = makeStore()
        XCTAssertEqual(store.pick, .age(10))
        XCTAssertEqual(store.band, .b4)
        XCTAssertEqual(store.seenParts("pa"), ["where", "map"])
        XCTAssertTrue(store.hasStamp("pa"))

        defaults.set(#"{"v":1,"pick":{"kind":"grade","value":"3"},"band":"oops"}"#, forKey: GeoStore.key)
        let second = makeStore()
        XCTAssertEqual(second.pick, .grade(3))
        XCTAssertEqual(second.band, .b2, "a damaged band is worked out again from the pick")

        defaults.set("not json at all", forKey: GeoStore.key)
        let third = makeStore()
        XCTAssertNil(third.pick)
        XCTAssertNil(third.band)
    }

    func testDayStringIsTheLocalDay() {
        let zone = TimeZone(identifier: "America/Panama") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23)) ?? Date()
        XCTAssertEqual(GeoStore.dayString(date, timeZone: zone), "2026-03-07")
    }
}
