import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 5: Build a Sentence. Which sentence, which picture, which tiles and
/// how taps are judged is plain logic, so it is tested here with its own UserDefaults suite, a clock the
/// test controls, a small made-up language and its own list of how each animal travels. Nothing here
/// touches the app's real saved data, the microphone or a voice.
final class LangBuildTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!
    private var rng = LangRandom(seed: 7)

    /// How the animals in the made-up language travel (as in animals.json).
    private let moves = ["golden": "walk", "glass-manduriacu": "hop", "panda-red": "walk", "koala-nsw": "climb"]

    override func setUp() {
        super.setUp()
        suiteName = "LangBuildTests-" + UUID().uuidString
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
        rng = LangRandom(seed: 7)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    // MARK: Two made-up languages

    /// The woolly hat and "sleeps" are pictured with animals this language does not name; the coat has no picture.
    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" },
        "glass-manduriacu": { "t": "la rana de cristal", "en": "the glass frog", "kind": "rana" },
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" }
      },
      "groups": [ { "id": "clothes", "en": "Clothes" }, { "id": "actions", "en": "Actions" }, { "id": "colours", "en": "Colours" } ],
      "words": [
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "say": "un som-BRE-ro", "icon": "animal:golden:6" },
        { "id": "leafumbrella", "group": "clothes", "t": "un paraguas de hoja", "en": "a leaf umbrella", "icon": "animal:glass-manduriacu:7" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:panda-red:8" },
        { "id": "winterhat", "group": "clothes", "t": "un gorro", "en": "a woolly hat", "icon": "animal:panda-giant:8" },
        { "id": "coat", "group": "clothes", "t": "un abrigo", "en": "a coat" },
        { "id": "walks", "group": "actions", "t": "camina", "en": "walks", "icon": "animal:panda-giant:1" },
        { "id": "hops", "group": "actions", "t": "salta", "en": "hops", "icon": "animal:glass-manduriacu:1" },
        { "id": "eats", "group": "actions", "t": "come", "en": "eats", "icon": "animal:panda-red:3" },
        { "id": "sleeps", "group": "actions", "t": "duerme", "en": "sleeps", "icon": "animal:koala-nsw:5" },
        { "id": "red", "group": "colours", "t": "rojo", "en": "red", "icon": "swatch:#ff0000" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [
        { "id": "wears", "t": "{animal} lleva {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "en": "{animal} {action}." },
        { "id": "here", "t": "{animal} está aquí.", "en": "{animal} is here." },
        { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." },
        { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" }
      ]
    }
    """

    /// The panda has no "g", so the file does not say which form of an action word it takes.
    private let hebrew = """
    {
      "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL"] },
      "animals": {
        "golden": { "t": "הצפרדע", "tr": "ha-tsfardea", "en": "the frog", "g": "f" },
        "koala-nsw": { "t": "הקואלה", "tr": "ha-koala", "en": "the koala", "g": "m" },
        "panda-red": { "t": "הפנדה", "tr": "ha-panda", "en": "the panda" }
      },
      "groups": [ { "id": "clothes", "en": "Clothes" }, { "id": "actions", "en": "Actions" } ],
      "words": [
        { "id": "scarf", "group": "clothes", "t": "צעיף", "tr": "tsaif", "en": "a scarf", "say": "tsa-IF", "icon": "animal:panda-red:8" },
        { "id": "walks", "group": "actions", "t": "הולך", "tr": "holekh", "en": "walks", "say": "ho-LEKH",
          "tf": "הולכת", "trf": "holekhet", "sayf": "ho-LE-khet", "icon": "animal:panda-giant:1" },
        { "id": "climbs", "group": "actions", "t": "מטפס", "tr": "metapes", "en": "climbs", "say": "me-ta-PES",
          "tf": "מטפסת", "trf": "metapeset", "sayf": "me-ta-PE-set", "icon": "animal:koala-qld:1" }
      ],
      "phrases": [
        { "id": "wears", "t": "{animal} עם {clothes}.", "tr": "{animal} im {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "tr": "{animal} {action}.", "en": "{animal} {action}." }
      ]
    }
    """

    private func context(_ json: String, plus: LangPlusContent? = nil,
                         order: [String] = ["golden", "glass-manduriacu", "panda-red"]) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store, animalsToday: ["golden"],
                               animalOrder: order, voiceLookup: { _ in nil })
    }

    private func plan(_ ctx: LangPlusContext, _ key: String, animal: String? = nil, extras: Int? = nil) -> LangBuildPlan? {
        LangBuild.plan(ctx, key, animal: animal, extras: extras, moves: moves, using: &rng)
    }

    private func texts(_ tiles: [LangBuildTile]) -> [String] {
        tiles.map { $0.t }
    }

    private func place(_ plan: LangBuildPlan, _ text: String) -> Int {
        plan.tray.firstIndex { $0.t == text } ?? -1
    }

    // MARK: The sentence, the picture and the tiles

    func testSentenceAndTilesForEachPhrase() throws {
        let ctx = try context(spanish)

        let wears = try XCTUnwrap(plan(ctx, "w:sunhat"))
        XCTAssertEqual(wears.phrase, "wears")
        XCTAssertEqual(wears.key, "w:sunhat")
        XCTAssertEqual(wears.animal, "a:golden")                       // today's animal
        XCTAssertEqual(wears.word, "w:sunhat")
        XCTAssertEqual(wears.picture, "animal:golden:6")               // the sun hat drawn on that animal
        XCTAssertEqual(wears.filled.t, "La rana dorada lleva un sombrero.")
        XCTAssertEqual(wears.filled.en, "The golden frog is wearing a sun hat.")
        XCTAssertEqual(texts(wears.target), ["La rana dorada", "lleva", "un sombrero."])
        XCTAssertEqual(wears.target.map { $0.key }, ["a:golden", nil, "w:sunhat"])
        XCTAssertEqual(wears.target.map { $0.whole }, [true, false, true])
        XCTAssertEqual(wears.target[2].say, "un som-BRE-ro")
        XCTAssertEqual(wears.extras, 0)
        XCTAssertEqual(texts(wears.tray).sorted(), texts(wears.target).sorted())
        XCTAssertNotEqual(texts(wears.tray), texts(wears.target), "the tray must not already read as the answer")

        // An animal that really hops, in its own moving picture.
        let hops = try XCTUnwrap(plan(ctx, "w:hops"))
        XCTAssertEqual(hops.phrase, "does")
        XCTAssertEqual(hops.animal, "a:glass-manduriacu")
        XCTAssertEqual(hops.picture, "animal:glass-manduriacu:1")
        XCTAssertEqual(texts(hops.target), ["La rana de cristal", "salta."])
        XCTAssertEqual(hops.target.map { $0.key }, ["a:glass-manduriacu", "w:hops"])
        XCTAssertNotEqual(texts(hops.tray), texts(hops.target))

        // Two animals walk: today's is chosen.
        let walks = try XCTUnwrap(plan(ctx, "w:walks"))
        XCTAssertEqual(walks.animal, "a:golden")
        XCTAssertEqual(walks.picture, "animal:golden:1")
        XCTAssertEqual(walks.filled.t, "La rana dorada camina.")

        // Nobody travels by eating: the animal in the word's own picture.
        let eats = try XCTUnwrap(plan(ctx, "w:eats"))
        XCTAssertEqual(eats.animal, "a:panda-red")
        XCTAssertEqual(eats.picture, "animal:panda-red:3")
        XCTAssertEqual(texts(eats.target), ["El panda rojo", "come."])

        // That picture's animal is not in this language: any animal, shown resting.
        let sleeps = try XCTUnwrap(plan(ctx, "w:sleeps"))
        XCTAssertEqual(sleeps.animal, "a:golden")
        XCTAssertEqual(sleeps.picture, "animal:golden:0")
        XCTAssertEqual(sleeps.filled.t, "La rana dorada duerme.")

        let here = try XCTUnwrap(plan(ctx, "a:golden"))
        XCTAssertEqual(here.phrase, "here")
        XCTAssertEqual(here.key, "a:golden")
        XCTAssertNil(here.word)
        XCTAssertEqual(here.picture, "animal:golden:0")
        XCTAssertEqual(texts(here.target), ["La rana dorada", "está", "aquí."])
        XCTAssertEqual(here.target.map { $0.key }, ["a:golden", nil, nil])

        // A fixed animal wears the scarf in its own picture.
        let fixed = try XCTUnwrap(plan(ctx, "w:scarf", animal: "glass-manduriacu"))
        XCTAssertEqual(fixed.picture, "animal:glass-manduriacu:8")
        XCTAssertEqual(fixed.filled.t, "La rana de cristal lleva una bufanda.")

        // No picture, no animal for the picture, or no sentence: no round.
        XCTAssertNil(plan(ctx, "w:coat"))
        XCTAssertNil(plan(ctx, "w:winterhat"))
        XCTAssertNil(plan(ctx, "w:red"))
        XCTAssertNil(plan(ctx, "w:nothing"))
        XCTAssertNil(plan(ctx, "m:sunny"))
        XCTAssertEqual(["w:sunhat", "w:hops", "a:golden", "w:red", "m:sunny"].map { LangBuild.slot(ctx, $0) },
                       ["clothes", "action", "animal", nil, nil])
    }

    func testNoActionAnimalsAndUnsurePatternsAreNotUsed() throws {
        let one = try XCTUnwrap(LangPlusContent.decode(Data(#"{ "code": "es", "noAction": ["glass-manduriacu"] }"#.utf8)))
        let barred = try context(spanish, plus: one)
        // The hopper may not be used: another animal, resting.
        let hops = try XCTUnwrap(plan(barred, "w:hops"))
        XCTAssertEqual(hops.animal, "a:golden")
        XCTAssertEqual(hops.picture, "animal:golden:0")
        XCTAssertEqual(hops.filled.t, "La rana dorada salta.")
        XCTAssertNil(plan(barred, "w:hops", animal: "glass-manduriacu"))
        // Clothes are not actions.
        XCTAssertEqual(plan(barred, "w:leafumbrella", animal: "glass-manduriacu")?.picture, "animal:glass-manduriacu:7")

        let all = try XCTUnwrap(LangPlusContent.decode(Data(#"{ "code": "es", "noAction": ["golden", "glass-manduriacu", "panda-red"] }"#.utf8)))
        let none = try context(spanish, plus: all)
        XCTAssertNil(plan(none, "w:hops"))
        XCTAssertNil(plan(none, "w:eats"))
        XCTAssertNotNil(plan(none, "w:sunhat"))
        XCTAssertNotNil(plan(none, "a:golden"))

        // A pattern the translators are not sure of, or one the language does not have, is not used.
        let changed = spanish
            .replacingOccurrences(of: #"{ "id": "wears", "t""#, with: #"{ "id": "wears", "sure": false, "t""#)
            .replacingOccurrences(of: #""id": "here""#, with: #""id": "elsewhere""#)
        let unsure = try context(changed)
        XCTAssertEqual(unsure.phrase("wears")?.sure, false)
        XCTAssertNil(plan(unsure, "w:sunhat"))
        XCTAssertNil(plan(unsure, "a:golden"))
        XCTAssertNotNil(plan(unsure, "w:hops"))
    }

    func testOnlySproutsWithAPictureAreOfferedAndTheFeatureDescribesItself() throws {
        let ctx = try context(spanish)
        let feature = LangBuild.feature
        XCTAssertEqual(feature.id, "build")
        XCTAssertEqual(feature.order, 5)
        XCTAssertEqual(feature.title, "Build a Sentence")
        XCTAssertNotNil(feature.makeRound)

        XCTAssertEqual(LangBuild.candidates(ctx, moves: moves), [])
        XCTAssertFalse(feature.available(ctx))
        let nothing = LangBuild.session(ctx, moves: moves, using: &rng)
        XCTAssertTrue(nothing.isEmpty)

        store.place("es", "w:sunhat")
        store.place("es", "w:coat")                                    // known, but it has no picture
        store.record("es", "w:hops", skill: .l, result: .seen)        // only a seed
        XCTAssertEqual(LangBuild.candidates(ctx, moves: moves), ["w:sunhat"])
        XCTAssertTrue(feature.available(ctx))

        store.place("es", "w:hops")
        XCTAssertEqual(LangBuild.candidates(ctx, moves: moves), ["w:sunhat", "w:hops"])
        let two = LangBuild.session(ctx, moves: moves, using: &rng)
        XCTAssertEqual(two.map { $0.key }.sorted(), ["w:hops", "w:sunhat"])

        // One "is here" sentence once an animal is known.
        store.place("es", "a:golden")
        let session = LangBuild.session(ctx, moves: moves, using: &rng)
        XCTAssertEqual(session.count, 3)
        XCTAssertEqual(session[1].key, "a:golden")
        XCTAssertEqual(session[1].phrase, "here")

        // Rounds lent to Today's Hop.
        let round = try XCTUnwrap(feature.makeRound?(ctx, "w:sunhat"))
        XCTAssertEqual(round.key, "w:sunhat")
        XCTAssertEqual(round.skill, .b)
        XCTAssertEqual(round.peekText, "The golden frog is wearing a sun hat.")
        XCTAssertEqual(round.replayText, "La rana dorada lleva un sombrero.")
        XCTAssertNil(feature.makeRound?(ctx, "w:red") ?? nil)
        XCTAssertNil(feature.makeRound?(ctx, "w:coat") ?? nil)
        XCTAssertNil(feature.makeRound?(ctx, "m:sunny") ?? nil)
    }

    func testMultiWordTilesFollowEachItemsBox() throws {
        let ctx = try context(spanish)
        let key = "w:leafumbrella"
        let one = ["La rana dorada", "lleva", "un paraguas de hoja."]

        store.place("es", key, box: 2)
        XCTAssertEqual(texts(try XCTUnwrap(plan(ctx, key, animal: "golden")).target), one)
        store.place("es", key, box: 3)
        let three = try XCTUnwrap(plan(ctx, key, animal: "golden"))
        XCTAssertEqual(texts(three.target), one, "a name of several words is ONE tile up to box 3")
        XCTAssertEqual(three.target.map { $0.whole }, [true, false, true])

        store.place("es", key, box: 4)
        let four = try XCTUnwrap(plan(ctx, key, animal: "golden"))
        XCTAssertEqual(texts(four.target), ["La rana dorada", "lleva", "un", "paraguas", "de", "hoja."], "from box 4 it is one tile per word")
        XCTAssertEqual(four.target.map { $0.key }, ["a:golden", nil, key, key, key, key])
        XCTAssertEqual(four.target.map { $0.whole }, [true, false, false, false, false, false])

        // An extra tile beside a split word is one word too, with the full stop the gap has.
        let withExtra = try XCTUnwrap(plan(ctx, key, animal: "golden", extras: 1))
        let extra = withExtra.tray.filter { $0.isExtra }
        XCTAssertEqual(withExtra.extras, 1)
        XCTAssertEqual(extra.count, 1)
        XCTAssertEqual(withExtra.tray.count, 7)
        XCTAssertEqual(extra.first?.whole, false)
        XCTAssertTrue(["sombrero.", "bufanda.", "gorro.", "abrigo."].contains(extra.first?.t ?? ""), "\(extra)")

        store.place("es", key, box: 5)
        XCTAssertEqual(texts(try XCTUnwrap(plan(ctx, key, animal: "golden")).target).count, 6)

        // Each item follows its own box.
        store.place("es", "a:golden", box: 4)
        XCTAssertEqual(texts(try XCTUnwrap(plan(ctx, key, animal: "golden")).target),
                       ["La", "rana", "dorada", "lleva", "un", "paraguas", "de", "hoja."])
        XCTAssertEqual(texts(try XCTUnwrap(plan(ctx, "w:scarf", animal: "golden")).target),
                       ["La", "rana", "dorada", "lleva", "una bufanda."])

        // Only neighbours of one item join.
        let tokens = [LangToken(t: "Un", key: "w:sunhat"), LangToken(t: "sombrero", key: "w:sunhat"),
                      LangToken(t: "y", key: nil), LangToken(t: "un", key: "w:sunhat")]
        XCTAssertEqual(texts(LangBuild.tiles(ctx, tokens)), ["Un sombrero", "y", "un"])
    }

    func testHebrewKeepsReadingOrderAndUsesTheFeminineForm() throws {
        let ctx = try context(hebrew, order: ["golden", "koala-nsw", "panda-red"])
        XCTAssertTrue(ctx.isRightToLeft)

        let wears = try XCTUnwrap(plan(ctx, "w:scarf"))
        // First word first, whatever side of the screen it is drawn on.
        XCTAssertEqual(texts(wears.target), ["הצפרדע", "עם", "צעיף."])
        XCTAssertEqual(wears.target.map { $0.key }, ["a:golden", nil, "w:scarf"])
        XCTAssertEqual(wears.filled.t, "הצפרדע עם צעיף.")
        XCTAssertEqual(wears.picture, "animal:golden:8")
        XCTAssertEqual(wears.tr, "Ha-tsfardea im tsaif.")

        // A feminine animal takes the feminine form of the action word.
        let walks = try XCTUnwrap(plan(ctx, "w:walks"))
        XCTAssertEqual(walks.animal, "a:golden")
        XCTAssertEqual(texts(walks.target), ["הצפרדע", "הולכת."])
        XCTAssertEqual(walks.filled.t, "הצפרדע הולכת.")
        XCTAssertEqual(walks.tr, "Ha-tsfardea holekhet.")
        XCTAssertEqual(walks.target[1].tr, "holekhet")
        XCTAssertEqual(walks.target[1].say, "ho-LE-khet")
        XCTAssertEqual(walks.target[1].key, "w:walks")

        let climbs = try XCTUnwrap(plan(ctx, "w:climbs"))
        XCTAssertEqual(climbs.animal, "a:koala-nsw")
        XCTAssertEqual(texts(climbs.target), ["הקואלה", "מטפס."])
        XCTAssertEqual(climbs.target[1].tr, "metapes")

        // The file does not say which form the panda takes, so it gets no action sentence.
        XCTAssertNil(plan(ctx, "w:walks", animal: "panda-red"))
        XCTAssertEqual(LangBuild.actionForm(ctx, "w:walks", animalID: "golden")?.t, "הולכת")
        XCTAssertEqual(LangBuild.actionForm(ctx, "w:walks", animalID: "koala-nsw")?.t, "הולך")
        XCTAssertNil(LangBuild.actionForm(ctx, "w:walks", animalID: "panda-red"))

        // Answers are judged in reading order.
        var board = LangBuildBoard(plan: wears)
        XCTAssertFalse(board.tap(place(wears, "צעיף.")).ok)
        XCTAssertTrue(board.tap(place(wears, "הצפרדע")).ok)
        XCTAssertTrue(board.tap(place(wears, "עם")).ok)
        XCTAssertTrue(board.tap(place(wears, "צעיף.")).done)
        XCTAssertEqual(board.result, .helped)
    }

    // MARK: Scoring

    func testBoardScoresZeroOneAndRepeatedMisses() throws {
        let ctx = try context(spanish)
        let made = try XCTUnwrap(plan(ctx, "w:sunhat"))
        let a = place(made, "La rana dorada"), l = place(made, "lleva"), c = place(made, "un sombrero.")

        // No miss: "right".
        var board = LangBuildBoard(plan: made)
        XCTAssertEqual(board.tap(a), LangBuildBoard.Tap(ok: true, slot: 0))
        XCTAssertEqual(board.tap(l), LangBuildBoard.Tap(ok: true, slot: 1))
        XCTAssertEqual(board.tap(c), LangBuildBoard.Tap(ok: true, slot: 2, done: true))
        XCTAssertTrue(board.done)
        XCTAssertEqual(board.result, .right)
        XCTAssertEqual(board.misses, 0)
        XCTAssertTrue(board.tap(a).ignored)                            // a tap after the end changes nothing

        // One miss: the tile stays in the tray and the round is "helped".
        board = LangBuildBoard(plan: made)
        XCTAssertEqual(board.tap(l), LangBuildBoard.Tap(ok: false, slot: 0))
        XCTAssertTrue(board.tap(a).ok)
        XCTAssertTrue(board.tap(l).ok)                                 // the missed tile can still be used
        XCTAssertTrue(board.tap(c).done)
        XCTAssertEqual(board.result, .helped)
        XCTAssertEqual(board.misses, 1)

        // The right tile pulses from the second miss on one gap; a new gap starts counting again.
        board = LangBuildBoard(plan: made)
        XCTAssertNil(board.tap(c).pulse)
        XCTAssertEqual(board.tap(l).pulse, a)
        XCTAssertTrue(board.tap(a).ok)
        XCTAssertTrue(board.tap(a).ignored)                            // a used tile
        let next = board.tap(c)
        XCTAssertEqual(next, LangBuildBoard.Tap(ok: false, slot: 1))
        XCTAssertTrue(board.tap(l).ok)
        XCTAssertTrue(board.tap(c).done)
        XCTAssertEqual(board.result, .helped)                          // never "wrong"
        XCTAssertEqual(board.misses, 3)
        XCTAssertTrue(board.tap(99).ignored)
    }

    func testFinishingSavesTheWordOnceAndOnlyNotesTheAnimal() throws {
        let ctx = try context(spanish)
        let wears = try XCTUnwrap(plan(ctx, "w:sunhat"))
        let hops = try XCTUnwrap(plan(ctx, "w:hops"))
        let here = try XCTUnwrap(plan(ctx, "a:panda-red"))
        let model = LangRunnerModel(ctx: ctx, rounds: [LangBuildRound(plan: wears), LangBuildRound(plan: hops), LangBuildRound(plan: here)])

        // No miss: "right" for the clothes word, skill b; the animal is "seen".
        var api = try XCTUnwrap(model.api)
        LangBuild.score(wears, result: .right, api: api)
        XCTAssertEqual(api.result, .right)
        LangBuild.score(wears, result: .helped, api: api)              // a second call changes nothing
        var word = store.item("es", "w:sunhat")
        XCTAssertEqual(word.sk.b, [1, 1])
        XCTAssertEqual(word.ok, 1)
        XCTAssertEqual(word.n, 1)
        var animal = store.item("es", "a:golden")
        XCTAssertEqual(animal.seen, 1)
        XCTAssertEqual(animal.n, 0)
        XCTAssertEqual(animal.b, 1)

        // With a miss: "helped".
        model.advance()
        api = try XCTUnwrap(model.api)
        LangBuild.score(hops, result: .helped, api: api)
        word = store.item("es", "w:hops")
        XCTAssertEqual(word.sk.b, [0, 1])
        XCTAssertEqual(word.ok, 0)
        XCTAssertEqual(store.item("es", "a:glass-manduriacu").seen, 1)

        // A "here" sentence is scored on the animal itself, once.
        model.advance()
        api = try XCTUnwrap(model.api)
        LangBuild.score(here, result: .right, api: api)
        animal = store.item("es", "a:panda-red")
        XCTAssertEqual(animal.sk.b, [1, 1])
        XCTAssertEqual(animal.seen, 0)
        XCTAssertEqual(animal.n, 1)

        model.advance()
        XCTAssertTrue(model.finished)
        XCTAssertEqual(model.practised, ["w:sunhat", "w:hops", "a:panda-red"])
        XCTAssertEqual(model.steps.count, 3)                           // nothing comes back: there is no "wrong"
    }

    // MARK: Extra tiles

    func testExtraTilesNeverFitThePicture() throws {
        let ctx = try context(spanish)
        func fits(_ picture: String, _ key: String) -> Bool {
            LangBuild.fitsPicture(ctx, picture: picture, key: key, moves: moves)
        }
        XCTAssertTrue(fits("animal:golden:8", "w:winterhat"))          // the scarf picture also shows the woolly hat
        XCTAssertTrue(fits("animal:golden:8", "w:scarf"))
        XCTAssertFalse(fits("animal:golden:8", "w:sunhat"))
        XCTAssertFalse(fits("animal:golden:8", "w:coat"))
        XCTAssertTrue(fits("animal:panda-red:3", "w:eats"))
        XCTAssertTrue(fits("animal:golden:1", "w:walks"))
        XCTAssertFalse(fits("animal:golden:1", "w:hops"))
        XCTAssertFalse(fits("animal:golden:0", "w:sleeps"))

        // The first time a pattern is built there are no extra tiles; after that one (each pattern on its own).
        XCTAssertEqual(plan(ctx, "w:scarf", animal: "golden")?.extras, 0)
        XCTAssertEqual(plan(ctx, "w:hops")?.extras, 0)
        XCTAssertEqual(plan(ctx, "a:golden")?.extras, 0)
        store.record("es", "w:sunhat", skill: .b, result: .right)
        XCTAssertEqual(plan(ctx, "w:scarf", animal: "golden")?.extras, 1)
        XCTAssertEqual(plan(ctx, "w:hops")?.extras, 0)
        XCTAssertEqual(plan(ctx, "a:golden")?.extras, 0)

        // The woolly hat would be a second right answer under the scarf picture, so it never appears.
        var seen = Set<String>()
        for _ in 0..<30 {
            let made = try XCTUnwrap(plan(ctx, "w:scarf", animal: "golden"))
            let extra = made.tray.filter { $0.isExtra }
            XCTAssertEqual(extra.count, 1)
            XCTAssertEqual(made.tray.count, made.target.count + 1)
            XCTAssertEqual(Set(made.tray.map { LangBuild.plain($0.t) }).count, made.tray.count, "no two tiles read the same")
            for tile in extra {
                seen.insert(tile.key ?? "")
                XCTAssertTrue(tile.t.hasSuffix("."), "the extra tile copies the gap's full stop: \(tile.t)")
                XCTAssertEqual(ctx.get(tile.key ?? "")?.group, "clothes")
            }
        }
        XCTAssertFalse(seen.contains("w:winterhat"))
        XCTAssertFalse(seen.contains("w:scarf"))

        func extraKeys(_ made: LangBuildPlan?) -> [String] {
            (made?.tray ?? []).filter { $0.isExtra }.compactMap { $0.key }.sorted()
        }
        XCTAssertEqual(extraKeys(plan(ctx, "w:scarf", animal: "golden", extras: 9)), ["w:coat", "w:leafumbrella", "w:sunhat"])
        XCTAssertEqual(extraKeys(plan(ctx, "w:hops", extras: 9)), ["w:eats", "w:sleeps", "w:walks"])
        XCTAssertEqual(extraKeys(plan(ctx, "w:walks", animal: "golden", extras: 9)), ["w:eats", "w:hops", "w:sleeps"])
        let actionExtras = (plan(ctx, "w:hops", extras: 9)?.tray ?? []).filter { $0.isExtra }.map { $0.t }.sorted()
        XCTAssertEqual(actionExtras, ["camina.", "come.", "duerme."])

        // A "here" sentence gets clothes words, which cannot make a sentence there, as they are written.
        let here = (plan(ctx, "a:golden", extras: 2)?.tray ?? []).filter { $0.isExtra }
        XCTAssertEqual(here.count, 2)
        for tile in here {
            XCTAssertEqual(ctx.get(tile.key ?? "")?.group, "clothes")
            XCTAssertEqual(tile.t, ctx.get(tile.key ?? "")?.t)
        }

        // Two extra tiles once the word is in box 4, each one word like the split word itself.
        store.place("es", "w:scarf", box: 4)
        let big = try XCTUnwrap(plan(ctx, "w:scarf", animal: "golden"))
        XCTAssertEqual(big.extras, 2)
        XCTAssertEqual(big.tray.count, 6)
        XCTAssertEqual(texts(big.target), ["La rana dorada", "lleva", "una", "bufanda."])
        for tile in big.tray where tile.isExtra {
            XCTAssertFalse(tile.whole)
            XCTAssertTrue(tile.t.hasSuffix("."))
            XCTAssertFalse(tile.t.contains(" "))
        }

        // Two cards with the same words: the twin is never an extra tile.
        let twin = try context(spanish.replacingOccurrences(
            of: #""words": ["#,
            with: #""words": [ { "id": "hat2", "group": "clothes", "t": "Un Sombrero", "en": "a hat" },"#))
        XCTAssertNotNil(twin.get("w:hat2"))
        XCTAssertEqual(extraKeys(plan(twin, "w:sunhat", extras: 9)), ["w:coat", "w:leafumbrella", "w:scarf", "w:winterhat"])
    }
}
