import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus": the progress store, the picker, the sentence filler, the plus-file reader and
/// the round runner's scoring (specification 3.10). Every test uses its own UserDefaults suite and a clock
/// it controls, so nothing here touches the app's real saved data or waits for real time.
final class LangProgressStoreTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private struct FakeRound: LangRound {
        let key: String
        var skill: LangSkill = .l
        func body(api: LangRoundAPI) -> AnyView { AnyView(EmptyView()) }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangProgressStoreTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        clock = Clock(date(2026, 12, 24, 10, 0))
        store = makeStore()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    private func makeStore() -> LangProgressStore {
        let clock = self.clock!
        return LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = hour
        parts.minute = minute
        return calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0)
    }

    private func ms(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private func savedJSON(_ code: String) throws -> [String: Any] {
        let data = try XCTUnwrap(defaults.data(forKey: "langProgress.v1." + code))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Content for the picker tests

    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" },
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" }
      },
      "groups": [
        { "id": "weather", "en": "Weather" }, { "id": "clothes", "en": "Clothes" },
        { "id": "colours", "en": "Colours" }, { "id": "nature", "en": "Nature" }
      ],
      "words": [
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" },
        { "id": "moon", "group": "weather", "t": "la luna", "en": "the moon", "icon": "wx:moon" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" },
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "icon": "animal:golden:6" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:panda-red:8" },
        { "id": "umbrella", "group": "clothes", "t": "un paraguas de hoja", "en": "a leaf umbrella", "icon": "animal:glass-manduriacu:7" },
        { "id": "red", "group": "colours", "t": "rojo", "en": "red", "icon": "swatch:#ff0000" },
        { "id": "blue", "group": "colours", "t": "azul", "en": "blue", "icon": "swatch:#0000ff" },
        { "id": "sun2", "group": "nature", "t": "El Sol", "en": "the Sun (again)", "icon": "wx:star" },
        { "id": "moonlike", "group": "nature", "t": "la nube", "en": "the cloud", "icon": "wx:moon" },
        { "id": "salt", "group": "nature", "t": "la sal", "en": "the salt" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [
        { "id": "wears", "t": "{animal} lleva {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "here", "t": "{animal} está aquí.", "en": "{animal} is here." },
        { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." }
      ]
    }
    """

    private let hebrew = """
    {
      "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL"] },
      "animals": { "golden": { "t": "הצפרדע הזהובה", "tr": "ha-tsfardea ha-zehuva", "en": "the golden frog" } },
      "groups": [ { "id": "clothes", "en": "Clothes" } ],
      "words": [ { "id": "scarf", "group": "clothes", "t": "צעיף", "tr": "tsa'if", "en": "a scarf" } ],
      "phrases": [ { "id": "wears", "t": "{animal} לובשת {clothes}.", "en": "{animal} is wearing {clothes}." } ]
    }
    """

    private func context(_ json: String, plus: LangPlusContent? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store,
                               animalOrder: ["golden", "panda-red"], voiceLookup: { _ in nil })
    }

    // MARK: The schedule

    func testSeenOnlyMovesANewItemToBoxOne() {
        let outcome = store.record("es", "w:sun", skill: .l, result: .seen)
        XCTAssertEqual(outcome.prevBox, 0)
        XCTAssertEqual(outcome.box, 1)
        XCTAssertFalse(outcome.promoted)
        XCTAssertEqual(outcome.level, 1)
        var item = store.item("es", "w:sun")
        XCTAssertEqual(item.seen, 1)
        XCTAssertEqual(item.n, 0)
        XCTAssertEqual(item.due, ms(clock.now))
        XCTAssertEqual(item.sk.l, [0, 0])
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.new, 1)

        // A second look changes nothing but the count.
        clock.now = date(2026, 12, 24, 11, 0)
        store.record("es", "w:sun", skill: .l, result: .seen)
        item = store.item("es", "w:sun")
        XCTAssertEqual(item.seen, 2)
        XCTAssertEqual(item.b, 1)
        XCTAssertEqual(item.due, ms(date(2026, 12, 24, 10, 0)))
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.new, 1)
    }

    func testRightPromotesOnlyOnceADayAndIsDueAtFourInTheMorning() {
        // First right answer: box 0 to 1, ready again soon.
        var outcome = store.record("es", "w:sun", skill: .l, result: .right)
        XCTAssertTrue(outcome.promoted)
        XCTAssertEqual(outcome.box, 1)
        XCTAssertEqual(outcome.due, ms(clock.now) + 10 * 60 * 1000)
        XCTAssertEqual(store.item("es", "w:sun").up, "2026-12-24")

        // Right again the same day: counted, but no second promotion and the due time stays.
        clock.now = date(2026, 12, 24, 15, 0)
        let dueBefore = store.item("es", "w:sun").due
        outcome = store.record("es", "w:sun", skill: .l, result: .right)
        XCTAssertFalse(outcome.promoted)
        XCTAssertEqual(outcome.box, 1)
        XCTAssertEqual(outcome.due, dueBefore)
        XCTAssertEqual(store.item("es", "w:sun").n, 2)
        XCTAssertEqual(store.item("es", "w:sun").ok, 2)
        XCTAssertEqual(store.item("es", "w:sun").sk.l, [2, 2])

        // The next day: box 2, ready one day ahead at 04:00 local time.
        clock.now = date(2026, 12, 25, 9, 0)
        outcome = store.record("es", "w:sun", skill: .r, result: .right)
        XCTAssertTrue(outcome.promoted)
        XCTAssertEqual(outcome.box, 2)
        XCTAssertEqual(outcome.due, ms(date(2026, 12, 26, 4, 0)))
        XCTAssertEqual(outcome.level, 2)

        // Before it is ready (03:00 the next morning) a right answer does not promote.
        clock.now = date(2026, 12, 26, 3, 0)
        outcome = store.record("es", "w:sun", skill: .l, result: .right)
        XCTAssertFalse(outcome.promoted)
        XCTAssertEqual(outcome.box, 2)
        XCTAssertEqual(outcome.due, ms(date(2026, 12, 26, 4, 0)))

        // Once it is ready: box 3, three days ahead at 04:00.
        clock.now = date(2026, 12, 26, 5, 0)
        outcome = store.record("es", "w:sun", skill: .l, result: .right)
        XCTAssertTrue(outcome.promoted)
        XCTAssertEqual(outcome.box, 3)
        XCTAssertEqual(outcome.due, ms(date(2026, 12, 29, 4, 0)))
        XCTAssertEqual(outcome.level, 3)
    }

    func testBoxNeverGoesAboveFive() {
        store.place("es", "w:sun", box: 5)
        clock.now = date(2027, 3, 1, 9, 0)
        let outcome = store.record("es", "w:sun", skill: .l, result: .right)
        XCTAssertEqual(outcome.box, 5)
        XCTAssertEqual(outcome.level, 4)
        XCTAssertEqual(outcome.due, ms(date(2027, 3, 22, 4, 0)))
    }

    func testHelpedNeverPromotes() {
        var outcome = store.record("es", "w:moon", skill: .r, result: .helped)
        XCTAssertEqual(outcome.box, 1)          // 0 becomes 1, and that is all
        XCTAssertFalse(outcome.promoted)
        XCTAssertEqual(outcome.due, ms(clock.now) + 10 * 60 * 1000)
        XCTAssertEqual(store.item("es", "w:moon").up, "")

        clock.now = date(2026, 12, 27, 9, 0)
        outcome = store.record("es", "w:moon", skill: .r, result: .helped)
        XCTAssertEqual(outcome.box, 1)
        XCTAssertFalse(outcome.promoted)
        let item = store.item("es", "w:moon")
        XCTAssertEqual(item.n, 2)
        XCTAssertEqual(item.ok, 0)
        XCTAssertEqual(item.sk.r, [0, 2])
        XCTAssertEqual(item.lapses, 0)
    }

    func testWrongGoesDownOneBoxAndNeverBelowOne() {
        store.place("es", "w:rain", box: 3)
        var outcome = store.record("es", "w:rain", skill: .l, result: .wrong)
        XCTAssertEqual(outcome.prevBox, 3)
        XCTAssertEqual(outcome.box, 2)
        XCTAssertEqual(outcome.due, ms(clock.now))
        outcome = store.record("es", "w:rain", skill: .l, result: .wrong)
        XCTAssertEqual(outcome.box, 1)
        outcome = store.record("es", "w:rain", skill: .l, result: .wrong)
        XCTAssertEqual(outcome.box, 1)
        let item = store.item("es", "w:rain")
        XCTAssertEqual(item.lapses, 3)
        XCTAssertEqual(item.n, 3)
        XCTAssertEqual(item.sk.l, [0, 3])

        // A new item answered wrong goes to box 1, not 0, and counts as met today.
        outcome = store.record("es", "w:red", skill: .l, result: .wrong)
        XCTAssertEqual(outcome.box, 1)
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.new, 1)
    }

    func testRecordSpeakMapsStarsAndIsNeverWrong() {
        store.recordSpeak("es", "w:sun", stars: 3)
        var item = store.item("es", "w:sun")
        XCTAssertEqual(item.stars, 3)
        XCTAssertEqual(item.sk.s, [1, 1])
        XCTAssertEqual(item.ok, 1)

        store.recordSpeak("es", "w:moon", stars: 2)
        item = store.item("es", "w:moon")
        XCTAssertEqual(item.stars, 2)
        XCTAssertEqual(item.sk.s, [0, 1])
        XCTAssertEqual(item.ok, 0)

        store.recordSpeak("es", "w:rain", stars: 1)
        store.recordSpeak("es", "w:rain", stars: 0)
        item = store.item("es", "w:rain")
        XCTAssertEqual(item.stars, 1)
        XCTAssertEqual(item.seen, 2)
        XCTAssertEqual(item.n, 0)
        XCTAssertEqual(item.lapses, 0)
        XCTAssertEqual(item.b, 1)

        // The best stars are kept, and out-of-range stars are brought into range.
        store.recordSpeak("es", "w:sun", stars: 1)
        XCTAssertEqual(store.item("es", "w:sun").stars, 3)
        store.recordSpeak("es", "w:moon", stars: 9)
        XCTAssertEqual(store.item("es", "w:moon").stars, 3)

        XCTAssertEqual(store.load("es").days["2026-12-24"]?.spk, 6)
    }

    func testOnlyTheLastNinetyDaysAreKept() {
        let start = date(2026, 1, 1, 10, 0)
        for offset in 0..<100 {
            clock.now = calendar.date(byAdding: .day, value: offset, to: start) ?? start
            store.record("es", "w:sun", skill: .l, result: .seen)
        }
        let days = store.load("es").days
        XCTAssertEqual(days.count, 90)
        XCTAssertNil(days["2026-01-01"])
        XCTAssertNil(days["2026-01-10"])
        XCTAssertNotNil(days["2026-01-11"])
        XCTAssertNotNil(days[store.today])
    }

    // MARK: Reading and writing

    func testCorruptOrMissingRecordLoadsEmpty() {
        XCTAssertTrue(store.load("fr").items.isEmpty)
        defaults.set(Data("this is not JSON {".utf8), forKey: "langProgress.v1.es")
        defaults.set(Data("[1, 2, 3]".utf8), forKey: "langProgress.v1.pt")
        defaults.set("a string, not data", forKey: "langProgress.v1.it")
        let fresh = makeStore()
        XCTAssertTrue(fresh.load("es").items.isEmpty)
        XCTAssertTrue(fresh.load("pt").items.isEmpty)
        XCTAssertTrue(fresh.load("it").items.isEmpty)
        XCTAssertEqual(fresh.item("es", "w:sun"), LangItem())
        // And it can be written to straight away.
        fresh.record("es", "w:sun", skill: .l, result: .right)
        XCTAssertEqual(fresh.item("es", "w:sun").b, 1)
    }

    func testDamagedItemsAreSkippedAndOddNumbersAreRead() {
        let json = """
        { "v": 1, "lang": "es", "items": {
            "w:sun": { "b": 2.0, "due": 1798100000000.0, "seen": "many", "n": 4, "ok": 3, "sk": { "l": [3, 4], "r": [1] } },
            "w:moon": "broken",
            "w:rain": { "b": 99, "stars": -4 }
          }, "days": { "2026-12-24": 5 } }
        """
        defaults.set(Data(json.utf8), forKey: "langProgress.v1.es")
        let fresh = makeStore()
        let sun = fresh.item("es", "w:sun")
        XCTAssertEqual(sun.b, 2)
        XCTAssertEqual(sun.due, 1_798_100_000_000)
        XCTAssertEqual(sun.seen, 0)
        XCTAssertEqual(sun.sk.l, [3, 4])
        XCTAssertEqual(sun.sk.r, [1, 0])
        XCTAssertEqual(fresh.item("es", "w:moon"), LangItem())
        XCTAssertEqual(fresh.item("es", "w:rain").b, 5)
        XCTAssertEqual(fresh.item("es", "w:rain").stars, 0)
        XCTAssertTrue(fresh.load("es").days.isEmpty)
    }

    func testUnknownFieldsSurviveAWrite() throws {
        let json = """
        { "v": 1, "lang": "es", "future": { "a": [1, "two", null, true] },
          "items": { "w:sun": { "b": 1, "due": 5, "zz": 5, "sk": { "l": [1, 1], "x": [7, 8] } } },
          "days": { "2026-12-24": { "n": 1, "q": true } } }
        """
        defaults.set(Data(json.utf8), forKey: "langProgress.v1.es")
        let fresh = makeStore()
        fresh.record("es", "w:sun", skill: .l, result: .right)
        fresh.record("es", "w:moon", skill: .l, result: .seen)

        let saved = try savedJSON("es")
        let future = try XCTUnwrap(saved["future"] as? [String: Any])
        let list = try XCTUnwrap(future["a"] as? [Any])
        XCTAssertEqual(list.count, 4)
        XCTAssertEqual(list[1] as? String, "two")
        let items = try XCTUnwrap(saved["items"] as? [String: Any])
        let sun = try XCTUnwrap(items["w:sun"] as? [String: Any])
        XCTAssertEqual(sun["zz"] as? Int, 5)
        XCTAssertEqual(sun["b"] as? Int, 2)
        let skills = try XCTUnwrap(sun["sk"] as? [String: Any])
        XCTAssertEqual(skills["x"] as? [Int], [7, 8])
        XCTAssertEqual(skills["l"] as? [Int], [2, 2])
        let days = try XCTUnwrap(saved["days"] as? [String: Any])
        let today = try XCTUnwrap(days["2026-12-24"] as? [String: Any])
        XCTAssertEqual(today["q"] as? Bool, true)
        XCTAssertEqual(today["n"] as? Int, 2)
        XCTAssertEqual(saved["lang"] as? String, "es")
    }

    func testSavedShapeUsesTheSharedFieldNames() throws {
        store.record("es", "w:rain", skill: .l, result: .right)
        let saved = try savedJSON("es")
        XCTAssertEqual(saved["v"] as? Int, 1)
        let items = try XCTUnwrap(saved["items"] as? [String: Any])
        let rain = try XCTUnwrap(items["w:rain"] as? [String: Any])
        for name in ["b", "due", "seen", "n", "ok", "lapses", "up", "last", "sk", "stars"] {
            XCTAssertNotNil(rain[name], name)
        }
        let days = try XCTUnwrap(saved["days"] as? [String: Any])
        let today = try XCTUnwrap(days["2026-12-24"] as? [String: Any])
        for name in ["n", "ok", "new", "sec", "spk"] {
            XCTAssertNotNil(today[name], name)
        }
    }

    /// The record shown in the specification (3.2), as the web app writes it.
    func testSharedFixtureDecodes() {
        let json = """
        { "v": 1, "lang": "es",
          "items": { "w:rain": { "b": 2, "due": 1798100000000, "seen": 5, "n": 4, "ok": 3, "lapses": 1, "up": "2026-12-24",
                                 "last": 1798000000000, "sk": { "l": [3,4], "r": [0,0], "s": [0,0], "b": [0,0] }, "stars": 2 } },
          "days": { "2026-12-24": { "n": 12, "ok": 10, "new": 3, "sec": 240, "spk": 2 } } }
        """
        let progress = LangProgress.decode(Data(json.utf8))
        XCTAssertEqual(progress.v, 1)
        XCTAssertEqual(progress.lang, "es")
        let rain = progress.items["w:rain"]
        XCTAssertEqual(rain?.b, 2)
        XCTAssertEqual(rain?.due, 1_798_100_000_000)
        XCTAssertEqual(rain?.seen, 5)
        XCTAssertEqual(rain?.n, 4)
        XCTAssertEqual(rain?.ok, 3)
        XCTAssertEqual(rain?.lapses, 1)
        XCTAssertEqual(rain?.up, "2026-12-24")
        XCTAssertEqual(rain?.last, 1_798_000_000_000)
        XCTAssertEqual(rain?.sk.l, [3, 4])
        XCTAssertEqual(rain?.stars, 2)
        XCTAssertEqual(rain?.level, 2)
        let day = progress.days["2026-12-24"]
        XCTAssertEqual(day?.n, 12)
        XCTAssertEqual(day?.ok, 10)
        XCTAssertEqual(day?.new, 3)
        XCTAssertEqual(day?.sec, 240)
        XCTAssertEqual(day?.spk, 2)
        // Written out and read back, it is the same.
        XCTAssertEqual(LangProgress.decode(progress.encoded()), progress)
    }

    func testSettingsStartSafeAndAreSaved() {
        XCTAssertFalse(store.settings.mic)
        XCTAssertFalse(store.settings.slow)
        XCTAssertEqual(store.settings.peek, "tap")
        XCTAssertEqual(store.settings.newPerDay, 6)
        XCTAssertEqual(store.settings.lang, "es")

        store.settings.mic = true
        store.settings.newPerDay = 9
        store.settings.placed["fr"] = true
        store.setSetting("tricky", .bool(true))
        let again = makeStore()
        XCTAssertTrue(again.settings.mic)
        XCTAssertEqual(again.settings.newPerDay, 9)
        XCTAssertEqual(again.settings.placed["fr"], true)
        XCTAssertTrue(again.settingBool("tricky"))
        XCTAssertFalse(again.settingBool("missing"))

        // Damaged settings fall back to the safe ones: the microphone is off.
        let damagedSettings = """
        { "mic": "yes", "peek": 3, "newPerDay": "lots" }
        """
        defaults.set(Data(damagedSettings.utf8), forKey: "langSettings.v1")
        let damaged = makeStore()
        XCTAssertFalse(damaged.settings.mic)
        XCTAssertEqual(damaged.settings.peek, "tap")
        XCTAssertEqual(damaged.settings.newPerDay, 6)
    }

    func testDueFreshAndNewLeftToday() {
        let keys = ["w:sun", "w:moon", "w:rain", "w:red", "w:sun"]
        XCTAssertEqual(store.fresh("es", keys: keys), ["w:sun", "w:moon", "w:rain", "w:red"])
        XCTAssertEqual(store.fresh("es", keys: keys, limit: 2), ["w:sun", "w:moon"])
        XCTAssertEqual(store.due("es", keys: keys), [])
        XCTAssertEqual(store.newLeftToday("es"), 6)

        store.record("es", "w:moon", skill: .l, result: .seen)        // due at 10:00
        clock.now = date(2026, 12, 24, 10, 5)
        store.record("es", "w:sun", skill: .l, result: .seen)         // due at 10:05
        store.record("es", "w:rain", skill: .l, result: .helped)      // due at 10:15
        XCTAssertEqual(store.newLeftToday("es"), 3)
        XCTAssertEqual(store.due("es", keys: keys), ["w:moon", "w:sun"])
        clock.now = date(2026, 12, 24, 10, 30)
        XCTAssertEqual(store.due("es", keys: keys), ["w:moon", "w:sun", "w:rain"])
        XCTAssertEqual(store.due("es", keys: keys, limit: 1), ["w:moon"])
        XCTAssertEqual(store.fresh("es", keys: keys), ["w:red"])

        store.settings.newPerDay = 3
        XCTAssertEqual(store.newLeftToday("es"), 0)
        // A new day starts the count again.
        clock.now = date(2026, 12, 25, 8, 0)
        XCTAssertEqual(store.newLeftToday("es"), 3)
    }

    func testSummaryCountsLevelsSkillsAndTheWeek() {
        let keys = ["w:sun", "w:moon", "w:rain", "w:red"]
        clock.now = date(2026, 12, 21, 10, 0)
        store.record("es", "w:sun", skill: .l, result: .right)
        clock.now = date(2026, 12, 24, 10, 0)
        store.record("es", "w:sun", skill: .r, result: .right)        // box 2
        store.record("es", "w:moon", skill: .l, result: .wrong)       // box 1, due now
        store.place("es", "w:rain", box: 4)
        store.addTime("es", seconds: 90)
        store.addTime("es", seconds: 30)

        let summary = store.summary("es", keys: keys)
        XCTAssertEqual(summary.total, 4)
        XCTAssertEqual(summary.levels, [1, 1, 1, 0, 1])
        XCTAssertEqual(summary.known, 1)
        XCTAssertEqual(summary.dueNow, 1)
        XCTAssertEqual(summary.today.n, 2)
        XCTAssertEqual(summary.today.ok, 1)
        XCTAssertEqual(summary.today.sec, 120)
        XCTAssertEqual(summary.today.new, 1)                          // placing does not count as new
        XCTAssertEqual(summary.skills.l, [1, 2])
        XCTAssertEqual(summary.skills.r, [1, 1])
        XCTAssertEqual(summary.week, [false, false, false, true, false, false, true])
    }

    func testPlaceNeverLowersAndNoteTopKeepsTheBest() {
        var outcome = store.place("es", "w:sun")
        XCTAssertEqual(outcome.box, 2)
        XCTAssertEqual(outcome.due, ms(date(2026, 12, 25, 4, 0)))
        XCTAssertEqual(store.item("es", "w:sun").up, "2026-12-24")
        XCTAssertNil(store.load("es").days["2026-12-24"]?.new)

        store.place("es", "w:moon", box: 4)
        outcome = store.place("es", "w:moon", box: 2)
        XCTAssertEqual(outcome.box, 4)
        XCTAssertFalse(outcome.promoted)

        XCTAssertEqual(store.noteTop("es", "w:moon"), 4)
        store.record("es", "w:moon", skill: .l, result: .wrong)       // box 3 now
        XCTAssertEqual(store.level("es", "w:moon"), 3)
        XCTAssertEqual(store.noteTop("es", "w:moon"), 4)              // the plant keeps its best shape
        XCTAssertEqual(store.item("es", "w:moon").top, 4)
        XCTAssertEqual(store.noteTop("es", "w:never"), 0)
        XCTAssertNil(store.load("es").items["w:never"])
    }

    func testResetClearsOneLanguageOnly() {
        store.record("es", "w:sun", skill: .l, result: .right)
        store.record("fr", "w:sun", skill: .l, result: .right)
        store.settings.placed["es"] = true
        store.settings.placed["fr"] = true
        store.reset("es")
        XCTAssertTrue(store.load("es").items.isEmpty)
        XCTAssertNil(defaults.data(forKey: "langProgress.v1.es"))
        XCTAssertEqual(store.item("fr", "w:sun").b, 1)
        XCTAssertNil(store.settings.placed["es"])
        XCTAssertEqual(store.settings.placed["fr"], true)
        XCTAssertTrue(makeStore().load("es").items.isEmpty)
    }

    func testOnChangeIsCalledAfterEveryWriteUntilStopped() {
        var calls: [String] = []
        let stop = store.onChange { code, key in calls.append(code + "/" + (key ?? "-")) }
        store.record("es", "w:sun", skill: .l, result: .seen)
        store.addTime("es", seconds: 5)
        stop()
        store.record("es", "w:moon", skill: .l, result: .seen)
        XCTAssertEqual(calls, ["es/w:sun", "es/-"])
    }

    func testLevelsAndChoiceCounts() {
        XCTAssertEqual((0...5).map { LangProgressStore.level(box: $0) }, [0, 1, 2, 3, 4, 4])
        XCTAssertEqual((0...5).map { LangProgressStore.choiceCount(box: $0) }, [2, 2, 3, 3, 4, 4])
    }

    // MARK: The picker

    func testContextIndexesWordsAnimalsAndMoods() throws {
        let ctx = try context(spanish)
        XCTAssertEqual(ctx.code, "es")
        XCTAssertEqual(ctx.dir, "ltr")
        XCTAssertFalse(ctx.hasVoice)
        XCTAssertNil(ctx.plus)
        XCTAssertNil(ctx.speech)
        XCTAssertEqual(ctx.keys("w").count, 11)
        XCTAssertEqual(ctx.keys("w", group: "clothes"), ["w:sunhat", "w:scarf", "w:umbrella"])
        XCTAssertEqual(ctx.keys("a"), ["a:golden", "a:panda-red"])
        XCTAssertEqual(ctx.keys("m"), ["m:sunny"])
        XCTAssertEqual(ctx.keys("c"), [])
        XCTAssertEqual(ctx.get("w:sun")?.t, "el sol")
        XCTAssertEqual(ctx.get("w:sun")?.group, "weather")
        XCTAssertEqual(ctx.get("a:golden")?.icon, "animal:golden")
        XCTAssertEqual(ctx.get("m:sunny")?.icon, "wx:sun")
        XCTAssertNil(ctx.get("w:nothing"))
        XCTAssertEqual(ctx.get("w:salt")?.hasPicture, false)
        XCTAssertEqual(ctx.text(for: "w:moon"), "la luna")
        XCTAssertEqual(ctx.text(for: "Hola"), "Hola")
        XCTAssertEqual(LangPlusContext.kind(of: "w:sun"), "w")
        XCTAssertEqual(LangPlusContext.kind(of: "Hola: sol"), "")
        XCTAssertEqual(LangPlusContext.itemID(of: "a:panda-red"), "panda-red")
    }

    func testSayWithNoVoiceFinishesAtOnceAndSaysNothing() throws {
        let ctx = try context(spanish)
        let done = expectation(description: "finished")
        ctx.say("w:sun") { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testPickSessionHonoursNewLimitsAndNeverRepeats() throws {
        let ctx = try context(spanish)
        let pool = ctx.keys("w") + ["w:sun", "w:moon"]

        // Nothing met yet: only new items, and no more than maxNew.
        var picked = LangPicker.pickSession(ctx, pool: pool, size: 8, maxNew: 3)
        XCTAssertEqual(picked.count, 3)
        XCTAssertEqual(Set(picked), ["w:sun", "w:moon", "w:rain"])

        for key in picked { store.record("es", key, skill: .l, result: .seen) }
        store.place("es", "w:blue")                                   // met, but not ready until tomorrow
        XCTAssertEqual(store.newLeftToday("es"), 3)

        picked = LangPicker.pickSession(ctx, pool: pool, size: 8, maxNew: 3)
        XCTAssertEqual(picked.count, 7)
        XCTAssertEqual(Set(picked).count, 7)
        XCTAssertTrue(Set(["w:sun", "w:moon", "w:rain", "w:blue"]).isSubset(of: Set(picked)))
        XCTAssertEqual(picked.filter { store.item("es", $0).b == 0 }.count, 3)

        // A smaller session takes the ready ones first.
        XCTAssertEqual(Set(LangPicker.pickSession(ctx, pool: pool, size: 3, maxNew: 3)), ["w:sun", "w:moon", "w:rain"])

        // No new items are left for today: the session is review only.
        store.settings.newPerDay = 3
        picked = LangPicker.pickSession(ctx, pool: pool, size: 8, maxNew: 3)
        XCTAssertEqual(Set(picked), ["w:sun", "w:moon", "w:rain", "w:blue"])
        XCTAssertEqual(LangPicker.pickSession(ctx, pool: pool, size: 0), [])
    }

    func testSpreadKeepsNeighboursInDifferentGroupsWhereItCan() {
        let groups = ["a1": "a", "a2": "a", "a3": "a", "b1": "b", "c1": "c"]
        let spread = LangPicker.spread(["a1", "a2", "a3", "b1", "c1"]) { groups[$0] ?? "" }
        XCTAssertEqual(spread, ["a1", "b1", "a2", "c1", "a3"])
        XCTAssertEqual(LangPicker.spread(["a1", "a2"]) { groups[$0] ?? "" }, ["a1", "a2"])
    }

    func testDistractorsNeverGiveTheTargetOrTheSameWordsOrPicture() throws {
        let ctx = try context(spanish)
        var random = LangRandom(seed: 7)
        for key in ctx.keys("w") {
            let target = try XCTUnwrap(ctx.get(key))
            let others = LangPicker.distractors(ctx, key, n: 20, mode: .meaning, using: &random)
            XCTAssertFalse(others.contains(key))
            XCTAssertEqual(Set(others).count, others.count)
            var texts: Set<String> = [LangPicker.plain(target.t)]
            var icons: Set<String> = target.icon.isEmpty ? [] : [target.icon]
            for other in others {
                let entry = try XCTUnwrap(ctx.get(other))
                XCTAssertEqual(entry.kind, "w")
                XCTAssertTrue(texts.insert(LangPicker.plain(entry.t)).inserted, "\(key) and \(other) have the same words")
                if !entry.icon.isEmpty {
                    XCTAssertTrue(icons.insert(entry.icon).inserted, "\(key) and \(other) have the same picture")
                }
            }
        }
        // "El Sol" is the same words as "el sol"; "la nube" shares the moon's picture.
        XCTAssertFalse(LangPicker.distractors(ctx, "w:sun", n: 20, using: &random).contains("w:sun2"))
        XCTAssertFalse(LangPicker.distractors(ctx, "w:moon", n: 20, using: &random).contains("w:moonlike"))
        // Animals are offered with animals.
        XCTAssertEqual(LangPicker.distractors(ctx, "a:golden", n: 5, using: &random), ["a:panda-red"])
        // Picture tiles never get a word with no picture.
        XCTAssertFalse(LangPicker.distractors(ctx, "w:sun", n: 20, requirePicture: true, using: &random).contains("w:salt"))
        XCTAssertEqual(LangPicker.distractors(ctx, "w:nothing", n: 2, using: &random), [])
    }

    func testDistractorsAreEasyAtFirstAndHarderLater() throws {
        let ctx = try context(spanish)
        var random = LangRandom(seed: 11)
        // Box 0: the first choice comes from another group.
        let easy = LangPicker.distractors(ctx, "w:sun", n: 1, using: &random)
        XCTAssertEqual(easy.count, 1)
        XCTAssertNotEqual(ctx.get(easy[0])?.group, "weather")
        // Box 3: the same group first.
        store.place("es", "w:sun", box: 3)
        let hard = LangPicker.distractors(ctx, "w:sun", n: 2, using: &random)
        XCTAssertEqual(Set(hard), ["w:moon", "w:rain"])
    }

    func testSoundDistractorsAreTheNearestByLetters() throws {
        let ctx = try context(spanish)
        XCTAssertEqual(LangPicker.soundForm("El  Sol!", languageCode: "es"), "sol")
        XCTAssertEqual(LangPicker.soundForm("un búho", languageCode: "es"), "buho")
        XCTAssertEqual(LangPicker.soundForm("el", languageCode: "es"), "el")
        XCTAssertEqual(LangPicker.soundDistance("sol", "sal"), 1.0 / 3.0, accuracy: 0.000_1)
        XCTAssertEqual(LangPicker.soundDistance("", ""), 0)
        XCTAssertEqual(LangPicker.soundDistance("el sol", "la sal", languageCode: "es"), 1.0 / 3.0, accuracy: 0.000_1)
        XCTAssertEqual(LangPicker.distractors(ctx, "w:sun", n: 1, mode: .sound), ["w:salt"])
        XCTAssertFalse(LangPicker.distractors(ctx, "w:sun", n: 20, mode: .sound).contains("w:sun2"))
    }

    // MARK: Sentences

    func testFillGivesTokensWithTheirKeys() throws {
        let ctx = try context(spanish)
        let filled = try XCTUnwrap(LangPicker.fill(ctx, "wears", animal: "a:golden", clothes: "w:umbrella"))
        XCTAssertEqual(filled.t, "La rana dorada lleva un paraguas de hoja.")
        XCTAssertEqual(filled.en, "The golden frog is wearing a leaf umbrella.")
        XCTAssertEqual(filled.tokens.map { $0.t }, ["La", "rana", "dorada", "lleva", "un", "paraguas", "de", "hoja."])
        XCTAssertEqual(filled.tokens.map { $0.key },
                       ["a:golden", "a:golden", "a:golden", nil, "w:umbrella", "w:umbrella", "w:umbrella", "w:umbrella"])

        let almost = try XCTUnwrap(LangPicker.fill(ctx, "almost", word: "w:sun"))
        XCTAssertEqual(almost.t, "¡Casi! Es el sol.")
        XCTAssertEqual(almost.tokens.last, LangToken(t: "sol.", key: "w:sun"))

        // A gap left open, or a phrase the language does not have, gives nothing.
        XCTAssertNil(LangPicker.fill(ctx, "wears", animal: "a:golden"))
        XCTAssertNil(LangPicker.fill(ctx, "does", animal: "a:golden", action: "w:sun"))
        // Plain text fills a gap with no key.
        let plain = try XCTUnwrap(LangPicker.fill(ctx, "here", animal: "Lola"))
        XCTAssertEqual(plain.tokens.first, LangToken(t: "Lola", key: nil))
    }

    func testFillKeepsLogicalOrderForHebrew() throws {
        let ctx = try context(hebrew)
        XCTAssertEqual(ctx.dir, "rtl")
        XCTAssertTrue(ctx.isRightToLeft)
        let filled = try XCTUnwrap(LangPicker.fill(ctx, "wears", animal: "a:golden", clothes: "w:scarf"))
        // First word first, whatever side of the screen it is drawn on.
        XCTAssertEqual(filled.tokens.map { $0.t }, ["הצפרדע", "הזהובה", "לובשת", "צעיף."])
        XCTAssertEqual(filled.tokens.map { $0.key }, ["a:golden", "a:golden", nil, "w:scarf"])
        XCTAssertEqual(filled.t, "הצפרדע הזהובה לובשת צעיף.")
        XCTAssertEqual(ctx.get("w:scarf")?.tr, "tsa'if")
    }

    // MARK: The plus file

    func testPlusFileIsReadLeniently() throws {
        let json = """
        { "_about": ["notes for writers"], "version": 1, "code": "es",
          "praise": [ { "t": "¡Genial!", "en": "Great!", "say": "he-NIAL" }, { "t": "", "en": "Not written yet" }, 7 ],
          "prompts": { "listen": { "t": "Escucha.", "en": "Listen." }, "again": { "t": "", "en": "Again" }, "bad": 3,
                       "whereIs": { "t": "¿Dónde está {word}?", "en": "Where is {word}?" } },
          "commands": [ { "id": "jump", "t": "¡Salta!", "en": "Jump!", "say": "SAL-ta", "word": "w:sun" },
                        { "id": "walk", "t": "¡Camina!", "en": "Walk!", "word": null }, { "id": "", "t": "x" } ],
          "sounds": [ { "id": "enye", "letters": "ñ", "like": "ny in canyon", "words": ["w:sun", 4] }, { "id": "empty" } ],
          "chant": "not a list",
          "noAction": ["golden", 5],
          "stories": [ { "id": "rainyday", "title": { "t": "Un día", "en": "A day" },
                         "pages": [ { "t": "Hace sol.", "en": "It is sunny.", "picture": "animal:golden:6", "words": ["w:sun"] }, { "t": "" } ] },
                       { "id": "nopages", "pages": [] } ] }
        """
        let plus = try XCTUnwrap(LangPlusContent.decode(Data(json.utf8)))
        XCTAssertEqual(plus.code, "es")
        XCTAssertEqual(plus.praise.map { $0.t }, ["¡Genial!"])
        XCTAssertEqual(plus.prompts.keys.sorted(), ["listen", "whereIs"])
        XCTAssertEqual(plus.commands.map { $0.id }, ["jump", "walk"])
        XCTAssertEqual(plus.command(id: "walk")?.word, "")
        XCTAssertEqual(plus.sounds.map { $0.id }, ["enye"])
        XCTAssertEqual(plus.sound(id: "enye")?.words, ["w:sun"])
        XCTAssertTrue(plus.chant.isEmpty)
        XCTAssertEqual(plus.noAction, ["golden"])
        XCTAssertEqual(plus.stories.map { $0.id }, ["rainyday"])
        XCTAssertEqual(plus.stories.first?.pages.count, 1)

        // An empty object is a plus file with nothing in it; anything else is not a plus file.
        XCTAssertEqual(LangPlusContent.decode(Data("{}".utf8)), LangPlusContent())
        XCTAssertNil(LangPlusContent.decode(Data("[]".utf8)))
        XCTAssertNil(LangPlusContent.decode(Data("nonsense".utf8)))
        // A language with no plus file in the app gives nil.
        XCTAssertNil(LangPlusContent.load(code: "zz-not-a-language"))
        XCTAssertNil(LangPlusContent.load(code: ""))

        // The context offers commands and sounds as items, and praise for a right answer.
        let ctx = try context(spanish, plus: plus)
        XCTAssertEqual(ctx.keys("c"), ["c:jump", "c:walk"])
        XCTAssertEqual(ctx.get("c:jump")?.icon, "wx:sun")
        XCTAssertEqual(ctx.keys("s"), ["s:enye"])
        XCTAssertEqual(ctx.get("s:enye")?.t, "ñ")
        XCTAssertEqual(ctx.praise()?.t, "¡Genial!")
        let prompt = try XCTUnwrap(plus.prompt("whereIs"))
        let asked = try XCTUnwrap(LangPicker.fill(t: prompt.t, en: prompt.en, slots: ["word": "w:moon"]) { ctx.get($0) })
        XCTAssertEqual(asked.t, "¿Dónde está la luna?")
        XCTAssertEqual(asked.en, "Where is the moon?")
    }

    // MARK: Rounds and the runner

    func testChoiceRoundsNeverNeedAVoiceOrAPictureThatIsNotThere() throws {
        // No voice: nothing is ever read aloud, so "hear" becomes a picture or the written word.
        var shape = LangRounds.shape(prompt: .hear, answers: .picture, hasVoice: false, hasPicture: true)
        XCTAssertEqual(shape?.prompt, .picture)
        XCTAssertEqual(shape?.answers, .text)
        shape = LangRounds.shape(prompt: .picture, answers: .sound, hasVoice: false, hasPicture: true)
        XCTAssertEqual(shape?.answers, .text)
        XCTAssertNil(LangRounds.shape(prompt: .hear, answers: .text, hasVoice: false, hasPicture: false))
        // A word with no picture is never a picture.
        shape = LangRounds.shape(prompt: .hear, answers: .picture, hasVoice: true, hasPicture: false)
        XCTAssertEqual(shape?.prompt, .hear)
        XCTAssertEqual(shape?.answers, .text)
        shape = LangRounds.shape(prompt: .hear, answers: .picture, hasVoice: true, hasPicture: true)
        XCTAssertEqual(shape?.prompt, .hear)
        XCTAssertEqual(shape?.answers, .picture)

        let ctx = try context(spanish)
        let round = try XCTUnwrap(LangRounds.choice(ctx, "w:sun", prompt: .hear, answers: .picture))
        XCTAssertEqual(round.prompt, .picture)
        XCTAssertEqual(round.answers, .text)
        XCTAssertEqual(round.skill, .r)
        XCTAssertEqual(round.options.count, 2)                        // box 0: two choices
        XCTAssertTrue(round.options.contains("w:sun"))
        XCTAssertNil(LangRounds.choice(ctx, "w:nothing"))
        XCTAssertNil(LangRounds.choice(ctx, "w:salt", prompt: .hear, answers: .text))
        XCTAssertEqual(LangRounds.meet(ctx, "w:sun")?.key, "w:sun")
        XCTAssertNil(LangRounds.meet(ctx, "w:nothing"))
    }

    func testRunnerScoresAMissedItemOnceAndBringsItBackAtMostTwice() throws {
        let ctx = try context(spanish)
        let keys = ["w:sun", "w:moon", "w:rain", "w:red", "w:blue"]
        let model = LangRunnerModel(ctx: ctx, rounds: keys.map { FakeRound(key: $0) })
        XCTAssertEqual(model.steps.count, 5)

        model.answered(.wrong)
        XCTAssertEqual(model.api?.result, .wrong)
        XCTAssertEqual(model.steps.count, 6)
        XCTAssertEqual(model.steps[3].round.key, "w:sun")             // after two other rounds
        XCTAssertTrue(model.steps[3].isRepeat)
        if case .almost(let t, _) = model.banner {
            XCTAssertEqual(t, "¡Casi! Es el sol.")
        } else {
            XCTFail("the almost phrase should be showing")
        }
        // A second answer in the same round changes nothing.
        model.answered(.right)
        XCTAssertEqual(store.item("es", "w:sun").n, 1)

        model.advance()
        model.answered(.right)                                        // moon
        model.advance()
        model.answered(.right)                                        // rain
        model.advance()
        XCTAssertEqual(model.current?.round.key, "w:sun")
        XCTAssertEqual(model.api?.isRepeat, true)
        model.answered(.wrong)                                        // the repeat: not scored, comes back once more
        XCTAssertEqual(model.steps.count, 7)
        model.advance()
        model.answered(.right)                                        // red
        model.advance()
        model.answered(.right)                                        // blue
        model.advance()
        XCTAssertEqual(model.current?.round.key, "w:sun")
        model.answered(.wrong)                                        // no third return
        XCTAssertEqual(model.steps.count, 7)
        model.advance()
        XCTAssertTrue(model.finished)

        let sun = store.item("es", "w:sun")
        XCTAssertEqual(sun.n, 1)
        XCTAssertEqual(sun.lapses, 1)
        XCTAssertEqual(store.item("es", "w:moon").ok, 1)
        XCTAssertEqual(model.practised, keys)
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.n, 5)
    }

    func testRunnerTurnsARightAnswerAfterAPeekIntoHelped() throws {
        let ctx = try context(spanish)
        let model = LangRunnerModel(ctx: ctx, rounds: [FakeRound(key: "w:sun", skill: .r), FakeRound(key: "w:moon")])
        XCTAssertEqual(model.peekText, "the sun")
        model.peek()
        model.answered(.right)
        XCTAssertEqual(model.api?.result, .helped)
        let sun = store.item("es", "w:sun")
        XCTAssertEqual(sun.n, 1)
        XCTAssertEqual(sun.ok, 0)
        XCTAssertEqual(sun.sk.r, [0, 1])
        XCTAssertEqual(model.steps.count, 2)                          // "helped" does not bring the item back

        model.advance()
        model.answered(.seen)                                         // a "seen" round moves on by itself
        XCTAssertTrue(model.finished)
        XCTAssertEqual(store.item("es", "w:moon").seen, 1)
    }

    func testRegistryStartsWithNoMissingFeatures() throws {
        let ctx = try context(spanish)
        let feature = LangFeature(id: "test", title: "Test", icon: "wx:sun", order: 2,
                                  makeView: { _ in AnyView(EmptyView()) },
                                  makeRound: { _, key in FakeRound(key: key) })
        let hidden = LangFeature(id: "hidden", title: "Hidden", icon: "wx:moon", order: 1,
                                 available: { _ in false }, makeView: { _ in AnyView(EmptyView()) })
        ctx.features = [feature, hidden]
        XCTAssertEqual(LangPlusRegistry.available(ctx).map { $0.id }, ["test"])
        XCTAssertEqual(LangPlusRegistry.round("test", ctx, "w:sun")?.key, "w:sun")
        XCTAssertNil(LangPlusRegistry.round("hidden", ctx, "w:sun"))
        XCTAssertNil(LangPlusRegistry.round("missing", ctx, "w:sun"))
        // Every built-in feature has its own id.
        let ids = LangPlusRegistry.builtIn().map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
    }
}
