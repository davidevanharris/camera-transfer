import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 12: Sound Guide and Letters. Where letters are marked (accents, Russian
/// stress marks, Hebrew points), the first-letter cards for Russian and Hebrew, card order, "seen" once a
/// visit, and how "Find the letter" is planned and scored. Every test uses its own UserDefaults suite, so
/// nothing here touches the app's real saved data. No voice is used anywhere.
final class LangSoundsTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangSoundsTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        store = LangProgressStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    private func context(_ code: String, sounds: [LangPlusSound]? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguageLibrary.packs.first { $0.code == code }, "no bundled language \(code)")
        var plus = LangPlusContent()
        plus.code = code
        plus.sounds = sounds ?? []
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store, voiceLookup: { _ in nil })
    }

    private func meet(_ code: String, _ keys: [String]) {
        for key in keys { store.record(code, key, skill: .l, result: .seen) }
    }

    private func spot(_ text: String, _ letters: String) -> [String]? {
        guard let found = LangSounds.match(text, letters) else { return nil }
        XCTAssertEqual(found.before + found.match + found.after, text)
        return ["\(found.start)", "\(found.end)", found.match]
    }

    // MARK: Marking letters

    func testAccentedLettersAreTheirOwnLetters() {
        XCTAssertEqual(spot("la niña", "ñ"), ["5", "6", "ñ"])
        XCTAssertEqual(spot("nin\u{0303}a", "ñ"), ["2", "3", "n\u{0303}"], "a letter and a separate accent are one letter")
        XCTAssertEqual(spot("nin\u{0303}a", "n"), ["0", "1", "n"], "\"n\" does not find \"ñ\"")
        XCTAssertEqual(spot("el arcoíris", "i"), ["9", "10", "i"])
        XCTAssertEqual(spot("Ñandú", "ñ"), ["0", "1", "Ñ"], "capitals and small letters alike")
        XCTAssertEqual(spot("la lluvia", "LL"), ["3", "5", "ll"])
        XCTAssertEqual(spot("la chica", "tch, ch"), ["3", "5", "ch"])
        XCTAssertNil(LangSounds.match("sol", ""))
        XCTAssertNil(LangSounds.match("sol", "x"))
        XCTAssertNil(LangSounds.match("", "a"))
    }

    func testRussianStressAndHebrewPoints() {
        XCTAssertEqual(spot("со\u{0301}лнце", "о"), ["1", "2", "о\u{0301}"], "a vowel is marked with its stress mark")
        XCTAssertNil(LangSounds.match("чёрный", "е"), "ё is its own letter")
        XCTAssertEqual(spot("Шарф", "ш"), ["0", "1", "Ш"])
        let sun = "\u{05D4}\u{05B7}\u{05E9}\u{05B6}\u{05BC}\u{05C1}\u{05DE}\u{05B6}\u{05E9}\u{05C1}"
        XCTAssertEqual(LangSounds.match(sun, "\u{05E9}")?.start, 1, "the bare letter finds the letter with its points")
        XCTAssertEqual(LangSounds.match(sun, "\u{05E9}\u{05C1}")?.start, 1)
        XCTAssertEqual(LangSounds.match(sun, "\u{05E9}\u{05C1}")?.match, "\u{05E9}\u{05B6}\u{05BC}\u{05C1}")
        XCTAssertNil(LangSounds.match(sun, "\u{05E9}\u{05C2}"), "sin is not found in a word with only shin")
        XCTAssertEqual(LangSounds.firstLetter(sun)?.plain, "\u{05D4}")
        XCTAssertEqual(LangSounds.firstLetter("¡hola!")?.plain, "h")
        XCTAssertEqual(LangSounds.firstLetter("О\u{0301}блако")?.plain, "о")
        XCTAssertNil(LangSounds.firstLetter("123"))
        XCTAssertEqual(LangSounds.firstLetterMatch("  la luna")?.start, 2)
    }

    // MARK: Cards

    func testFirstLetterCardsForRussianAndHebrewWithoutPlusSounds() throws {
        for code in ["ru", "he"] {
            let ctx = try context(code)
            XCTAssertTrue(LangSounds.isNonLatin(ctx), code)
            let list = LangSounds.letterList(ctx)
            XCTAssertGreaterThanOrEqual(list.count, LangSounds.choiceCount, code)
            XCTAssertEqual(Set(list.map { $0.letter }).count, list.count, "each letter once (\(code))")
            for group in list {
                XCTAssertFalse(LangSounds.isLatin(group.letter), code)
                for word in group.words {
                    XCTAssertEqual(LangSounds.firstLetter(ctx.get(word)?.t ?? "")?.plain, group.letter, "\(code) \(word)")
                }
            }
            let cards = LangSounds.cards(ctx)
            XCTAssertEqual(cards.map { $0.letters }, list.map { $0.letter }, code)
            XCTAssertTrue(cards.allSatisfy { $0.key == nil && $0.like.isEmpty && $0.words.count <= LangSounds.maxExamples }, code)
            XCTAssertTrue(LangSounds.feature.available(ctx), code)
            // A first-letter card has no sound to save under.
            var viewed = Set<String>()
            XCTAssertFalse(LangSounds.noteViewed(ctx, try XCTUnwrap(cards.first), viewed: &viewed))
        }
        for code in ["es", "en"] {
            let ctx = try context(code)
            XCTAssertFalse(LangSounds.isNonLatin(ctx), code)
            XCTAssertTrue(LangSounds.letterList(ctx).isEmpty, code)
            XCTAssertFalse(LangSounds.feature.available(ctx), "no plus sounds and our letters: no game (\(code))")
            XCTAssertFalse(LangSounds.canPlay(ctx), code)
        }
    }

    func testCardOrderExamplesAndSeenOncePerVisit() throws {
        let sounds = [
            LangPlusSound(id: "ll", letters: "ll", like: "y in yes", words: ["w:rain", "w:star", "w:nothing", "w:rain"]),
            LangPlusSound(id: "bad", letters: "  ", like: "x", words: ["w:sun"]),
            LangPlusSound(id: "s", letters: "s", like: "s in sun", words: ["w:sun", "w:star", "w:snow", "w:storm"]),
        ]
        let ctx = try context("es", sounds: sounds)
        XCTAssertTrue(LangSounds.feature.available(ctx))
        var cards = LangSounds.cards(ctx)
        XCTAssertEqual(cards.map { $0.id }, ["ll", "s"], "an entry with no letters is left out")
        XCTAssertEqual(cards[0].key, "s:ll")
        XCTAssertEqual(cards[0].words, ["w:rain", "w:star"], "unknown and repeated words are dropped")
        XCTAssertEqual(cards[1].words, ["w:sun", "w:star", "w:snow"], "three examples at most")
        XCTAssertFalse(cards[0].met)

        meet("es", ["w:storm"])
        cards = LangSounds.cards(ctx)
        XCTAssertEqual(cards.map { $0.id }, ["s", "ll"], "a sound with a met word comes first")
        XCTAssertEqual(cards[0].words, ["w:storm", "w:sun", "w:star"], "the met word leads its examples")
        XCTAssertTrue(cards[0].met)

        var viewed = Set<String>()
        XCTAssertTrue(LangSounds.noteViewed(ctx, cards[0], viewed: &viewed))
        XCTAssertFalse(LangSounds.noteViewed(ctx, cards[0], viewed: &viewed), "once in a visit")
        let item = store.item("es", "s:s")
        XCTAssertEqual(item.b, 1)
        XCTAssertEqual(item.seen, 1)
        XCTAssertEqual(item.n, 0, "looking is never scored")
        XCTAssertFalse(LangSounds.canPlay(ctx), "no letter game for a language in our letters")
        XCTAssertNil(LangSounds.lentRound(ctx, "s:s"))
    }

    // MARK: Find the letter

    func testLetterGamePlanUsesOnlyMetWordsAndThreeLetters() throws {
        let ctx = try context("ru", sounds: [LangPlusSound(id: "s", letters: "с", like: "s in sun", words: ["w:sun"])])
        XCTAssertFalse(LangSounds.canPlay(ctx), "nothing met yet")
        XCTAssertTrue(LangSounds.plan(ctx).isEmpty)
        XCTAssertNil(LangSounds.lentRound(ctx, "s:s"))

        let met = ["w:sun", "w:moon", "w:star", "w:cloud"]
        meet("ru", met)
        XCTAssertTrue(LangSounds.canPlay(ctx))
        let letters = Set(LangSounds.letterList(ctx).map { $0.letter })
        let plan = LangSounds.plan(ctx)
        XCTAssertEqual(plan.count, 4, "one round for each met word, never one twice")
        XCTAssertEqual(Set(plan.map { $0.word }), Set(met))
        for step in plan {
            XCTAssertEqual(step.choices.count, LangSounds.choiceCount)
            XCTAssertEqual(Set(step.choices).count, LangSounds.choiceCount)
            XCTAssertTrue(step.choices.contains(step.letter))
            XCTAssertTrue(Set(step.choices).isSubset(of: letters))
            XCTAssertEqual(step.key, step.letter == "с" ? "s:s" : nil, "saved only under a sound the plus file has")
        }
        // Different letters first: со́лнце and звезда́ / луна́ / о́блако start with four different letters.
        XCTAssertEqual(Set(plan.map { $0.letter }).count, 4)
        XCTAssertEqual(LangSounds.plan(ctx, rounds: 2).count, 2)
        XCTAssertTrue(LangSounds.plan(ctx, rounds: 0).isEmpty)

        let lent = try XCTUnwrap(LangSounds.lentRound(ctx, "s:s"))
        XCTAssertEqual(lent.word, "w:sun")
        XCTAssertEqual(lent.key, "s:s")
        XCTAssertTrue(lent.scored)
        XCTAssertEqual(lent.skill, .r)
        XCTAssertNil(LangSounds.lentRound(ctx, "w:sun"))
        XCTAssertNil(LangSounds.lentRound(ctx, "s:none"))
    }

    func testHebrewSoundKeyPrefersTheEntryWithMoreSigns() throws {
        let ctx = try context("he", sounds: [
            LangPlusSound(id: "shin", letters: "\u{05E9}\u{05C1}", like: "sh"),
            LangPlusSound(id: "sh", letters: "\u{05E9}", like: "s or sh"),
            LangPlusSound(id: "sin", letters: "\u{05E9}\u{05C2}", like: "s"),
        ])
        let black = "\u{05E9}\u{05B8}\u{05C1}\u{05D7}\u{05B9}\u{05E8}"
        XCTAssertEqual(LangSounds.soundKey(ctx, for: try XCTUnwrap(LangSounds.firstLetter(black))), "s:shin")
        XCTAssertEqual(LangSounds.soundKey(ctx, for: try XCTUnwrap(LangSounds.firstLetter("\u{05E9}"))), "s:sh")
        XCTAssertNil(LangSounds.soundKey(ctx, for: try XCTUnwrap(LangSounds.firstLetter("\u{05DC}"))))
        // Plus sounds take the place of the first-letter cards.
        XCTAssertEqual(LangSounds.cards(ctx).map { $0.id }, ["shin", "sh", "sin"])
    }

    func testScoredRoundWrongThenRightIsSavedOnceAsWrong() throws {
        let ctx = try context("ru", sounds: [LangPlusSound(id: "s", letters: "с", like: "s in sun", words: ["w:sun"])])
        meet("ru", ["w:sun", "w:moon", "w:star"])
        let step = LangSoundsStep(word: "w:sun", letter: "с", key: "s:s", choices: ["л", "с", "з"])
        let round = try XCTUnwrap(LangSounds.round(ctx, step))
        let model = LangRunnerModel(ctx: ctx, rounds: [round])
        let api = try XCTUnwrap(model.api)
        let state = LangSoundsLetterState(round: round, api: api)
        XCTAssertFalse(state.showsAnswer)
        XCTAssertTrue(state.tap("л"), "a miss wobbles")
        XCTAssertEqual(api.result, .wrong)
        XCTAssertTrue(state.showsAnswer, "the right letter is shown")
        XCTAssertTrue(state.faded.contains("л"))
        state.tap("з")
        state.tap("с")   // on to the next round (the missed one comes back, not saved again)
        let item = store.item("ru", "s:s")
        XCTAssertEqual(item.n, 1)
        XCTAssertEqual(item.ok, 0)
        XCTAssertEqual(item.lapses, 1)
        XCTAssertEqual(item.b, 1, "never below box 1")
        XCTAssertEqual(store.item("ru", "w:sun").n, 0, "the word itself is not scored")
    }

    func testScoredRoundRightFirstTimeAndUnscoredRound() throws {
        let ctx = try context("ru", sounds: [LangPlusSound(id: "s", letters: "с", like: "s in sun", words: ["w:sun"])])
        meet("ru", ["w:sun", "w:moon", "w:star"])
        let scored = try XCTUnwrap(LangSounds.round(ctx, LangSoundsStep(word: "w:sun", letter: "с", key: "s:s", choices: ["с", "л", "з"])))
        let free = try XCTUnwrap(LangSounds.round(ctx, LangSoundsStep(word: "w:moon", letter: "л", key: nil, choices: ["з", "л", "с"])))
        XCTAssertFalse(free.scored)
        XCTAssertNil(LangSounds.round(ctx, LangSoundsStep(word: "w:moon", letter: "л", key: nil, choices: ["з", "с"])),
                     "the right letter must be among the choices")
        XCTAssertNil(LangSounds.round(ctx, LangSoundsStep(word: "w:nothing", letter: "л", key: nil, choices: ["з", "л", "с"])))

        let model = LangRunnerModel(ctx: ctx, rounds: [scored, free])
        let first = LangSoundsLetterState(round: scored, api: try XCTUnwrap(model.api))
        XCTAssertFalse(first.tap("с"))
        XCTAssertEqual(store.item("ru", "s:s").ok, 1)
        model.advance()

        let second = LangSoundsLetterState(round: free, api: try XCTUnwrap(model.api))
        XCTAssertTrue(second.tap("з"))
        XCTAssertNil(second.api.result, "a miss in a round that is not scored saves nothing")
        XCTAssertTrue(second.showsAnswer)
        second.next()
        XCTAssertNil(second.api.result, "\"Next\" waits until the letter is found")
        XCTAssertFalse(second.tap("л"))
        XCTAssertTrue(second.found)
        second.next()
        let moon = store.item("ru", "w:moon")
        XCTAssertEqual(moon.n, 0, "never scored: only noted as looked at")
        XCTAssertEqual(moon.lapses, 0)
        XCTAssertTrue(model.finished)
    }
}
