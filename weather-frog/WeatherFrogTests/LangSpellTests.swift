import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 16: Spelling. Letter splitting, the article, the way of playing by box,
/// scoring, the extra letters and "there for every language". Every test uses its own UserDefaults suite,
/// so nothing here touches the app's real saved data.
final class LangSpellTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangSpellTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        store = LangProgressStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    private func context(_ code: String, plus: Bool = false) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguageLibrary.packs.first { $0.code == code }, "no bundled language \(code)")
        return LangPlusContext(pack: pack, plus: nil, loadsPlus: plus, store: store, voiceLookup: { _ in nil })
    }

    private func show(_ parts: [LangSpellPart]) -> String {
        parts.map { !$0.isLetter ? "[\($0.t)]" : ($0.given ? "(\($0.t))" : $0.t) }.joined(separator: "|")
    }

    private func letters(_ parts: [LangSpellPart]) -> [String] {
        parts.filter { $0.isLetter && !$0.given }.map { $0.t }
    }

    private func rightTile(_ model: LangSpellModel) -> LangSpellTile? {
        let wanted = model.parts[model.slots[model.next]].plain
        return model.tray.first { $0.plain == wanted }
    }

    private func wrongTile(_ model: LangSpellModel) -> LangSpellTile? {
        let wanted = model.parts[model.slots[model.next]].plain
        return model.tray.first { $0.plain != wanted }
    }

    // MARK: Letters

    func testEnglishLettersAndArticles() {
        XCTAssertEqual(show(LangSpell.spellWord("the sun", code: "en")), "(t)|(h)|(e)|[ ]|s|u|n")
        XCTAssertEqual(show(LangSpell.spellWord("some boots", code: "en")), "(s)|(o)|(m)|(e)|[ ]|b|o|o|t|s")
        XCTAssertEqual(show(LangSpell.spellWord("an umbrella", code: "en-US")).prefix(13), "(a)|(n)|[ ]|u")
        XCTAssertEqual(show(LangSpell.spellWord("a", code: "en")), "a", "an article with nothing after it is the word itself")
        XCTAssertEqual(show(LangSpell.spellWord("you're welcome", code: "en")), "y|o|u|[']|r|e|[ ]|w|e|l|c|o|m|e")
        XCTAssertEqual(LangSpell.plain("S"), "s")
    }

    func testSpanishEnyeAccentsAndSeveralWords() {
        XCTAssertEqual(letters(LangSpell.spellWord("la montaña", code: "es")), ["m", "o", "n", "t", "a", "ñ", "a"])
        // Typed as a letter and a separate accent: still one tile, and the same tile as the composed letter.
        XCTAssertEqual(show(LangSpell.spellWord("el a\u{0301}rbol", code: "es")), "(e)|(l)|[ ]|á|r|b|o|l")
        XCTAssertEqual(LangSpell.plain("Ñ"), "ñ")
        XCTAssertEqual(show(LangSpell.spellWord("un gorro de dormir", code: "es")), "(u)|(n)|[ ]|g|o|r|r|o|[ ]|d|e|[ ]|d|o|r|m|i|r")
        XCTAssertEqual(LangSpell.letterCount(LangSpell.spellWord("un gorro de dormir", code: "es")), 13)
        XCTAssertFalse(LangSpell.eligible(count: 13))
        XCTAssertTrue(LangSpell.eligible(count: 2))
        XCTAssertFalse(LangSpell.eligible(count: 1))
    }

    func testFrenchElisionAndWordsThatOnlyLookLikeArticles() {
        XCTAssertEqual(show(LangSpell.spellWord("l'arc-en-ciel", code: "fr")), "(l)|[']|a|r|c|[-]|e|n|[-]|c|i|e|l")
        XCTAssertEqual(show(LangSpell.spellWord("l\u{2019}étoile", code: "fr")).prefix(9), "(l)|[\u{2019}]|é")
        XCTAssertEqual(show(LangSpell.spellWord("até logo", code: "pt")), "a|t|é|[ ]|l|o|g|o")
        XCTAssertEqual(show(LangSpell.spellWord("la luna", code: "ru")), "l|a|[ ]|l|u|n|a", "Russian has no article to fill in")
    }

    func testRussianStressMarksAreNotTiles() {
        XCTAssertEqual(letters(LangSpell.spellWord("со\u{0301}лнце", code: "ru")), ["с", "о", "л", "н", "ц", "е"])
        XCTAssertEqual(letters(LangSpell.spellWord("чёрный", code: "ru")), ["ч", "ё", "р", "н", "ы", "й"], "ё and й stay whole letters")
        XCTAssertEqual(LangSpell.tidy("  зо\u{0301}нтик   из листа\u{0301} "), "зонтик из листа")
    }

    func testHebrewPointsStayWithTheirLetterInReadingOrder() {
        let word = "הַשֶּׁמֶשׁ"
        let parts = LangSpell.spellWord(word, code: "he")
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts.map { $0.plain }, ["ה", "ש", "מ", "ש"], "first letter first")
        XCTAssertEqual(parts.map { $0.t }.joined(), word.precomposedStringWithCanonicalMapping)
        XCTAssertTrue(parts.allSatisfy { $0.isLetter && !$0.given })
        XCTAssertGreaterThan(parts[1].t.unicodeScalars.count, 1, "the points are on the tile")
    }

    // MARK: Modes

    func testModeByBox() {
        XCTAssertEqual([0, 1, 2, 3, 4, 5, 9, -1].map { LangSpell.mode(box: $0) },
                       [.copy, .copy, .missing, .missing, .scramble, .memory, .memory, .copy])
        XCTAssertEqual(LangSpell.gaps(box: 2), 1)
        XCTAssertEqual(LangSpell.gaps(box: 3), 2)
    }

    func testRoundsGrowWithTheBox() throws {
        store.place("es", "w:sun", box: 1)
        store.place("es", "w:moon", box: 2)
        store.place("es", "w:star", box: 3)
        store.place("es", "w:cloud", box: 4)
        store.place("es", "w:rain", box: 5)
        let ctx = try context("es")
        var generator = LangRandom(seed: 5)

        let fresh = try XCTUnwrap(LangSpell.model(ctx, "w:rainbow", using: &generator))
        XCTAssertEqual(fresh.mode, .copy)
        XCTAssertTrue(fresh.showsWord)
        XCTAssertEqual(fresh.tiles.count, fresh.slots.count)

        let copy = try XCTUnwrap(LangSpell.model(ctx, "w:sun", using: &generator))
        XCTAssertEqual(copy.mode, .copy)
        XCTAssertEqual(copy.slots.count, 3)
        XCTAssertEqual(copy.tiles.map { $0.t }.sorted(), ["l", "o", "s"])

        let oneGap = try XCTUnwrap(LangSpell.model(ctx, "w:moon", using: &generator))
        XCTAssertEqual(oneGap.mode, .missing)
        XCTAssertEqual(oneGap.slots.count, 1)
        XCTAssertEqual(oneGap.tiles.count, 3)

        let twoGaps = try XCTUnwrap(LangSpell.model(ctx, "w:star", using: &generator))
        XCTAssertEqual(twoGaps.mode, .missing)
        XCTAssertEqual(twoGaps.slots.count, 2)
        for number in 0..<2 {
            let choices = twoGaps.tiles.filter { $0.slot == number }
            XCTAssertEqual(choices.count, 3)
            XCTAssertEqual(Set(choices.map { $0.plain }).count, 3)
            XCTAssertEqual(choices.filter { $0.plain == twoGaps.parts[twoGaps.slots[number]].plain }.count, 1)
        }
        XCTAssertEqual(twoGaps.tray.count, 3, "only the choices for the gap in hand can be tapped")

        let scramble = try XCTUnwrap(LangSpell.model(ctx, "w:cloud", using: &generator))
        XCTAssertEqual(scramble.mode, .scramble)
        XCTAssertFalse(scramble.showsWord)
        XCTAssertEqual(scramble.slots.count, 4)
        XCTAssertTrue((4...6).contains(scramble.tiles.count))

        let memory = try XCTUnwrap(LangSpell.model(ctx, "w:rain", using: &generator))
        XCTAssertEqual(memory.mode, .memory)
        XCTAssertTrue((6...10).contains(memory.tiles.count))

        XCTAssertNil(LangSpell.model(ctx, "w:leafumbrella", using: &generator), "more than twelve letters")
        XCTAssertNil(LangSpell.model(ctx, "a:golden", using: &generator), "animals are not spelled here")
        XCTAssertNil(LangSpell.model(ctx, "w:nothing-like-this", using: &generator))

        let round = try XCTUnwrap(LangSpell.spellRound(ctx, "w:sun"))
        XCTAssertEqual(round.key, "w:sun")
        XCTAssertEqual(round.skill, .b)
        XCTAssertEqual(round.mode, .copy)
        XCTAssertNil(LangSpell.spellRound(ctx, "w:leafumbrella"))
    }

    // MARK: Scoring

    func testNoMissIsRight() throws {
        let ctx = try context("es")
        var generator = LangRandom(seed: 11)
        var model = try XCTUnwrap(LangSpell.model(ctx, "w:sun", mode: .scramble, using: &generator))
        var steps: [LangSpellTap] = []
        while !model.done {
            let tile = try XCTUnwrap(rightTile(model))
            steps.append(model.tap(tile.id))
        }
        XCTAssertEqual(steps.map { $0.ok }, [true, true, true])
        XCTAssertEqual(steps.map { $0.done }, [false, false, true])
        XCTAssertEqual(model.result, .right)
        XCTAssertFalse(model.helped)
        XCTAssertTrue(model.tap(model.tiles[0].id).ignored, "nothing happens after the word is built")
    }

    func testOneMissIsHelpedAndTheTileGoesBack() throws {
        let ctx = try context("es")
        var generator = LangRandom(seed: 12)
        var model = try XCTUnwrap(LangSpell.model(ctx, "w:sun", mode: .scramble, using: &generator))
        let before = model.tray.count
        let wrong = try XCTUnwrap(wrongTile(model))
        let miss = model.tap(wrong.id)
        XCTAssertFalse(miss.ok)
        XCTAssertNil(miss.pulse, "the first miss only wobbles")
        XCTAssertEqual(model.next, 0)
        XCTAssertEqual(model.tray.count, before)
        XCTAssertTrue(model.helped)
        while !model.done { _ = model.tap(try XCTUnwrap(rightTile(model)).id) }
        XCTAssertEqual(model.result, .helped)
    }

    func testRepeatedMissesPulseTheRightTile() throws {
        let ctx = try context("es")
        var generator = LangRandom(seed: 13)
        var model = try XCTUnwrap(LangSpell.model(ctx, "w:sun", mode: .scramble, using: &generator))
        _ = model.tap(try XCTUnwrap(wrongTile(model)).id)
        let second = model.tap(try XCTUnwrap(wrongTile(model)).id)
        let right = try XCTUnwrap(rightTile(model))
        XCTAssertEqual(second.pulse, right.id)
        let third = model.tap(try XCTUnwrap(wrongTile(model)).id)
        XCTAssertEqual(third.pulse, right.id)
        XCTAssertTrue(model.tap(right.id).ok)
        // A miss on the next letter starts counting again.
        let later = model.tap(try XCTUnwrap(wrongTile(model)).id)
        XCTAssertNil(later.pulse)
        XCTAssertEqual(model.next, 1)
        while !model.done { _ = model.tap(try XCTUnwrap(rightTile(model)).id) }
        XCTAssertEqual(model.result, .helped)
    }

    func testPeekingFromMemoryIsHelped() throws {
        store.place("es", "w:sun", box: 5)
        let ctx = try context("es")
        var generator = LangRandom(seed: 14)
        var model = try XCTUnwrap(LangSpell.model(ctx, "w:sun", using: &generator))
        XCTAssertEqual(model.mode, .memory)
        model.peek()
        while !model.done { _ = model.tap(try XCTUnwrap(rightTile(model)).id) }
        XCTAssertEqual(model.result, .helped)
    }

    func testFirstLetterTakesEitherCase() throws {
        let json = """
        {"version":1,"language":{"code":"zz","en":"Test","own":"Test","dir":"ltr","voices":["zz"]},"animals":{},
         "groups":[{"id":"g","t":"G","en":"G"}],
         "words":[{"id":"x","group":"g","t":"Sol","en":"sun","say":"sol"},{"id":"y","group":"g","t":"mar","en":"sea","say":"mar"}],
         "moods":{},"phrases":[]}
        """
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        let ctx = LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store, voiceLookup: { _ in nil })
        var generator = LangRandom(seed: 3)
        var model = try XCTUnwrap(LangSpell.model(ctx, "w:x", mode: .copy, using: &generator))
        XCTAssertEqual(model.tiles.map { $0.t }.sorted(), ["l", "o", "s"], "tiles are lower case")
        XCTAssertEqual(model.parts[0].t, "S")
        let tile = try XCTUnwrap(model.tray.first { $0.plain == "s" })
        XCTAssertTrue(model.tap(tile.id).ok)
        // From memory needs a sound or a picture: these words have no picture and there is no voice here.
        XCTAssertEqual(LangSpell.model(ctx, "w:y", box: 5, using: &generator)?.mode, .scramble)
        XCTAssertEqual(LangSpell.mode(box: 5), .memory)
    }

    // MARK: Extra letters

    /// Every language, every word that can be spelled: with the tiles on the tray no other word of the
    /// language can be built, unless the word's own letters already hold it. Worked out again here from
    /// the tiles, not with the game's own sums.
    func testExtraLettersNeverAllowASecondWord() throws {
        func counts(_ list: [String]) -> [String: Int] {
            var result: [String: Int] = [:]
            for item in list { result[item, default: 0] += 1 }
            return result
        }
        func inside(_ a: [String: Int], _ b: [String: Int]) -> Bool {
            a.allSatisfy { (b[$0.key] ?? 0) >= $0.value }
        }
        var generator = LangRandom(seed: 99)
        for pack in LanguageLibrary.packs {
            let ctx = LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store, voiceLookup: { _ in nil })
            let lexicon = LangSpell.lexicon(ctx)
            var extras = 0
            for word in LangSpell.candidates(ctx) {
                let own = counts(word.plains)
                for mode in [LangSpellMode.scramble, .memory] {
                    let model = try XCTUnwrap(LangSpell.model(ctx, word.key, mode: mode, lexicon: lexicon, using: &generator))
                    let tiles = counts(model.tiles.map { $0.plain })
                    XCTAssertTrue(inside(own, tiles), "\(pack.code) \(word.key): a letter of the word is missing")
                    let more = model.tiles.count - word.count
                    extras += more
                    XCTAssertTrue((0...(mode == .memory ? 4 : 2)).contains(more), "\(pack.code) \(word.key) \(mode)")
                    for other in lexicon.words where other.plains != word.plains && !other.plains.isEmpty {
                        let need = counts(other.plains)
                        XCTAssertFalse(inside(need, tiles) && !inside(need, own),
                                       "\(pack.code) \(word.key) \(mode): the tiles also build \(other.key)")
                    }
                }
                // Missing letter: a wrong choice never turns the word into another word.
                let gaps = try XCTUnwrap(LangSpell.model(ctx, word.key, mode: .missing, gaps: 2, lexicon: lexicon, using: &generator))
                let letterParts = gaps.parts.indices.filter { gaps.parts[$0].isLetter && !gaps.parts[$0].given }
                let taken = Set(lexicon.words.map { $0.plains })
                for (number, part) in gaps.slots.enumerated() {
                    let place = try XCTUnwrap(letterParts.firstIndex(of: part))
                    for tile in gaps.tiles where tile.slot == number && tile.plain != gaps.parts[part].plain {
                        var tried = word.plains
                        tried[place] = tile.plain
                        XCTAssertFalse(taken.contains(tried), "\(pack.code) \(word.key): a wrong choice spells another word")
                    }
                }
            }
            XCTAssertGreaterThan(extras, 0, "\(pack.code): some words get extra letters")
        }
    }

    // MARK: Which words

    func testSpellingIsThereForEveryLanguageWithWords() throws {
        XCTAssertFalse(LanguageLibrary.packs.isEmpty)
        for pack in LanguageLibrary.packs {
            let ctx = LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store, voiceLookup: { _ in nil })
            let all = LangSpell.candidates(ctx)
            XCTAssertTrue(LangSpell.feature.available(ctx), pack.code)
            XCTAssertGreaterThanOrEqual(all.count, 40, pack.code)
            XCTAssertTrue(all.allSatisfy { (2...12).contains($0.count) }, pack.code)
            // Nothing met yet: the three shortest words, as "Look and copy".
            let keys = LangSpell.sessionKeys(ctx)
            XCTAssertEqual(keys.count, 3, pack.code)
            let lengths = keys.compactMap { key in all.first { $0.key == key }?.count }
            XCTAssertEqual(lengths, lengths.sorted(), pack.code)
            XCTAssertEqual(keys.compactMap { LangSpell.spellRound(ctx, $0)?.mode }, [.copy, .copy, .copy], pack.code)
            XCTAssertEqual(LangSpell.rounds(ctx).count, 3, pack.code)
        }
        XCTAssertEqual(LangSpell.feature.id, "spell")
        XCTAssertEqual(LangSpell.feature.order, 16)
        XCTAssertNotNil(LangSpell.feature.makeRound)
    }

    func testMetWordsComeFirstShortestFirst() throws {
        let ctx = try context("en")
        // Just met (box 1): ready for review in a few minutes, so none of them is "due" yet.
        for key in ["w:rainbow", "w:sun", "w:cloud", "w:wind", "w:fog", "w:storm", "w:leafumbrella"] {
            store.place("en", key, box: 1)
        }
        let keys = LangSpell.sessionKeys(ctx)
        XCTAssertEqual(keys.count, 6)
        XCTAssertEqual(Set(keys), ["w:rainbow", "w:sun", "w:cloud", "w:wind", "w:fog", "w:storm"],
                       "the six shortest met words; no unmet word comes while six are met")
        let all = LangSpell.candidates(ctx)
        let lengths = keys.compactMap { key in all.first { $0.key == key }?.count }
        XCTAssertEqual(lengths, lengths.sorted())
        XCTAssertEqual(LangSpell.sessionKeys(ctx, size: 2).count, 2)
    }

    func testEnglishSpellingPatternIsPointedOut() throws {
        let ctx = try context("en", plus: true)
        try XCTSkipIf(ctx.plus == nil, "lang-en-plus.json is not in the bundle")
        var generator = LangRandom(seed: 21)
        let shoes = try XCTUnwrap(LangSpell.model(ctx, "w:shoes", using: &generator))
        XCTAssertEqual(shoes.pattern.sorted().map { shoes.parts[$0].t }.joined(), "sh")
        let sun = try XCTUnwrap(LangSpell.model(ctx, "w:sun", using: &generator))
        XCTAssertTrue(sun.pattern.isEmpty)
        // Missing letter: the gaps fall on the pattern first.
        let rock = try XCTUnwrap(LangSpell.model(ctx, "w:rock", mode: .missing, gaps: 2, using: &generator))
        XCTAssertEqual(rock.slots.map { rock.parts[$0].t }.joined(), "ck")
    }
}
