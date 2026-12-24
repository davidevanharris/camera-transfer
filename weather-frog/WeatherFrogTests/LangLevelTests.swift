import XCTest
import SwiftUI
import AVFoundation
@testable import WeatherFrog

/// Language Animals: "How much do you know?" (LangLevel.swift). What a level changes, the level game's
/// rules, what it finds and what is kept are plain logic, tested here with their own UserDefaults suite,
/// a clock the test controls and a small made-up language. Nothing here touches the app's real saved
/// data or a voice.
final class LangLevelTests: XCTestCase {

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
        suiteName = "LangLevelTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 24
        parts.hour = 10
        clock = Clock(calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0))
        let clock = self.clock!
        store = LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    // MARK: A made-up language

    /// 23 words in four groups, three animals, and the "wears" pattern. One word (coat) has no picture.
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
        { "id": "wears", "t": "{animal} lleva {clothes}.", "en": "{animal} wears {clothes}." },
        { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" }
      ]
    }
    """

    /// No voice for the language, as on a device without one (and always for Belize Kriol).
    private func context(_ json: String? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data((json ?? language).utf8)))
        let ctx = LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store,
                                  weather: LangWeatherNow(mood: "sunny", isDay: true, tempC: 20), animalsToday: ["golden"],
                                  animalOrder: ["golden", "panda-red", "koala-nsw"], voiceLookup: { _ in nil })
        ctx.features = []
        return ctx
    }

    private func answer(_ tier: Int, _ right: Bool, group: String = "", kind: LangCheckKind = .hear, key: String = "w:x") -> LangCheckAnswer {
        LangCheckAnswer(key: key, group: group, kind: kind, tier: tier, right: right)
    }

    /// Plays the game's rules with these answers (true is right), from what the child chose.
    private func play(_ said: LangLevel, _ rights: [Bool]) -> LangCheckState {
        var state = LangCheckState(said: said)
        for (index, right) in rights.enumerated() {
            state.step(key: "w:\(index)", group: "", kind: .hear, right: right)
        }
        return state
    }

    // MARK: What a level changes

    func testLevelPlanValues() {
        let starting = levelPlan(.starting)
        XCTAssertEqual(starting.level, .starting)
        XCTAssertEqual(starting.startTier, 1)
        XCTAssertFalse(starting.placement)
        XCTAssertEqual(starting.sampleSize, 0)
        XCTAssertEqual(starting.maxNew, 3)
        XCTAssertNil(starting.newPerDay)
        XCTAssertEqual(starting.readFrom, 2)
        XCTAssertEqual(starting.english, "tap")
        XCTAssertEqual(starting.soundGuide, "always")

        let some = levelPlan(.someWords)
        XCTAssertEqual(some.startTier, 2)
        XCTAssertTrue(some.placement)
        XCTAssertEqual(some.sampleSize, 10)
        XCTAssertFalse(some.perGroup)
        XCTAssertEqual(some.maxNew, 3)
        XCTAssertNil(some.newPerDay)
        XCTAssertEqual(some.readFrom, 1)
        XCTAssertEqual(some.soundGuide, "setting")

        let lots = levelPlan(.aLot)
        XCTAssertEqual(lots.startTier, 3)
        XCTAssertEqual(lots.sampleSize, 16)
        XCTAssertTrue(lots.perGroup)
        XCTAssertEqual(lots.newPerDay, 9)
        XCTAssertEqual(lots.readFrom, 0)
        XCTAssertEqual(lots.buildFrom, 0)
        XCTAssertEqual(lots.spellFrom, 0)
        XCTAssertEqual(lots.english, "tap")

        // Before the card: the plan for "just starting", with no level.
        let none = levelPlan(nil)
        XCTAssertNil(none.level)
        XCTAssertEqual(none.readFrom, 2)
        XCTAssertEqual(none.maxNew, 3)
    }

    func testWhichRoundsALevelAllows() {
        let starting = levelPlan(.starting)
        XCTAssertTrue(starting.allows("picture", wordLevel: 0))
        XCTAssertTrue(starting.allows("listen", wordLevel: 0))
        XCTAssertFalse(starting.allows("read", wordLevel: 1))
        XCTAssertTrue(starting.allows("read", wordLevel: 2))
        XCTAssertFalse(starting.allows("spell", wordLevel: 1))
        XCTAssertFalse(levelPlan(.someWords).allows("read", wordLevel: 0))
        XCTAssertTrue(levelPlan(.someWords).allows("read", wordLevel: 1))
        XCTAssertFalse(levelPlan(.someWords).allows("build", wordLevel: 1))
        XCTAssertTrue(levelPlan(.aLot).allows("read", wordLevel: 0))
        XCTAssertTrue(levelPlan(.aLot).allows("build", wordLevel: 0))
        XCTAssertTrue(levelPlan(.aLot).allows("spell", wordLevel: 0))
    }

    func testSavedValuesAndPlants() {
        XCTAssertEqual(LangLevel.starting.rawValue, "new")
        XCTAssertEqual(LangLevel.someWords.rawValue, "some")
        XCTAssertEqual(LangLevel.aLot.rawValue, "lots")
        XCTAssertEqual(LangLevel.allCases.map { $0.plantLevel }, [1, 2, 4])
    }

    func testTheHopAsksTheLevel() {
        // Before the card nothing changes: no early reading, and every borrowed round is allowed.
        XCTAssertFalse(LangLevelRules.earlyReading(store, "zz", box: 2))
        XCTAssertTrue(LangLevelRules.lendAllowed(store, "zz", feature: "build", box: 1))
        XCTAssertEqual(LangLevelRules.maxNew(store, "zz"), 3)

        store.setLearnerLevel(.starting, for: "zz")
        XCTAssertFalse(LangLevelRules.earlyReading(store, "zz", box: 1))
        XCTAssertTrue(LangLevelRules.earlyReading(store, "zz", box: 2))
        XCTAssertFalse(LangLevelRules.lendAllowed(store, "zz", feature: "gap", box: 1))
        XCTAssertTrue(LangLevelRules.lendAllowed(store, "zz", feature: "sayit", box: 1))

        store.setLearnerLevel(.someWords, for: "zz")
        XCTAssertTrue(LangLevelRules.earlyReading(store, "zz", box: 1))
        XCTAssertFalse(LangLevelRules.lendAllowed(store, "zz", feature: "build", box: 1))

        store.setLearnerLevel(.aLot, for: "zz")
        XCTAssertTrue(LangLevelRules.lendAllowed(store, "zz", feature: "build", box: 1))
        XCTAssertTrue(LangLevelRules.lendAllowed(store, "zz", feature: "spell", box: 1))
    }

    // MARK: The wording

    func testWording() {
        XCTAssertEqual(LangLevelWords.title(code: "es", name: "Spanish"), "How much Spanish do you know?")
        XCTAssertEqual(LangLevelWords.title(code: "en", name: "English"), "How much can you read and spell?")
        XCTAssertEqual(LangLevel.allCases.map { LangLevelWords.choice($0, code: "es") },
                       ["I'm just starting", "I know some words", "I know a lot"])
        XCTAssertEqual(LangLevel.allCases.map { LangLevelWords.choice($0, code: "en") },
                       ["I'm learning my letters", "I can read some words", "I can read a lot"])
        XCTAssertEqual(LangLevelWords.help, "Ask a grown-up if you are not sure")
        XCTAssertEqual(LangLevelWords.game, "Let's see which words the animals already know with you")
        XCTAssertEqual(LangLevelWords.idk, "I don't know")
        XCTAssertEqual(LangLevelWords.result(.starting), "Great! We'll start with some new words.")
        XCTAssertEqual(LangLevelWords.result(.aLot), "You know lots already! Let's go further.")
        // The child is never told it is a test, and never sees a score.
        let shown = [LangLevelWords.game, LangLevelWords.help, LangLevelWords.idk, LangLevelWords.next, LangLevelWords.go]
            + LangLevel.allCases.map { LangLevelWords.result($0) }
        for line in shown {
            XCTAssertFalse(line.lowercased().contains("test"), line)
            XCTAssertFalse(line.lowercased().contains("score"), line)
            XCTAssertFalse(line.lowercased().contains("wrong"), line)
        }
    }

    // MARK: What is kept

    func testSettingsRoundTrip() throws {
        store.setLearnerLevel(.someWords, for: "zz", said: .aLot)
        XCTAssertEqual(store.learnerLevel("zz"), .someWords)
        XCTAssertEqual(store.saidLevel("zz"), .aLot)

        // The saved JSON has the same shape as the web app's.
        let data = try XCTUnwrap(defaults.data(forKey: LangProgressStore.settingsKey))
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(saved["level"] as? [String: String], ["zz": "some"])
        XCTAssertEqual(saved["said"] as? [String: String], ["zz": "lots"])

        // A new store on the same saved data reads it back.
        let clock = self.clock!
        let again = LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
        XCTAssertEqual(again.learnerLevel("zz"), .someWords)
        XCTAssertEqual(again.saidLevel("zz"), .aLot)
    }

    func testOldSettingsWithoutALevelStillDecode() {
        let old = LangSettings.decode(Data(#"{"lang":"es","mic":false,"slow":true,"peek":"tap","newPerDay":3,"placed":{"es":true}}"#.utf8))
        XCTAssertNil(old.level)
        XCTAssertNil(old.said)
        XCTAssertEqual(old.lang, "es")
        XCTAssertEqual(old.newPerDay, 3)
        XCTAssertEqual(old.placed["es"], true)

        // A damaged entry is dropped; the rest is kept.
        let odd = LangSettings.decode(Data(#"{"level":{"es":"some","fr":7},"said":"lots"}"#.utf8))
        XCTAssertEqual(odd.level?["es"], "some")
        XCTAssertNil(odd.level?["fr"])
        XCTAssertNil(odd.said)

        // A value that is not a level counts as no level.
        store.settings.level = ["zz": "expert"]
        XCTAssertNil(store.learnerLevel("zz"))
        XCTAssertTrue(store.needsLevelCard("zz"))
    }

    func testTheCardIsAskedOnceForEachLanguage() {
        XCTAssertTrue(store.needsLevelCard("zz"))
        XCTAssertTrue(store.needsLevelCard("es"))
        XCTAssertFalse(store.needsLevelCard(""))

        store.setLearnerLevel(.starting, for: "zz", said: .starting, raise: false)
        XCTAssertFalse(store.needsLevelCard("zz"))
        XCTAssertTrue(store.needsLevelCard("es"), "another language still asks")

        // Still answered for a new store on the same saved data.
        let clock = self.clock!
        let again = LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
        XCTAssertFalse(again.needsLevelCard("zz"))

        // Resetting the language asks again.
        store.reset("zz")
        XCTAssertTrue(store.needsLevelCard("zz"))
        XCTAssertNil(store.saidLevel("zz"))
    }

    func testChangingTheLevelNeverTouchesProgressAndOnlyRaisesNewWordsADay() {
        store.place("zz", "w:c1", box: 3)
        let before = store.item("zz", "w:c1")
        XCTAssertEqual(store.settings.newPerDay, 6)

        store.setLearnerLevel(.aLot, for: "zz", said: .aLot, raise: false)
        XCTAssertEqual(store.settings.newPerDay, 6, "the choice on the card alone raises nothing")
        store.setLearnerLevel(.aLot, for: "zz")
        XCTAssertEqual(store.settings.newPerDay, 9)
        store.setLearnerLevel(.starting, for: "zz")
        XCTAssertEqual(store.settings.newPerDay, 9, "never lowered")
        XCTAssertEqual(store.learnerLevel("zz"), .starting)
        XCTAssertEqual(store.saidLevel("zz"), .aLot, "what was chosen is kept")
        XCTAssertEqual(store.item("zz", "w:c1"), before)
    }

    // MARK: The game's rules

    func testTwoRightMoveUpAndTwoMissesMoveDown() {
        var state = LangCheckState(said: .starting)
        XCTAssertEqual(state.tier, 1)
        state.step(key: "w:a", group: "", kind: .hear, right: true)
        XCTAssertEqual(state.tier, 1)
        state.step(key: "w:b", group: "", kind: .hear, right: true)
        XCTAssertEqual(state.tier, 2)
        state.step(key: "w:c", group: "", kind: .read, right: false)
        XCTAssertEqual(state.tier, 2)
        state.step(key: "w:d", group: "", kind: .read, right: false)
        XCTAssertEqual(state.tier, 1)
        XCTAssertEqual(state.answers.map { $0.tier }, [1, 1, 2, 2])
        XCTAssertFalse(state.done)

        XCTAssertEqual(LangCheckState(said: .someWords).tier, 2)
        XCTAssertEqual(LangCheckState(said: .aLot).tier, 3)
        // A right answer between two misses starts the count again.
        XCTAssertEqual(play(.someWords, [false, true, false]).tier, 2)
    }

    func testAllRightEndsAtTheTopOnceItIsStable() {
        let state = play(.starting, Array(repeating: true, count: 10))
        XCTAssertTrue(state.done)
        XCTAssertEqual(state.why, "stable")
        XCTAssertEqual(state.n, 7, "two up, two up, then three at the top")
        XCTAssertEqual(state.tier, 3)
        XCTAssertEqual(state.answers.count, 7, "answers after the end are not kept")

        let found = LangLevelCheck.assess(state.answers)
        XCTAssertEqual(found.level, .aLot)
        XCTAssertEqual(found.tier, 3)
    }

    func testAllWrongEndsKindlyAtTheBottom() {
        // "Just starting": the four opening rounds are always asked, then it ends.
        let starting = play(.starting, Array(repeating: false, count: 10))
        XCTAssertTrue(starting.done)
        XCTAssertEqual(starting.why, "floor")
        XCTAssertEqual(starting.n, 4)
        XCTAssertEqual(LangLevelCheck.assess(starting.answers).level, .starting)
        XCTAssertEqual(LangLevelCheck.assess(starting.answers).tier, 1)

        // "A lot": down, down, then two misses at the bottom.
        let lots = play(.aLot, Array(repeating: false, count: 10))
        XCTAssertEqual(lots.why, "floor")
        XCTAssertEqual(lots.n, 6)
        XCTAssertEqual(lots.answers.map { $0.tier }, [3, 3, 2, 2, 1, 1])
        XCTAssertEqual(LangLevelCheck.assess(lots.answers).level, .starting)
    }

    func testRoundCountLimits() {
        // Stops early, but never before 6 rounds, once three answers at one tier brought no move.
        let steady = play(.someWords, [true, false, true, false, true, false, true, false])
        XCTAssertEqual(steady.why, "stable")
        XCTAssertEqual(steady.n, 6)
        XCTAssertEqual(steady.tier, 2)
        XCTAssertFalse(play(.someWords, [true, false, true, false, true]).done)
        XCTAssertEqual(LangLevelCheck.assess(steady.answers).level, .someWords)

        // Never more than 14, however much it moves.
        let pattern = [true, true, false, false]
        let moving = play(.starting, pattern + pattern + pattern + pattern + pattern)
        XCTAssertTrue(moving.done)
        XCTAssertEqual(moving.why, "max")
        XCTAssertEqual(moving.n, 14)
        XCTAssertFalse(play(.starting, pattern + pattern + pattern + [true]).done)
        XCTAssertEqual(LangLevelCheck.minRounds, 6)
        XCTAssertEqual(LangLevelCheck.maxRounds, 14)
    }

    func testIDontKnowIsAMissAndNothingMore() {
        var state = LangCheckState(said: .someWords)
        state.step(key: "w:a", group: "colours", kind: .read, right: false, idk: true)
        XCTAssertEqual(state.tier, 2)
        XCTAssertEqual(state.answers.last?.idk, true)
        XCTAssertEqual(state.answers.last?.right, false)
        state.step(key: "w:b", group: "colours", kind: .read, right: false, idk: true)
        XCTAssertEqual(state.tier, 1)
        XCTAssertFalse(state.done)
        XCTAssertEqual(LangLevelCheck.assess(state.answers).level, .starting)
        XCTAssertEqual(LangLevelCheck.assess(state.answers).knownGroups, [])
    }

    // MARK: What the game finds

    func testAssessMixedAnswers() {
        XCTAssertEqual(LangLevelCheck.assess([]), LangAssessment(level: .starting, tier: 1, knownGroups: [], readsWell: false))

        // Up to tier 2, back down, and five of eight right: "some words", ending at tier 1.
        let mixed = [answer(1, true), answer(1, true), answer(2, true), answer(2, false), answer(2, false),
                     answer(1, true), answer(1, false), answer(1, true)]
        let found = LangLevelCheck.assess(mixed)
        XCTAssertEqual(found.level, .someWords)
        XCTAssertEqual(found.tier, 1)

        // One right in four at tier 1: still starting.
        XCTAssertEqual(LangLevelCheck.assess([answer(1, true), answer(1, false), answer(1, false), answer(1, false)]).level, .starting)

        // Started at the top and stayed there with two right: a lot.
        XCTAssertEqual(LangLevelCheck.assess([answer(3, true), answer(3, false), answer(3, true)]).level, .aLot)
        // At the top with only one right there: some words.
        XCTAssertEqual(LangLevelCheck.assess([answer(2, true), answer(2, true), answer(3, true), answer(3, false)]).level, .someWords)
    }

    func testKnownGroupsAndReading() {
        let answers = [
            answer(2, true, group: "clothes", kind: .read), answer(2, true, group: "clothes", kind: .read),
            answer(2, true, group: "weather", kind: .read), answer(2, false, group: "weather", kind: .read),
            answer(1, true, group: "colours"), answer(1, true, group: "colours"),
            answer(2, true, group: "numbers", kind: .hearSentence),
        ]
        let found = LangLevelCheck.assess(answers)
        XCTAssertEqual(found.knownGroups, ["clothes"], "two right at tier 2 or above, and none missed")
        XCTAssertTrue(found.readsWell, "three of four reading rounds right")

        XCTAssertFalse(LangLevelCheck.assess([answer(1, true), answer(1, true), answer(2, true, kind: .hearSentence)]).readsWell,
                       "listening rounds say nothing about reading")
        XCTAssertFalse(LangLevelCheck.assess([answer(2, true, kind: .read), answer(2, true, kind: .read),
                                              answer(2, false, kind: .read), answer(2, false, kind: .read)]).readsWell)
    }

    func testFinishingPlacesKnownGroupsAndNeverLowersABox() throws {
        let ctx = try context()
        store.place("zz", "w:c1", box: 4)
        let high = store.item("zz", "w:c1").b
        XCTAssertGreaterThan(high, 2)

        let answers = [answer(2, true, group: "colours", kind: .read, key: "w:c3"),
                       answer(2, true, group: "colours", kind: .read, key: "w:c4"),
                       answer(3, true, group: "weather", kind: .gap, key: "w:sun"),
                       answer(3, false, group: "weather", kind: .gap, key: "w:rain")]
        let result = store.finishLevelCheck(ctx, said: .aLot, answers: answers)

        XCTAssertEqual(result.level, .someWords)
        XCTAssertEqual(result.said, .aLot)
        XCTAssertEqual(result.knownGroups, ["colours"])
        XCTAssertEqual(result.knownNames, ["Colours"])
        XCTAssertEqual(result.rounds, 4)
        XCTAssertFalse(result.listening, "no voice: listening could not be checked")
        XCTAssertEqual(result.day, store.today)

        // The rest of the known group is in box 2; a higher box stays; other groups are untouched.
        XCTAssertEqual(store.item("zz", "w:c1").b, high)
        for id in ["c2", "c3", "c4", "c5", "c6"] {
            XCTAssertEqual(store.item("zz", "w:\(id)").b, 2, id)
        }
        XCTAssertEqual(store.item("zz", "w:moon").b, 0)
        XCTAssertEqual(store.item("zz", "w:n1").b, 0)

        // The measured level is kept beside what the child chose, with the plain result.
        XCTAssertEqual(store.learnerLevel("zz"), .someWords)
        XCTAssertEqual(store.saidLevel("zz"), .aLot)
        XCTAssertEqual(store.levelCheckResult("zz"), result)
        XCTAssertEqual(store.settings.placed["zz"], true)
        XCTAssertEqual(store.settings.newPerDay, 6, "\"some words\" raises nothing")

        // Playing again with every answer missed changes the level and lowers no box.
        let again = store.finishLevelCheck(ctx, said: .starting, answers: [answer(1, false), answer(1, false),
                                                                           answer(1, false), answer(1, false)])
        XCTAssertEqual(again.level, .starting)
        XCTAssertEqual(store.learnerLevel("zz"), .starting)
        XCTAssertEqual(store.saidLevel("zz"), .starting)
        XCTAssertEqual(store.item("zz", "w:c1").b, high)
        XCTAssertEqual(store.item("zz", "w:c2").b, 2)

        // What the grown-up reads.
        let lines = LangLevelGrownUpRow.lines(code: "zz", languageName: "Test", level: .someWords, said: .aLot, result: result)
        XCTAssertTrue(lines.contains("Your child chose: “I know a lot”."))
        XCTAssertTrue(lines.contains("The level game found: “I know some words”."))
        XCTAssertTrue(lines.contains("Word groups that seem known: Colours."))
        XCTAssertTrue(lines.contains("Listening could not be checked: this device has no Test voice."))
        XCTAssertEqual(lines.last, "This is a rough guide from a few questions, not a test result.")

        // Resetting the language forgets the result too.
        store.reset("zz")
        XCTAssertNil(store.levelCheckResult("zz"))
        XCTAssertNil(store.learnerLevel("zz"))
    }

    // MARK: Choosing what to ask

    func testKindsOfRoundByTierAndVoice() {
        XCTAssertEqual(LangLevelCheck.kinds(tier: 1, voice: true, code: "es"), [.hear])
        XCTAssertEqual(LangLevelCheck.kinds(tier: 1, voice: false, code: "es"), [.text])
        XCTAssertEqual(LangLevelCheck.kinds(tier: 2, voice: true, code: "es"), [.read, .hearSentence])
        XCTAssertEqual(LangLevelCheck.kinds(tier: 2, voice: false, code: "bzj"), [.read, .readSentence])
        XCTAssertEqual(LangLevelCheck.kinds(tier: 3, voice: true, code: "es"), [.gap, .build])
        XCTAssertEqual(LangLevelCheck.kinds(tier: 3, voice: true, code: "en"), [.spell, .gap, .build])
    }

    func testWithoutAVoiceOnlyPicturesAndText() throws {
        let ctx = try context()
        XCTAssertFalse(ctx.hasVoice)
        let sampler = LangCheckSampler(ctx, said: .starting, seed: 7)
        XCTAssertFalse(sampler.voice)

        var seen = Set<String>()
        var groups: [String] = []
        for n in 0..<LangLevelCheck.maxRounds {
            let tier = n < 5 ? 1 : (n < 9 ? 2 : 3)
            let round = try XCTUnwrap(sampler.next(tier: tier, n: n), "round \(n)")
            XCTAssertEqual(round.say, "", "nothing is heard without a voice (round \(n))")
            XCTAssertNotEqual(round.kind, .hear)
            XCTAssertNotEqual(round.kind, .hearSentence)
            XCTAssertFalse(seen.contains(round.key), "\(round.key) was asked twice")
            seen.insert(round.key)
            groups.append(round.group)
            if round.isTiles {
                XCTAssertEqual(round.shown.sorted(), Array(round.tiles.indices))
                XCTAssertNotEqual(round.shown, Array(round.tiles.indices), "the tiles never start in the right order")
            } else {
                XCTAssertTrue(round.choices.contains { $0.id == round.answer })
                XCTAssertEqual(Set(round.choices.map { $0.id }).count, round.choices.count)
            }
            if n < 4 {
                // The four easiest: the word, and two pictures to choose from.
                XCTAssertEqual(round.kind, .text)
                XCTAssertEqual(round.word, round.key)
                XCTAssertEqual(round.choices.count, 2)
                XCTAssertTrue(round.choices.allSatisfy { $0.picture })
            } else if n == 4 {
                XCTAssertEqual(round.choices.count, 3)
            }
        }
        XCTAssertNotEqual(groups[0], groups[1], "neighbouring rounds come from different groups")
        XCTAssertGreaterThanOrEqual(Set(groups).count, 3, "the rounds sample across the word groups")
    }

    func testAChildWhoKnowsSomeWordsGetsThreeChoicesFromTheStart() throws {
        let sampler = LangCheckSampler(try context(), said: .someWords, seed: 3)
        let round = try XCTUnwrap(sampler.next(tier: 1, n: 0))
        XCTAssertEqual(round.choices.count, 3)
        let reading = try XCTUnwrap(sampler.next(tier: 2, n: 1))
        XCTAssertEqual(reading.kind, .read)
        XCTAssertEqual(reading.word, reading.key)
    }

    func testWordsThatMustNotStandTogetherAreNeverChoicesTogether() throws {
        // "avoid" (Spanish "nada" and "de nada"): the same rule as the web app.
        let json = language.replacingOccurrences(of: "\"en\": \"red\",", with: "\"en\": \"red\", \"avoid\": [\"c2\"],")
        XCTAssertNotEqual(json, language)
        for seed in UInt64(1)...40 {
            let sampler = LangCheckSampler(try context(json), said: .someWords, seed: seed)
            for n in 0..<8 {
                guard let round = sampler.next(tier: 2, n: n) else { break }
                let ids = Set(round.choices.map { $0.id })
                XCTAssertFalse(ids.contains("w:c1") && ids.contains("w:c2"), "seed \(seed) round \(n)")
            }
        }
    }

    func testSentencesForTheHarderRounds() throws {
        let ctx = try context()
        let sentence = try XCTUnwrap(LangCheckSampler.sentence(ctx, phrase: "wears", animal: "golden", wordKey: "w:sunhat"))
        XCTAssertEqual(sentence.t, "La rana dorada lleva un sombrero.")
        XCTAssertEqual(sentence.en, "The golden frog wears a sun hat.")
        XCTAssertEqual(sentence.gap, "La rana dorada lleva ___.")
        XCTAssertEqual(sentence.chunks, ["La rana dorada", "lleva", "un sombrero."])
        XCTAssertEqual(sentence.formT, "un sombrero")
        XCTAssertNil(LangCheckSampler.sentence(ctx, phrase: "does", animal: "golden", wordKey: "w:sunhat"), "no such pattern")
        XCTAssertNil(LangCheckSampler.sentence(ctx, phrase: "wears", animal: "nobody", wordKey: "w:sunhat"))

        // Tier 3: pick the missing word, then build a three-tile sentence.
        let sampler = LangCheckSampler(ctx, said: .aLot, seed: 11)
        let gap = try XCTUnwrap(sampler.next(tier: 3, n: 0))
        XCTAssertEqual(gap.kind, .gap)
        XCTAssertEqual(gap.group, "clothes")
        XCTAssertTrue(gap.text.contains("___"))
        XCTAssertEqual(gap.choices.count, 3)
        XCTAssertTrue(gap.choices.allSatisfy { !$0.picture && !$0.text.isEmpty })
        XCTAssertEqual(gap.choices.first { $0.id == gap.answer }?.text, ctx.get(gap.key)?.t)

        let build = try XCTUnwrap(sampler.next(tier: 3, n: 1))
        XCTAssertEqual(build.kind, .build)
        XCTAssertTrue(build.isTiles)
        XCTAssertEqual(build.tiles.count, 3)
        XCTAssertEqual(build.say, "", "no voice: the meaning is shown instead")
        XCTAssertFalse(build.english.isEmpty)
        XCTAssertNotEqual(build.key, gap.key)
    }

    func testSpellingHelpers() {
        XCTAssertEqual(LangCheckSampler.bareEnglish("the sun"), "sun")
        XCTAssertEqual(LangCheckSampler.bareEnglish("A Hat "), "hat")
        XCTAssertEqual(LangCheckSampler.bareEnglish("ant"), "ant")
        XCTAssertEqual(LangCheckSampler.iconAnimal("animal:golden:6"), "golden")
        XCTAssertNil(LangCheckSampler.iconAnimal("wx:sun"))
    }
}
