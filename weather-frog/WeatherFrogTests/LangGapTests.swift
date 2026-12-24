import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 8: Fill the Gap. The sentence and its gap, the tiles, the kind of tile
/// by box, and the answers saved through the round runner. Every test uses its own UserDefaults suite, a
/// clock it controls and made-up language files, so nothing here touches the app's real saved data.
final class LangGapTests: XCTestCase {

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
        suiteName = "LangGapTests-" + UUID().uuidString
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

    // MARK: Content

    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" },
        "glass-manduriacu": { "t": "la rana de cristal", "en": "the glass frog", "kind": "rana" },
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" },
        "panda-giant": { "t": "el panda gigante", "en": "the giant panda", "kind": "panda" },
        "sloth": { "t": "el perezoso", "en": "the sloth", "kind": "perezoso" }
      },
      "groups": [
        { "id": "weather", "en": "Weather" }, { "id": "clothes", "en": "Clothes" },
        { "id": "actions", "en": "Actions" }, { "id": "colours", "en": "Colours" },
        { "id": "numbers", "en": "Numbers" }
      ],
      "words": [
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" },
        { "id": "wind", "group": "weather", "t": "el viento", "en": "the wind", "icon": "wx:wind" },
        { "id": "heat", "group": "weather", "t": "el calor", "en": "the heat", "icon": "wx:hot" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" },
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "icon": "animal:golden:6" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:panda-red:8" },
        { "id": "winterhat", "group": "clothes", "t": "un gorro", "en": "a winter hat", "icon": "animal:panda-giant:8" },
        { "id": "umbrella", "group": "clothes", "t": "un paraguas de hoja", "en": "a leaf umbrella", "icon": "animal:glass-manduriacu:7" },
        { "id": "coat", "group": "clothes", "t": "un abrigo", "en": "a coat" },
        { "id": "hops", "group": "actions", "t": "salta", "en": "hops", "icon": "animal:golden:0" },
        { "id": "climbs", "group": "actions", "t": "trepa", "en": "climbs", "icon": "animal:panda-red:1" },
        { "id": "hangs", "group": "actions", "t": "cuelga", "en": "hangs", "icon": "animal:sloth:0" },
        { "id": "red", "group": "colours", "t": "rojo", "en": "red", "icon": "swatch:#ff0000" },
        { "id": "blue", "group": "colours", "t": "azul", "en": "blue", "icon": "swatch:#0000ff" },
        { "id": "one", "group": "numbers", "t": "uno", "en": "one", "icon": "dots:1" },
        { "id": "two", "group": "numbers", "t": "dos", "en": "two", "icon": "dots:2" }
      ],
      "moods": {
        "sunny": { "t": "Hace sol.", "en": "It is sunny." },
        "windy": { "t": "Hace viento.", "en": "It is windy." },
        "hot": { "t": "Hace calor.", "en": "It is hot." },
        "rainy": { "t": "Llueve.", "en": "It is raining." }
      },
      "phrases": [
        { "id": "wears", "t": "{animal} lleva {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "en": "{animal} {action}." }
      ]
    }
    """

    private let hebrew = """
    {
      "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL"] },
      "animals": {
        "golden": { "t": "הצפרדע הזהובה", "tr": "ha-tsfardea ha-zehuva", "en": "the golden frog", "g": "f" },
        "panda-red": { "t": "הפנדה האדומה", "tr": "ha-panda ha-aduma", "en": "the red panda", "g": "m" }
      },
      "groups": [ { "id": "clothes", "en": "Clothes" }, { "id": "actions", "en": "Actions" } ],
      "words": [
        { "id": "scarf", "group": "clothes", "t": "צעיף", "tr": "tsa'if", "en": "a scarf", "icon": "animal:golden:8" },
        { "id": "sunhat", "group": "clothes", "t": "כובע", "tr": "kova", "en": "a hat", "icon": "animal:golden:6" },
        { "id": "hops", "group": "actions", "t": "קופץ", "tr": "kofets", "tf": "קופצת", "trf": "kofetset", "en": "hops", "icon": "animal:golden:0" },
        { "id": "climbs", "group": "actions", "t": "מטפס", "tr": "metapes", "tf": "מטפסת", "trf": "metapeset", "en": "climbs", "icon": "animal:panda-red:1" }
      ],
      "phrases": [
        { "id": "wears", "t": "{animal} לובשת {clothes}.", "tr": "{animal} loveshet {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "tr": "{animal} {action}.", "en": "{animal} {action}." }
      ]
    }
    """

    private func context(_ json: String, plus: LangPlusContent? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store,
                               animalOrder: ["golden", "glass-manduriacu", "panda-red", "panda-giant", "sloth"],
                               voiceLookup: { _ in nil })
    }

    // MARK: Where the gap falls

    func testGapNeverFallsOnAnUntrackedToken() throws {
        let ctx = try context(spanish)
        let keys = ["w:sunhat", "w:scarf", "w:winterhat", "w:umbrella", "w:hops", "w:climbs", "w:hangs",
                    "w:sun", "w:wind", "w:heat", "m:sunny", "m:windy", "m:hot", "a:golden", "a:panda-red", "a:sloth"]
        for key in keys {
            let cloze = try XCTUnwrap(LangGap.makeCloze(ctx, key, anyBox: true), key)
            XCTAssertEqual(cloze.key, key)
            XCTAssertLessThan(cloze.gapStart, cloze.gapEnd, key)
            XCTAssertLessThan(cloze.gapEnd - cloze.gapStart, cloze.tokens.count, key)   // some sentence is left
            for (index, token) in cloze.tokens.enumerated() {
                let inGap = index >= cloze.gapStart && index < cloze.gapEnd
                // Every word of the gap is the item's own; no other word of the sentence is.
                XCTAssertEqual(token.key == key, inGap, "\(key) token \(index)")
            }
            XCTAssertFalse(cloze.answer.isEmpty, key)
            XCTAssertEqual(cloze.tokens.map { $0.t }.joined(separator: " "), cloze.t, key)
        }
    }

    func testClothesAndActionSentences() throws {
        let ctx = try context(spanish)
        let umbrella = try XCTUnwrap(LangGap.makeCloze(ctx, "w:umbrella"))
        XCTAssertEqual(umbrella.slot, .clothes)
        XCTAssertEqual(umbrella.picture, "animal:glass-manduriacu:7")
        XCTAssertEqual(umbrella.t, "La rana de cristal lleva un paraguas de hoja.")
        XCTAssertEqual(umbrella.en, "The glass frog is wearing a leaf umbrella.")
        XCTAssertEqual(umbrella.gapStart, 5)
        XCTAssertEqual(umbrella.gapEnd, 9)
        XCTAssertEqual(umbrella.answer, "un paraguas de hoja")
        XCTAssertEqual(umbrella.lead, "")
        XCTAssertEqual(umbrella.trail, ".")
        XCTAssertEqual(umbrella.before, "La rana de cristal lleva")
        XCTAssertEqual(umbrella.after, "")                         // the gap is last: nothing is said after it
        XCTAssertEqual(umbrella.animalKey, "a:glass-manduriacu")
        XCTAssertEqual(LangGap.pieces(umbrella),
                       [.word("La"), .word("rana"), .word("de"), .word("cristal"), .word("lleva"), .gap(lead: "", trail: ".")])

        let hops = try XCTUnwrap(LangGap.makeCloze(ctx, "w:hops"))
        XCTAssertEqual(hops.slot, .action)
        XCTAssertEqual(hops.t, "La rana dorada salta.")
        XCTAssertEqual(hops.gapStart, 3)
        XCTAssertEqual(hops.gapEnd, 4)
        XCTAssertEqual(hops.answer, "salta")
        XCTAssertEqual(hops.before, "La rana dorada")
    }

    func testAnimalNameIsOnlyTheGapFromBoxFour() throws {
        let ctx = try context(spanish)
        XCTAssertNil(LangGap.makeCloze(ctx, "a:golden"))
        store.place("es", "a:golden", box: 3)
        XCTAssertNil(LangGap.makeCloze(ctx, "a:golden"))
        XCTAssertNil(LangGap.gapRound(ctx, "a:golden"))
        store.place("es", "a:golden", box: 4)
        let cloze = try XCTUnwrap(LangGap.makeCloze(ctx, "a:golden"))
        XCTAssertEqual(cloze.slot, .animal)
        XCTAssertEqual(cloze.t, "La rana dorada lleva un sombrero.")
        XCTAssertEqual(cloze.picture, "animal:golden:6")
        XCTAssertEqual(cloze.gapStart, 0)
        XCTAssertEqual(cloze.gapEnd, 3)
        XCTAssertEqual(cloze.before, "")
        XCTAssertEqual(cloze.after, "lleva un sombrero.")
        // Clothes and action words never wait for a box.
        XCTAssertNotNil(LangGap.makeCloze(ctx, "w:sunhat"))
    }

    func testWeatherSentencesGapTheWordThatChanges() throws {
        let ctx = try context(spanish)
        let sunny = try XCTUnwrap(LangGap.makeCloze(ctx, "m:sunny"))
        XCTAssertEqual(sunny.slot, .mood)
        XCTAssertEqual(sunny.picture, "wx:sun")
        XCTAssertEqual(sunny.t, "Hace sol.")
        XCTAssertEqual(sunny.gapStart, 1)
        XCTAssertEqual(sunny.gapEnd, 2)
        XCTAssertEqual(sunny.answer, "sol")
        XCTAssertEqual(sunny.trail, ".")
        XCTAssertEqual(sunny.before, "Hace")
        XCTAssertEqual(Set(sunny.mates.map { $0.id }), ["m:windy", "m:hot"])
        XCTAssertEqual(Set(sunny.mates.map { $0.t }), ["viento", "calor"])

        // A weather word borrows the sentence with the same sign, and the answer is saved under the word.
        let sun = try XCTUnwrap(LangGap.makeCloze(ctx, "w:sun"))
        XCTAssertEqual(sun.slot, .weather)
        XCTAssertEqual(sun.key, "w:sun")
        XCTAssertEqual(sun.t, "Hace sol.")
        XCTAssertEqual(sun.tokens.map { $0.key }, [nil, "w:sun"])
    }

    // MARK: The tiles

    func testOtherTilesNeverFitThePicture() throws {
        let ctx = try context(spanish)
        for _ in 0..<40 {
            // The scarf is on the red panda (cell 8). The winter hat is the same outfit on the giant panda,
            // so it would be true of the picture too: it is never offered.
            let scarf = try XCTUnwrap(LangGap.makeCloze(ctx, "w:scarf"))
            let tiles = try XCTUnwrap(LangGap.makeOptions(ctx, scarf, count: 4))
            XCTAssertEqual(Set(tiles.map { $0.id }), ["w:scarf", "w:sunhat", "w:umbrella", "w:coat"])
            XCTAssertEqual(tiles.filter { $0.isRight }.map { $0.id }, ["w:scarf"])

            for key in ["w:sunhat", "w:winterhat", "w:umbrella", "w:hops", "w:climbs", "a:golden", "a:panda-red"] {
                let cloze = try XCTUnwrap(LangGap.makeCloze(ctx, key, anyBox: true), key)
                let options = try XCTUnwrap(LangGap.makeOptions(ctx, cloze, count: 4), key)
                XCTAssertEqual(options.filter { $0.isRight }.count, 1, key)
                XCTAssertEqual(Set(options.map { $0.id }).count, options.count, key)
                XCTAssertEqual(Set(options.map { LangPicker.plain($0.t) }).count, options.count, key)
                let target = try XCTUnwrap(ctx.get(key))
                for option in options where !option.isRight {
                    let entry = try XCTUnwrap(ctx.get(option.id), option.id)
                    XCTAssertEqual(entry.group, target.group, key)        // the same kind of word: good grammar
                    XCTAssertNotEqual(entry.icon, cloze.picture, key)     // a different picture
                    XCTAssertFalse(LangGap.fitsPicture(ctx, cloze, entry), key)
                }
            }
        }
        // Another frog is never offered when a frog's name is missing.
        let golden = try XCTUnwrap(LangGap.makeCloze(ctx, "a:golden", anyBox: true))
        let names = try XCTUnwrap(LangGap.makeOptions(ctx, golden, count: 4))
        XCTAssertFalse(names.contains { $0.id == "a:glass-manduriacu" })
        XCTAssertEqual(Set(names.map { $0.id }), ["a:golden", "a:panda-red", "a:panda-giant", "a:sloth"])
    }

    func testWeatherTilesComeFromTheOtherWeatherSentences() throws {
        let ctx = try context(spanish)
        let sunny = try XCTUnwrap(LangGap.makeCloze(ctx, "m:sunny"))
        let tiles = try XCTUnwrap(LangGap.makeOptions(ctx, sunny, count: 4))
        XCTAssertEqual(Set(tiles.map { $0.t }), ["sol", "viento", "calor"])
        XCTAssertEqual(tiles.first { $0.isRight }?.t, "sol")
        let two = try XCTUnwrap(LangGap.makeOptions(ctx, sunny, count: 2))
        XCTAssertEqual(two.count, 2)
    }

    func testTileCountFollowsTheBox() throws {
        let ctx = try context(spanish)
        let cloze = try XCTUnwrap(LangGap.makeCloze(ctx, "w:sunhat"))
        XCTAssertEqual(try XCTUnwrap(LangGap.makeOptions(ctx, cloze)).count, 2)      // box 0
        store.place("es", "w:sunhat", box: 2)
        XCTAssertEqual(try XCTUnwrap(LangGap.makeOptions(ctx, cloze)).count, 3)
        store.place("es", "w:sunhat", box: 4)
        XCTAssertEqual(try XCTUnwrap(LangGap.makeOptions(ctx, cloze)).count, 4)
    }

    func testTileKindByBoxAndVoice() {
        // No voice for the language: always written words, never another language's voice.
        for box in 0...5 {
            XCTAssertEqual(LangGap.tiles(box: box, answered: 1, hasVoice: false), .text)
        }
        XCTAssertEqual(LangGap.tiles(box: 0, answered: 0, hasVoice: true), .sound)
        XCTAssertEqual(LangGap.tiles(box: 1, answered: 3, hasVoice: true), .sound)
        XCTAssertEqual(LangGap.tiles(box: 2, answered: 3, hasVoice: true), .text)
        // From box 3 the two take turns.
        XCTAssertEqual(LangGap.tiles(box: 3, answered: 4, hasVoice: true), .text)
        XCTAssertEqual(LangGap.tiles(box: 3, answered: 5, hasVoice: true), .sound)
        XCTAssertEqual(LangGap.tiles(box: 5, answered: 6, hasVoice: true), .text)
        XCTAssertEqual(LangGap.tiles(box: 5, answered: 7, hasVoice: true), .sound)
    }

    // MARK: Right to left

    func testHebrewGapKeepsLogicalOrderAndFeminineForms() throws {
        let ctx = try context(hebrew)
        XCTAssertTrue(ctx.isRightToLeft)
        let scarf = try XCTUnwrap(LangGap.makeCloze(ctx, "w:scarf"))
        // First word first, whatever side of the screen it is drawn on: the gap is the last piece.
        XCTAssertEqual(scarf.tokens.map { $0.t }, ["הצפרדע", "הזהובה", "לובשת", "צעיף."])
        XCTAssertEqual(scarf.gapStart, 3)
        XCTAssertEqual(scarf.gapEnd, 4)
        XCTAssertEqual(scarf.answer, "צעיף")
        XCTAssertEqual(scarf.trail, ".")
        XCTAssertEqual(scarf.before, "הצפרדע הזהובה לובשת")
        XCTAssertEqual(scarf.after, "")
        XCTAssertEqual(LangGap.pieces(scarf), [.word("הצפרדע"), .word("הזהובה"), .word("לובשת"), .gap(lead: "", trail: ".")])
        XCTAssertEqual(scarf.tr.lowercased(), "ha-tsfardea ha-zehuva loveshet tsa'if.")

        // The golden frog is feminine: the action takes its feminine form, in the sentence and on every tile.
        let hops = try XCTUnwrap(LangGap.makeCloze(ctx, "w:hops"))
        XCTAssertEqual(hops.t, "הצפרדע הזהובה קופצת.")
        XCTAssertEqual(hops.answer, "קופצת")
        XCTAssertEqual(hops.tokens.map { $0.key }, ["a:golden", "a:golden", "w:hops"])
        let tiles = try XCTUnwrap(LangGap.makeOptions(ctx, hops, count: 2))
        XCTAssertEqual(Set(tiles.map { $0.t }), ["קופצת", "מטפסת"])
        XCTAssertEqual(tiles.first { $0.isRight }?.tr, "kofetset")

        // The red panda is masculine: the plain form.
        let climbs = try XCTUnwrap(LangGap.makeCloze(ctx, "w:climbs"))
        XCTAssertEqual(climbs.t, "הפנדה האדומה מטפס.")

        // An animal's name at the start of a right-to-left sentence is still the first piece.
        let golden = try XCTUnwrap(LangGap.makeCloze(ctx, "a:golden", anyBox: true))
        XCTAssertEqual(golden.gapStart, 0)
        XCTAssertEqual(golden.gapEnd, 2)
        XCTAssertEqual(LangGap.pieces(golden).first, .gap(lead: "", trail: ""))
    }

    // MARK: Items with no usable sentence

    func testNoRoundWithoutAUsableSentence() throws {
        let ctx = try context(spanish)
        // Colours and numbers have no sentence here.
        for key in ["w:red", "w:blue", "w:one", "w:two"] {
            XCTAssertNil(LangGap.slot(ctx, key), key)
            XCTAssertNil(LangGap.makeCloze(ctx, key, anyBox: true), key)
            XCTAssertNil(LangGap.gapRound(ctx, key), key)
            XCTAssertNil(LangGap.round(ctx, key), key)
            XCTAssertNil(LangGap.feature.makeRound?(ctx, key), key)
        }
        // A clothes word with no picture, a one-word weather sentence and its word, and a key nobody has.
        XCTAssertNil(LangGap.gapRound(ctx, "w:coat"))
        XCTAssertNil(LangGap.gapRound(ctx, "m:rainy"))
        XCTAssertNil(LangGap.gapRound(ctx, "w:rain"))
        XCTAssertNil(LangGap.gapRound(ctx, "w:nothing"))
        XCTAssertNil(LangGap.gapRound(ctx, "a:nobody"))

        // An animal the plus file lists under noAction gets no action sentence.
        var plus = LangPlusContent()
        plus.noAction = ["sloth"]
        let careful = try context(spanish, plus: plus)
        XCTAssertNil(LangGap.makeCloze(careful, "w:hangs"))
        XCTAssertNil(LangGap.makeCloze(careful, "a:sloth", anyBox: true))
        XCTAssertNotNil(LangGap.makeCloze(ctx, "w:hangs"))

        // A language with no "wears" or "does" phrase and one weather sentence has nothing to ask.
        let bare = """
        {
          "language": { "code": "zz", "en": "Made up", "own": "Zz", "dir": "ltr", "voices": [] },
          "animals": { "golden": { "t": "zu frog", "en": "the golden frog" } },
          "groups": [ { "id": "clothes", "en": "Clothes" } ],
          "words": [
            { "id": "sunhat", "group": "clothes", "t": "hatto", "en": "a hat", "icon": "animal:golden:6" },
            { "id": "scarf", "group": "clothes", "t": "scarfo", "en": "a scarf", "icon": "animal:golden:8" }
          ],
          "moods": { "sunny": { "t": "Sunno.", "en": "It is sunny." } },
          "phrases": []
        }
        """
        let empty = try context(bare)
        XCTAssertNil(LangGap.makeCloze(empty, "w:sunhat"))
        XCTAssertEqual(LangGap.poolKeys(empty, anyBox: true), [])
        XCTAssertFalse(LangGap.canPlay(empty))
        XCTAssertFalse(LangGap.feature.available(empty))
    }

    // MARK: Rounds, sittings and the feature

    func testFeatureAndRound() throws {
        let ctx = try context(spanish)
        XCTAssertEqual(LangGap.feature.id, "gap")
        XCTAssertEqual(LangGap.feature.order, 8)
        XCTAssertEqual(LangGap.feature.title, "Fill the gap")
        XCTAssertTrue(LangGap.feature.available(ctx))

        let round = try XCTUnwrap(LangGap.gapRound(ctx, "w:umbrella"))
        XCTAssertEqual(round.key, "w:umbrella")
        // The test language has no voice on this device: written tiles, scored as reading.
        XCTAssertEqual(round.tiles, .text)
        XCTAssertEqual(round.skill, .r)
        XCTAssertEqual(round.options.count, 2)
        // Hear-again never says the missing word; the peek is the English.
        XCTAssertEqual(round.replayText, "La rana de cristal lleva")
        XCTAssertEqual(round.peekText, "The glass frog is wearing a leaf umbrella.")
        // Speaker tiles cannot be asked for without a voice.
        XCTAssertEqual(try XCTUnwrap(LangGap.gapRound(ctx, "w:umbrella", tiles: .sound)).skill, .r)

        let lent = try XCTUnwrap(LangGap.feature.makeRound?(ctx, "w:hops"))
        XCTAssertEqual(lent.key, "w:hops")
        XCTAssertEqual(lent.skill, .r)
    }

    func testSittingAsksOnlyWordsAlreadyMet() throws {
        let ctx = try context(spanish)
        XCTAssertEqual(LangGap.sessionKeys(ctx), [])                // nothing met yet: the kind empty card
        XCTAssertEqual(LangGap.sessionRounds(ctx).count, 0)

        store.place("es", "w:sunhat", box: 1)
        store.place("es", "w:hops", box: 2)
        store.place("es", "w:red", box: 2)                          // met, but it has no sentence
        store.place("es", "a:golden", box: 2)                       // met, but below box 4
        XCTAssertEqual(Set(LangGap.sessionKeys(ctx)), ["w:sunhat", "w:hops"])
        XCTAssertEqual(Set(LangGap.sessionRounds(ctx).map { $0.key }), ["w:sunhat", "w:hops"])

        let pool = LangGap.poolKeys(ctx, anyBox: true)
        XCTAssertFalse(pool.contains("w:coat"))
        XCTAssertFalse(pool.contains("w:red"))
        XCTAssertFalse(pool.contains("m:rainy"))
        XCTAssertTrue(pool.contains("w:umbrella"))
        XCTAssertTrue(pool.contains("m:sunny"))
        XCTAssertTrue(pool.contains("a:golden"))
        XCTAssertFalse(LangGap.poolKeys(ctx).contains("a:panda-red"))
    }

    func testAnswersAreSavedThroughTheRunner() throws {
        let ctx = try context(spanish)
        let first = try XCTUnwrap(LangGap.gapRound(ctx, "w:umbrella"))
        let second = try XCTUnwrap(LangGap.gapRound(ctx, "w:hops"))
        let model = LangRunnerModel(ctx: ctx, rounds: [first, second])
        XCTAssertEqual(model.peekText, "The glass frog is wearing a leaf umbrella.")
        model.answered(.right)
        let umbrella = store.item("es", "w:umbrella")
        XCTAssertEqual(umbrella.n, 1)
        XCTAssertEqual(umbrella.ok, 1)
        XCTAssertEqual(umbrella.sk.r, [1, 1])                       // reading: the tiles were written words
        XCTAssertEqual(umbrella.sk.l, [0, 0])
    }

    func testSmallHelpers() {
        XCTAssertEqual(LangGap.bare("¡sol!").lead, "¡")
        XCTAssertEqual(LangGap.bare("¡sol!").core, "sol")
        XCTAssertEqual(LangGap.bare("¡sol!").trail, "!")
        XCTAssertEqual(LangGap.bare("hoja.").core, "hoja")
        XCTAssertEqual(LangGap.bare("...").core, "...")             // all marks: kept as they are
        XCTAssertEqual(LangGap.iconParts("animal:golden:6")?.id, "golden")
        XCTAssertEqual(LangGap.iconParts("animal:golden:6")?.cell, 6)
        XCTAssertEqual(LangGap.iconParts("animal:golden")?.cell, 0)
        XCTAssertEqual(LangGap.iconParts("wx:sun")?.kind, "wx")
        XCTAssertNil(LangGap.iconParts("wx:sun")?.cell)
        XCTAssertNil(LangGap.iconParts(""))
    }
}
