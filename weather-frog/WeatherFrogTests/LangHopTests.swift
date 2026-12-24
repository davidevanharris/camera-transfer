import XCTest
import SwiftUI
import AVFoundation
@testable import WeatherFrog

/// Language Animals "plus", feature 1: Today's Hop. The choosing (which items, which rounds, in what order) is
/// plain logic, so it is tested here with its own UserDefaults suite, a clock the test controls and a small
/// made-up language. Nothing here touches the app's real saved data, the microphone or a voice.
final class LangHopTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private struct FakeRound: LangRound {
        let key: String
        var skill: LangSkill = .b
        func body(api: LangRoundAPI) -> AnyView { AnyView(EmptyView()) }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangHopTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        clock = Clock(date(2026, 12, 24, 10, 0))
        let clock = self.clock!
        store = LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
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

    // MARK: A made-up language

    /// 24 words in four groups and three animals. The colours and numbers come first in the file, so
    /// "today's words first" can be told apart from file order. One word (coat) has no picture.
    private let language = """
    {
      "language": { "code": "zz", "en": "Test", "own": "Test", "dir": "ltr", "voices": ["zz-ZZ"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" },
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" },
        "koala-nsw": { "t": "el koala", "en": "the koala", "kind": "koala" }
      },
      "groups": [
        { "id": "colours", "en": "Colours" }, { "id": "numbers", "en": "Numbers" },
        { "id": "weather", "en": "Weather" }, { "id": "clothes", "en": "Clothes" }
      ],
      "words": [
        { "id": "c1", "group": "colours", "t": "rojo", "en": "red", "icon": "swatch:#d93a3a" },
        { "id": "c2", "group": "colours", "t": "azul", "en": "blue", "icon": "swatch:#2f6fdb" },
        { "id": "c3", "group": "colours", "t": "verde", "en": "green", "icon": "swatch:#2e9e4f" },
        { "id": "c4", "group": "colours", "t": "amarillo", "en": "yellow", "icon": "swatch:#f2cf2e" },
        { "id": "c5", "group": "colours", "t": "rosado", "en": "pink", "icon": "swatch:#f48fb1" },
        { "id": "c6", "group": "colours", "t": "morado", "en": "purple", "icon": "swatch:#8e44ad" },
        { "id": "n1", "group": "numbers", "t": "uno", "en": "one", "icon": "dots:1" },
        { "id": "n2", "group": "numbers", "t": "dos", "en": "two", "icon": "dots:2" },
        { "id": "n3", "group": "numbers", "t": "tres", "en": "three", "icon": "dots:3" },
        { "id": "n4", "group": "numbers", "t": "cuatro", "en": "four", "icon": "dots:4" },
        { "id": "n5", "group": "numbers", "t": "cinco", "en": "five", "icon": "dots:5" },
        { "id": "n6", "group": "numbers", "t": "seis", "en": "six", "icon": "dots:6" },
        { "id": "moon", "group": "weather", "t": "la luna", "en": "the moon", "icon": "wx:moon" },
        { "id": "cloud", "group": "weather", "t": "la nube", "en": "the cloud", "icon": "wx:cloud" },
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" },
        { "id": "star", "group": "weather", "t": "la estrella", "en": "the star", "icon": "wx:star" },
        { "id": "fog", "group": "weather", "t": "la niebla", "en": "the fog", "icon": "wx:fog" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:panda-red:8" },
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "icon": "animal:golden:6" },
        { "id": "coat", "group": "clothes", "t": "un abrigo", "en": "a coat" },
        { "id": "boots", "group": "clothes", "t": "unas botas", "en": "boots", "icon": "land:choco" },
        { "id": "gloves", "group": "clothes", "t": "unos guantes", "en": "gloves", "icon": "land:panama" },
        { "id": "shoes", "group": "clothes", "t": "unos zapatos", "en": "shoes", "icon": "land:escudo" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [
        { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." },
        { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" }
      ]
    }
    """

