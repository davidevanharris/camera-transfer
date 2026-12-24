import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 3: The Garden. The rules behind the screen: which words are plants,
/// the shape each is drawn with (never smaller than it has been), which are ready to water, the review
/// list (the store's due list, ten at most), the empty garden and the week's raindrops.
/// Every test uses its own UserDefaults suite and a clock it controls.
final class LangGardenTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangGardenTests-" + UUID().uuidString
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

    private var nowMs: Int64 {
        Int64((clock.now.timeIntervalSince1970 * 1000).rounded())
    }

    /// Writes a saved record for Spanish and starts a fresh store that reads it.
    private func seed(_ items: [String: [String: Any]], days: [String: [String: Any]] = [:]) throws {
        let record: [String: Any] = ["v": 1, "lang": "es", "items": items, "days": days]
        let data = try JSONSerialization.data(withJSONObject: record)
        defaults.set(data, forKey: "langProgress.v1.es")
        store = makeStore()
    }

    // Four word groups (one word has no picture), two animals and one weather sentence: twelve keys.
    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" },
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" }
      },
      "groups": [
        { "id": "weather", "en": "Weather", "t": "El tiempo" }, { "id": "clothes", "en": "Clothes" },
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
        { "id": "salt", "group": "nature", "t": "la sal", "en": "the salt" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [ { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." } ]
    }
    """

    private let allKeys = ["w:sun", "w:moon", "w:rain", "w:sunhat", "w:scarf", "w:umbrella", "w:red", "w:blue",
                           "w:salt", "a:golden", "a:panda-red", "m:sunny"]

    /// A context over the store as it is now, with no voice and no other features.
    private func garden() throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(spanish.utf8)))
        let ctx = LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store,
                                  animalOrder: ["golden", "panda-red"], voiceLookup: { _ in nil })
        ctx.features = []
        return ctx
    }

    private func plant(_ model: LangGardenModel, _ key: String) -> LangGardenPlant? {
        model.beds.flatMap { $0.plants }.first { $0.key == key }
    }

    // MARK: Beds and keys

    func testBedsFollowTheWordGroupsThenAnimalsAndWeather() throws {
        let ctx = try garden()
        let beds = LangGarden.beds(ctx)
        XCTAssertEqual(beds.map { $0.id }, ["weather", "clothes", "colours", "nature", "animals", "moods"])
        XCTAssertEqual(beds.map { $0.keys.count }, [3, 3, 2, 1, 2, 1])
        XCTAssertEqual(beds.first?.title, "El tiempo")
        XCTAssertEqual(beds.first?.en, "Weather")
        XCTAssertEqual(beds.last?.en, "Today's weather")
        XCTAssertEqual(LangGarden.keys(ctx), allKeys)
    }

    func testFeatureDescribesItself() throws {
        let ctx = try garden()
        let feature = LangGarden.feature
        XCTAssertEqual(feature.id, "garden")
        XCTAssertEqual(feature.title, "The Garden")
        XCTAssertEqual(feature.icon, "wx:rainbow")
        XCTAssertEqual(feature.order, 3)
        XCTAssertTrue(feature.available(ctx))
        XCTAssertNil(feature.makeRound)
    }

    // MARK: Plant shape from level and top

    func testPlantShapeComesFromLevelAndTop() throws {
        let now = nowMs
        try seed([
            "w:sun": ["b": 1, "due": now + 1000],
            "w:moon": ["b": 2, "due": now - 1],
            "w:rain": ["b": 3, "due": now + 5],
            "w:sunhat": ["b": 4, "due": now + 5],
            "w:red": ["b": 5, "due": now + 5],
            "w:blue": ["b": 1, "due": now, "top": 3],
            "a:golden": ["b": 2, "due": now + 5, "top": 4],
            "m:sunny": ["b": 0, "due": 0],
            "w:zzz": ["b": 3, "due": 0],
        ])
        let ctx = try garden()
        let model = LangGarden.model(ctx)

        // Only words that have been met are plants; a bed with none is left out.
        XCTAssertEqual(model.beds.map { $0.id }, ["weather", "clothes", "colours", "animals"])
        XCTAssertEqual(model.beds.map { $0.plants.map { $0.key } },
                       [["w:sun", "w:moon", "w:rain"], ["w:sunhat"], ["w:red", "w:blue"], ["a:golden"]])
        XCTAssertEqual(plant(model, "w:sun"), LangGardenPlant(key: "w:sun", level: 1, shape: 1, thirsty: false))
        XCTAssertEqual(plant(model, "w:moon"), LangGardenPlant(key: "w:moon", level: 2, shape: 2, thirsty: true))
        XCTAssertEqual(plant(model, "w:rain"), LangGardenPlant(key: "w:rain", level: 3, shape: 3, thirsty: false))
        XCTAssertEqual(plant(model, "w:sunhat"), LangGardenPlant(key: "w:sunhat", level: 4, shape: 4, thirsty: false))
        XCTAssertEqual(plant(model, "w:red"), LangGardenPlant(key: "w:red", level: 4, shape: 4, thirsty: false))
        // The best level reached is what is drawn, and a word due exactly now is ready.
        XCTAssertEqual(plant(model, "w:blue"), LangGardenPlant(key: "w:blue", level: 1, shape: 3, thirsty: true))
        XCTAssertEqual(plant(model, "a:golden"), LangGardenPlant(key: "a:golden", level: 2, shape: 4, thirsty: false))
        XCTAssertNil(plant(model, "m:sunny"))

        XCTAssertEqual(model.met, 7)
        XCTAssertEqual(model.shapes, [0, 1, 1, 2, 3])
        XCTAssertEqual(model.dueCount, 2)
        XCTAssertEqual(model.line, "2 plants are ready to water.")
        XCTAssertEqual(model.review, ["w:moon", "w:blue"])

        // Drawing remembers each plant's best level; words that are not plants are left alone.
        XCTAssertEqual(store.item("es", "w:sun").top, 1)
        XCTAssertEqual(store.item("es", "w:red").top, 4)
        XCTAssertEqual(store.item("es", "w:blue").top, 3)
        XCTAssertEqual(store.item("es", "w:zzz").top, 0)
        XCTAssertEqual(store.item("es", "m:sunny").top, 0)
    }

    func testShapeLevelTableAndLabels() {
        XCTAssertEqual(LangGarden.shapeLevel(level: 2, top: 0), 2)
        XCTAssertEqual(LangGarden.shapeLevel(level: 2, top: 4), 4)
        XCTAssertEqual(LangGarden.shapeLevel(level: 4, top: 1), 4)
        XCTAssertEqual(LangGarden.shapeLevel(level: 0, top: 0), 0)
        XCTAssertEqual(LangGarden.shapeLevel(level: 9, top: -3), 4)
        XCTAssertEqual(LangGarden.plantLabel(shape: 4, thirsty: true), ", flower, ready to water")
        XCTAssertEqual(LangGarden.plantLabel(shape: 1, thirsty: false), ", seed")
    }

    // MARK: The review list

    func testReviewListIsTheStoresDueListCappedAtTen() throws {
        let now = nowMs
        var items: [String: [String: Any]] = [:]
        for (index, key) in allKeys.enumerated() {
            items[key] = ["b": 1, "due": now - Int64(index + 1) * 1000]
        }
        try seed(items)
        let ctx = try garden()

        let review = LangGarden.reviewKeys(ctx)
        XCTAssertEqual(review, store.due("es", keys: LangGarden.keys(ctx), limit: 10))
        // The ten that have waited longest.
        XCTAssertEqual(review, ["m:sunny", "a:panda-red", "a:golden", "w:salt", "w:blue", "w:red", "w:umbrella",
                                "w:scarf", "w:sunhat", "w:rain"])

        let model = LangGarden.model(ctx)
        XCTAssertEqual(model.dueCount, 12)
        XCTAssertEqual(model.review.count, 10)
        XCTAssertEqual(model.line, "Some plants are thirsty.")
        XCTAssertNil(model.line.rangeOfCharacter(from: .decimalDigits), "never a number above ten")

        // Mixed across the beds: the same words, with neighbours from different beds where that can be done.
        XCTAssertEqual(LangGarden.reviewOrder(ctx), ["m:sunny", "a:panda-red", "w:salt", "a:golden", "w:blue",
                                                     "w:umbrella", "w:red", "w:scarf", "w:rain", "w:sunhat"])
        let rounds = LangGarden.reviewRounds(ctx)
        XCTAssertEqual(rounds.map { $0.key }, LangGarden.reviewOrder(ctx))
        // The only weather sentence has nothing to be mixed up with, so it is met again instead of asked about.
        XCTAssertTrue(rounds.first is LangMeetRound)
        XCTAssertTrue(rounds[1] is LangChoiceRound)
    }

    func testAFewThirstyPlantsAreCounted() throws {
        let now = nowMs
        try seed([
            "w:sun": ["b": 1, "due": now - 3],
            "w:red": ["b": 2, "due": now - 2],
            "a:golden": ["b": 1, "due": now - 1],
            "w:rain": ["b": 3, "due": now + 1],
        ])
        let ctx = try garden()
        let model = LangGarden.model(ctx)
        XCTAssertEqual(model.dueCount, 3)
        XCTAssertEqual(model.line, "3 plants are ready to water.")
        XCTAssertEqual(model.review, ["w:sun", "w:red", "a:golden"])
        XCTAssertEqual(LangGarden.reviewRounds(ctx).count, 3)
    }

    func testThirstyLineNeverCountsAboveTen() {
        XCTAssertEqual(LangGarden.thirstyLine(0), "Every plant has had a drink.")
        XCTAssertEqual(LangGarden.thirstyLine(1), "1 plant is ready to water.")
        XCTAssertEqual(LangGarden.thirstyLine(10), "10 plants are ready to water.")
        XCTAssertEqual(LangGarden.thirstyLine(11), "Some plants are thirsty.")
        XCTAssertEqual(LangGarden.thirstyLine(250), "Some plants are thirsty.")
        XCTAssertEqual(LangGarden.thirstyLine(0, met: 0), "")
    }

    func testRoundKindFollowsTheBox() throws {
        for box in 0...2 {
            let kinds = LangGarden.mode(box: box, hasPicture: true, hasVoice: true)
            XCTAssertEqual(kinds.prompt, .hear)
            XCTAssertEqual(kinds.answers, .picture)
        }
        let three = LangGarden.mode(box: 3, hasPicture: true, hasVoice: true)
        XCTAssertEqual(three.prompt, .picture)
        XCTAssertEqual(three.answers, .sound)
        for box in 4...5 {
            let kinds = LangGarden.mode(box: box, hasPicture: true, hasVoice: true)
            XCTAssertEqual(kinds.prompt, .hear)
            XCTAssertEqual(kinds.answers, .text)
        }
        // A word with no picture is only asked with written answers.
        let plain = LangGarden.mode(box: 1, hasPicture: false, hasVoice: true)
        XCTAssertEqual(plain.prompt, .hear)
        XCTAssertEqual(plain.answers, .text)
        // No voice for the language: nothing is ever read aloud.
        let quiet = LangGarden.mode(box: 1, hasPicture: true, hasVoice: false)
        XCTAssertEqual(quiet.prompt, .picture)
        XCTAssertEqual(quiet.answers, .text)

        let ctx = try garden()
        XCTAssertFalse(ctx.hasVoice)
        let sun = try XCTUnwrap(LangGarden.mode(ctx, "w:sun"))
        XCTAssertEqual(sun.prompt, .picture)
        XCTAssertEqual(sun.answers, .text)
        XCTAssertNil(LangGarden.mode(ctx, "w:nothing"))
    }

    // MARK: A lapse never shrinks a plant

    func testLapseDoesNotReduceTheDrawnShape() throws {
        try seed(["w:sunhat": ["b": 4, "due": nowMs - 1]])
        let ctx = try garden()
        XCTAssertEqual(plant(LangGarden.model(ctx), "w:sunhat"),
                       LangGardenPlant(key: "w:sunhat", level: 4, shape: 4, thirsty: true))

        store.record("es", "w:sunhat", skill: .l, result: .wrong)
        store.record("es", "w:sunhat", skill: .l, result: .wrong)
        // The box falls quietly in the store...
        XCTAssertEqual(store.item("es", "w:sunhat").b, 2)
        XCTAssertEqual(store.level("es", "w:sunhat"), 2)
        XCTAssertEqual(store.item("es", "w:sunhat").top, 4)
        // ...and the plant keeps its tallest shape and shows the watering can.
        XCTAssertEqual(plant(LangGarden.model(ctx), "w:sunhat"),
                       LangGardenPlant(key: "w:sunhat", level: 2, shape: 4, thirsty: true))

        // After it is watered the can goes and the shape is still the flower.
        clock.now = date(2026, 12, 25, 9, 0)
        let outcome = store.record("es", "w:sunhat", skill: .l, result: .right)
        XCTAssertEqual(outcome.box, 3)
        XCTAssertEqual(plant(LangGarden.model(ctx), "w:sunhat"),
                       LangGardenPlant(key: "w:sunhat", level: 3, shape: 4, thirsty: false))
    }

    // MARK: The empty garden

    func testEmptyGardenOffersTheFirstWords() throws {
        let ctx = try garden()
        let model = LangGarden.model(ctx)
        XCTAssertEqual(model.met, 0)
        XCTAssertTrue(model.beds.isEmpty)
        XCTAssertEqual(model.dueCount, 0)
        XCTAssertEqual(model.line, "")
        XCTAssertTrue(model.review.isEmpty)
        XCTAssertTrue(LangGarden.reviewRounds(ctx).isEmpty)
        // Looking at an empty garden saves nothing.
        XCTAssertNil(defaults.data(forKey: "langProgress.v1.es"))

        // Without Today's Hop the garden introduces the first three words itself.
        XCTAssertEqual(LangGarden.start(ctx), .meet(["w:sun", "w:moon", "w:rain"]))

        // With Today's Hop on offer, the button opens it.
        ctx.features = [LangFeature(id: "hop", title: "Today's Hop", icon: "wx:sun", order: 1,
                                    makeView: { _ in AnyView(EmptyView()) })]
        XCTAssertEqual(LangGarden.start(ctx), .hop)
        // A Hop that cannot run here does not count.
        ctx.features = [LangFeature(id: "hop", title: "Today's Hop", icon: "wx:sun", order: 1,
                                    available: { _ in false }, makeView: { _ in AnyView(EmptyView()) })]
        XCTAssertEqual(LangGarden.start(ctx), .meet(["w:sun", "w:moon", "w:rain"]))

        // No new words left today and no Hop: nothing to start, and no dead button.
        ctx.features = []
        store.settings.newPerDay = 0
        XCTAssertEqual(LangGarden.start(ctx), .nothing)
    }

    func testFirstWordsRespectTodaysAllowance() throws {
        let ctx = try garden()
        store.settings.newPerDay = 2
        XCTAssertEqual(LangGarden.start(ctx), .meet(["w:sun", "w:moon"]))
        // One word met: it is a plant now, and one more may be met today.
        store.record("es", "w:sun", skill: .l, result: .seen)
        let model = LangGarden.model(ctx)
        XCTAssertEqual(model.met, 1)
        XCTAssertEqual(plant(model, "w:sun"), LangGardenPlant(key: "w:sun", level: 1, shape: 1, thirsty: true))
        XCTAssertEqual(LangGarden.start(ctx), .meet(["w:moon"]))
    }

    // MARK: The week's raindrops

    func testWeekStripComesFromTheSavedDays() throws {
        // The same days as the shared record web/tests/fixtures/langplus-progress.json: 22 and 24 December 2026.
        try seed(["w:sun": ["b": 2, "due": 1_798_200_000_000 as Int64]],
                 days: ["2026-12-22": ["n": 4, "ok": 4, "new": 1, "sec": 60, "spk": 0],
                        "2026-12-24": ["n": 12, "ok": 10, "new": 3, "sec": 240, "spk": 2]])
        let ctx = try garden()

        clock.now = date(2026, 12, 24, 12, 0)
        var model = LangGarden.model(ctx)
        XCTAssertEqual(model.week, [false, false, false, false, true, false, true])
        XCTAssertEqual(model.week, store.summary("es", keys: LangGarden.keys(ctx)).week)
        XCTAssertEqual(LangGarden.weekLabel(model.week), "This week's raindrops: 2 days of play")

        // The drops move along with the days.
        clock.now = date(2026, 12, 26, 9, 0)
        model = LangGarden.model(ctx)
        XCTAssertEqual(model.week, [false, false, true, false, true, false, false])

        // A week away changes nothing but the drops, and nothing is said about it.
        clock.now = date(2027, 1, 5, 12, 0)
        model = LangGarden.model(ctx)
        XCTAssertEqual(model.week, [false, false, false, false, false, false, false])
        XCTAssertEqual(LangGarden.weekLabel(model.week), "This week's raindrops")
        XCTAssertEqual(LangGarden.weekLabel([false, false, false, false, false, false, true]),
                       "This week's raindrops: 1 day of play")
        XCTAssertEqual(model.met, 1)
        XCTAssertEqual(plant(model, "w:sun")?.shape, 2)
    }
}