    /// Today: sunny, the golden frog, in a sun hat. No voice unless one is given, and no other features.
    private func context(mood: String = "sunny", animals: [String] = ["golden"],
                         voice: AVSpeechSynthesisVoice? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(language.utf8)))
        let ctx = LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store,
                                  weather: LangWeatherNow(mood: mood, isDay: true, tempC: 20), animalsToday: animals,
                                  animalOrder: ["golden", "panda-red", "koala-nsw"], voiceLookup: { _ in voice })
        ctx.features = []
        return ctx
    }

    private func lender(_ ids: [String]) -> LangHop.Lender {
        { id, _, key in
            guard ids.contains(id) else { return nil }
            return FakeRound(key: key)
        }
    }

    private func kinds(_ steps: [LangHop.Step]) -> [LangHop.StepKind] { steps.map { $0.kind } }
    private func keys(_ steps: [LangHop.Step]) -> [String] { steps.map { $0.key } }

    private func hasNeighbouringMakingRounds(_ steps: [LangHop.Step]) -> Bool {
        guard steps.count > 1 else { return false }
        for index in 1..<steps.count where steps[index].production && steps[index - 1].production { return true }
        return false
    }

    // MARK: The feature and the pool

    func testFeatureDescribesItself() throws {
        let ctx = try context()
        XCTAssertEqual(LangHop.feature.id, "hop")
        XCTAssertEqual(LangHop.feature.title, "Today's hop")
        XCTAssertEqual(LangHop.feature.order, 1)
        XCTAssertTrue(LangHop.feature.available(ctx))
        XCTAssertNil(LangHop.feature.makeRound)
        XCTAssertNotEqual(LanguageIcon.parse(LangHop.feature.icon), .letter)

        // A language with no words has nothing to hop through.
        let bare = LanguagePack(language: LanguageInfo(code: "zy"),
                                animals: ["golden": LanguageAnimalName(t: "la rana", en: "the frog")])
        let none = LangPlusContext(pack: bare, plus: nil, loadsPlus: false, store: store,
                                   animalOrder: ["golden"], voiceLookup: { _ in nil })
        XCTAssertFalse(LangHop.feature.available(none))
        XCTAssertEqual(LangHop.session(none).mode, .learn)             // the animal's name can still be met

        XCTAssertEqual(LangHop.plantLine(0), "Your garden is waiting.")
        XCTAssertEqual(LangHop.plantLine(1), "1 plant in your garden")
        XCTAssertEqual(LangHop.plantLine(3), "3 plants in your garden")
        XCTAssertEqual(LangHop.metCount(ctx), 0)
    }

    func testPoolPutsTodaysWordsFirst() throws {
        let ctx = try context()
        XCTAssertEqual(LangHop.relevantToday(ctx), ["w:sun", "w:sunhat"])
        let pool = LangHop.pool(ctx)
        XCTAssertEqual(pool.count, 27)
        XCTAssertEqual(Set(pool).count, 27)
        XCTAssertEqual(Array(pool.prefix(14)),
                       ["w:sun", "w:sunhat", "w:moon", "w:cloud", "w:rain", "w:star", "w:fog",
                        "w:scarf", "w:coat", "w:boots", "w:gloves", "w:shoes", "a:golden", "w:c1"])
        XCTAssertEqual(Array(pool.suffix(2)), ["a:panda-red", "a:koala-nsw"])

        // Rain: the leaf umbrella is not a word in this language, so only the weather word leads.
        let rainy = try context(mood: "rainy", animals: ["koala-nsw"])
        XCTAssertEqual(LangHop.relevantToday(rainy), ["w:rain"])
        XCTAssertEqual(Array(LangHop.pool(rainy).prefix(8)),
                       ["w:rain", "w:moon", "w:cloud", "w:sun", "w:star", "w:fog", "a:koala-nsw", "w:c1"])

        XCTAssertEqual(LangHop.outfitWord(mood: "sunny"), "sunhat")
        XCTAssertEqual(LangHop.outfitWord(mood: "stormy"), "leafumbrella")
        XCTAssertEqual(LangHop.outfitWord(mood: "cold"), "scarf")
        XCTAssertEqual(LangHop.outfitWord(mood: "clearNight"), "nightcap")
        XCTAssertNil(LangHop.outfitWord(mood: "cloudy"))
        XCTAssertNil(LangHop.outfitWord(mood: "nonsense"))
        XCTAssertEqual(LangHop.restingCell(mood: "sunny"), 6)
        XCTAssertEqual(LangHop.restingCell(mood: "windy"), 0)
    }

    // MARK: What one hop holds

    func testEmptyRecordMeetsThreeNewWordsThenAsksAboutThem() throws {
        let ctx = try context()
        let made = LangHop.rounds(ctx)
        XCTAssertEqual(made.session.keys, ["w:sun", "w:sunhat", "w:moon"])
        XCTAssertEqual(made.session.newKeys, ["w:sun", "w:sunhat", "w:moon"])
        XCTAssertEqual(made.session.dueKeys, [])
        XCTAssertEqual(made.session.mode, .learn)

        XCTAssertEqual(kinds(made.steps), [.meet, .meet, .meet, .choice, .choice, .choice])
        XCTAssertEqual(keys(made.steps), ["w:sun", "w:sunhat", "w:moon", "w:sun", "w:sunhat", "w:moon"])
        XCTAssertFalse(made.steps.contains { $0.production })
        for step in made.steps.suffix(3) {
            let round = try XCTUnwrap(step.round as? LangChoiceRound)
            // No voice for this language: nothing is asked by ear.
            XCTAssertEqual(round.prompt, .picture)
            XCTAssertEqual(round.answers, .text)
            XCTAssertEqual(round.options.count, 2)
            XCTAssertTrue(round.options.contains(step.key))
        }
        // Planning a hop saves nothing.
        XCTAssertNil(defaults.data(forKey: "langProgress.v1.zz"))
    }

    func testWithAVoiceWordsAreHeardAndBoxesChooseTheRound() throws {
        let voice = AVSpeechSynthesisVoice.speechVoices().first
        try XCTSkipIf(voice == nil, "this machine has no system voice to stand in for the language's voice")
        let ctx = try context(voice: voice)
        XCTAssertTrue(ctx.hasVoice)

        let fresh = LangHop.rounds(ctx)
        for step in fresh.steps.suffix(3) {
            let round = try XCTUnwrap(step.round as? LangChoiceRound)
            XCTAssertEqual(round.prompt, .hear)
            XCTAssertEqual(round.answers, .picture)
        }

        store.place("zz", "w:n2", box: 1)
        store.place("zz", "w:c1", box: 3)
        store.place("zz", "w:c2", box: 5)
        let session = LangHop.Session(keys: ["w:n2", "w:c1", "w:c2"], newKeys: [], dueKeys: [], mode: .review)
        let steps = LangHop.plan(ctx, session)
        XCTAssertEqual(kinds(steps), [.choice, .choice, .choice])
        let low = try XCTUnwrap(steps[0].round as? LangChoiceRound)
        XCTAssertEqual(low.prompt, .hear)
        XCTAssertEqual(low.answers, .picture)
        let middle = try XCTUnwrap(steps[1].round as? LangChoiceRound)
        XCTAssertEqual(middle.prompt, .picture)
        XCTAssertEqual(middle.answers, .text)
        XCTAssertEqual(middle.skill, .r)
        let high = try XCTUnwrap(steps[2].round as? LangChoiceRound)
        XCTAssertEqual(high.prompt, .hear)
        XCTAssertEqual(high.answers, .text)
        XCTAssertEqual(high.options.count, 4)
    }

    func testTwentyReadyWordsLeaveNoRoomForNewOnes() throws {
        let ctx = try context()
        let pool = LangHop.pool(ctx)
        for key in pool.prefix(20) { store.place("zz", key, box: 2) }
        clock.now = date(2026, 12, 26, 10, 0)

        let made = LangHop.rounds(ctx)
        XCTAssertEqual(made.session.keys.count, 8)
        XCTAssertEqual(Set(made.session.keys), Set(pool.prefix(8)))
        XCTAssertEqual(made.session.newKeys, [])
        XCTAssertEqual(made.session.dueKeys.count, 8)
        XCTAssertEqual(made.session.mode, .review)
        XCTAssertEqual(kinds(made.steps), Array(repeating: LangHop.StepKind.choice, count: 8))
        XCTAssertEqual(Set(keys(made.steps)).count, 8)
        XCTAssertEqual(LangHop.metCount(ctx), 20)
    }

    func testAfterTheDaysNewWordsAHopIsReviewThenExtraPractice() throws {
        let ctx = try context()
        let six = Array(LangHop.pool(ctx).prefix(6))
        for key in six { store.record("zz", key, skill: .l, result: .seen) }
        XCTAssertEqual(store.newLeftToday("zz"), 0)

        // The day's six new words are used: review only.
        var made = LangHop.rounds(ctx)
        XCTAssertEqual(made.session.keys.count, 6)
        XCTAssertEqual(made.session.newKeys, [])
        XCTAssertEqual(made.session.dueKeys.count, 6)
        XCTAssertEqual(made.session.mode, .review)
        XCTAssertFalse(kinds(made.steps).contains(.meet))

        // All six answered right: nothing is ready until tomorrow and nothing new is allowed.
        for key in six { store.record("zz", key, skill: .l, result: .right) }
        made = LangHop.rounds(ctx)
        XCTAssertEqual(made.session.keys, ["w:sun", "w:sunhat", "w:moon", "w:cloud", "w:rain", "w:star"])
        XCTAssertEqual(made.session.newKeys, [])
        XCTAssertEqual(made.session.dueKeys, [])
        XCTAssertEqual(made.session.mode, .extra)
        XCTAssertEqual(kinds(made.steps), Array(repeating: LangHop.StepKind.choice, count: 6))

        // Extra practice never moves a word up a second time in one day.
        for key in six { store.record("zz", key, skill: .l, result: .right) }
        XCTAssertEqual(six.map { store.item("zz", $0).b }, [2, 2, 2, 2, 2, 2])

        // Tomorrow the six are ready, and there is room for two new words.
        clock.now = date(2026, 12, 25, 10, 0)
        made = LangHop.rounds(ctx)
        XCTAssertEqual(made.session.keys.count, 8)
        XCTAssertEqual(made.session.newKeys.count, 2)
        XCTAssertEqual(made.session.dueKeys.count, 6)
        XCTAssertEqual(made.session.mode, .learn)
        XCTAssertEqual(Array(kinds(made.steps).prefix(2)), [.meet, .meet])
    }

    // MARK: Rounds from other features, and the fallbacks

    func testFallbacksWhenNoOtherFeatureIsThereAndNoVoice() throws {
        let ctx = try context()
        store.place("zz", "w:c1", box: 3)
        store.place("zz", "w:c2", box: 5)
        store.place("zz", "w:c3", box: 5)
        store.place("zz", "w:n1", box: 2)
        let session = LangHop.Session(keys: ["w:c1", "w:c2", "w:c3", "w:n1"], newKeys: [], dueKeys: [], mode: .review)

        // Nothing registered: the registry is asked and gives nothing.
        let steps = LangHop.plan(ctx, session)
        XCTAssertEqual(keys(steps), ["w:c1", "w:c2", "w:c3", "w:n1"])
        XCTAssertEqual(kinds(steps), [.choice, .choice, .choice, .choice])
        for step in steps {
            let round = try XCTUnwrap(step.round as? LangChoiceRound)
            XCTAssertNotEqual(round.prompt, .hear)
            XCTAssertNotEqual(round.answers, .sound)
        }

        // "Say it" is never borrowed while speaking is off (no speaking helper here).
        XCTAssertFalse(LangHop.speakingOn(ctx))
        XCTAssertEqual(kinds(LangHop.plan(ctx, session, borrow: lender(["sayit"]))), [.choice, .choice, .choice, .choice])

        // A word with no picture and no voice cannot be a choice: it is shown again instead.
        store.place("zz", "w:coat", box: 2)
        let coat = LangHop.plan(ctx, LangHop.Session(keys: ["w:coat"], newKeys: [], dueKeys: [], mode: .review))
        XCTAssertEqual(kinds(coat), [.meet])
    }

    func testNoTwoMakingRoundsComeTogether() throws {
        let ctx = try context()
        store.place("zz", "w:c1", box: 3)
        store.place("zz", "w:c2", box: 5)
        store.place("zz", "w:c3", box: 5)
        store.place("zz", "w:n1", box: 2)
        let session = LangHop.Session(keys: ["w:c1", "w:c2", "w:c3", "w:n1"], newKeys: [], dueKeys: [], mode: .review)

        // Only "Build a sentence" lends: three in a row are broken up, and the last is asked the plain way.
        var steps = LangHop.plan(ctx, session, borrow: lender(["build"]))
        XCTAssertEqual(keys(steps), ["w:c1", "w:n1", "w:c2", "w:c3"])
        XCTAssertEqual(kinds(steps), [.build, .choice, .build, .choice])
        XCTAssertEqual(steps.map { $0.production }, [true, false, true, false])
        XCTAssertFalse(hasNeighbouringMakingRounds(steps))

        // Every feature lends and speaking is off: box 3 gets the gap, box 4-5 the building.
        steps = LangHop.plan(ctx, session, borrow: lender(["gap", "build", "sayit"]))
        XCTAssertEqual(keys(steps), ["w:c1", "w:c2", "w:n1", "w:c3"])
        XCTAssertEqual(kinds(steps), [.gap, .build, .choice, .build])
        XCTAssertFalse(hasNeighbouringMakingRounds(steps))

        // Nothing but making rounds on offer: every second one is asked the plain way.
        let high = LangHop.Session(keys: ["w:c2", "w:c3"], newKeys: [], dueKeys: [], mode: .review)
        steps = LangHop.plan(ctx, high, borrow: lender(["build"]))
        XCTAssertEqual(kinds(steps), [.build, .choice])

        // Through the registry: a registered feature that can make a round is used.
        ctx.features = [LangFeature(id: "gap", title: "Gap", icon: "wx:sun", order: 8,
                                    makeView: { _ in AnyView(EmptyView()) },
                                    makeRound: { _, key in FakeRound(key: key) })]
        steps = LangHop.plan(ctx, session)
        XCTAssertEqual(kinds(steps), [.gap, .choice, .choice, .choice])
        XCTAssertEqual(steps[0].round.key, "w:c1")
    }
}
