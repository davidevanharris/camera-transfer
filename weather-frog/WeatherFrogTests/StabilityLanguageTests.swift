import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals: things that must never crash, hang or move a lesson on twice, whatever the content.
/// Nothing here uses the microphone or a voice (every context is made with no voice), and every store
/// uses its own UserDefaults suite.
final class StabilityLanguageTests: XCTestCase {

    private struct FakeRound: LangRound {
        let key: String
        var skill: LangSkill = .l
        func body(api: LangRoundAPI) -> AnyView { AnyView(EmptyView()) }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "StabilityLanguageTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        store = LangProgressStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    private let small = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "groups": [ { "id": "weather", "en": "Weather" } ],
      "words": [
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" },
        { "id": "moon", "group": "weather", "t": "la luna", "en": "the moon", "icon": "wx:moon" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" }
      ]
    }
    """

    private func context(_ json: String) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        return LangPlusContext(pack: pack, loadsPlus: false, store: store, animalOrder: [], voiceLookup: { _ in nil })
    }

    // MARK: The round runner

    /// Two quick taps on the right tile after a miss call `finish()` twice: only one round may go by.
    func testFinishingTheSameRoundTwiceMovesOnOnce() throws {
        let ctx = try context(small)
        let model = LangRunnerModel(ctx: ctx, rounds: ["w:sun", "w:moon", "w:rain"].map { FakeRound(key: $0) })
        model.answered(.wrong)
        let api = try XCTUnwrap(model.api)
        api.finish()
        api.finish()
        XCTAssertEqual(model.index, 1)
        XCTAssertEqual(model.current?.round.key, "w:moon")
        XCTAssertFalse(model.finished)
    }

    /// A round's screen that has already gone (an old api) can never move the runner on.
    func testAnOldRoundCannotMoveTheRunnerOn() throws {
        let ctx = try context(small)
        let model = LangRunnerModel(ctx: ctx, rounds: ["w:sun", "w:moon", "w:rain"].map { FakeRound(key: $0) })
        model.answered(.wrong)
        let old = try XCTUnwrap(model.api)
        model.advance()
        XCTAssertEqual(model.index, 1)
        old.finish()
        XCTAssertEqual(model.index, 1)
    }

    /// An answer that arrives as the screen closes is saved, but nothing more is said or shown.
    func testAnAnswerAfterLeavingIsSavedButShowsNothing() throws {
        let ctx = try context(small)
        let model = LangRunnerModel(ctx: ctx, rounds: [FakeRound(key: "w:sun"), FakeRound(key: "w:moon")])
        model.leave()
        model.answered(.right)
        XCTAssertNil(model.banner)
        XCTAssertEqual(store.item("es", "w:sun").ok, 1)
        XCTAssertEqual(model.index, 0)
    }

    /// "Again" after leaving works as before.
    func testStartingAgainAfterLeavingShowsAnswersAgain() throws {
        let ctx = try context(small)
        let model = LangRunnerModel(ctx: ctx, rounds: [FakeRound(key: "w:sun")])
        model.leave()
        model.start([FakeRound(key: "w:moon")])
        model.answered(.wrong)
        XCTAssertNotNil(model.banner)
    }

    // MARK: The voice

    /// The voice's safety limit always leaves far more time than any line needs, and grows with the text.
    func testVoiceWaitLimitIsGenerous() {
        XCTAssertGreaterThanOrEqual(LangVoice.longestWait(for: "", slow: false), 20)
        let long = String(repeating: "palabra ", count: 40)
        XCTAssertGreaterThan(LangVoice.longestWait(for: long, slow: true), LangVoice.longestWait(for: long, slow: false))
        XCTAssertGreaterThan(LangVoice.longestWait(for: long, slow: false), Double(long.count) * 0.3)
    }

    /// With no voice, `sayAndWait` still returns (the lesson never waits for ever).
    func testSayAndWaitReturnsWithNoVoice() async throws {
        let ctx = try context(small)
        await ctx.sayAndWait("w:sun")
        await ctx.sayAndWait("")
    }

    // MARK: Saved data

    /// Damaged or odd saved records are read as empty or partly kept, never a crash.
    func testDamagedProgressIsReadSafely() {
        let samples: [String] = [
            "", "null", "[]", "42", "\"text\"", "{}",
            "{\"items\": null, \"days\": []}",
            "{\"items\": {\"w:sun\": {\"b\": 99, \"due\": -5, \"sk\": {\"l\": [\"x\", 1e300]}}, \"w:moon\": 7}}",
            "{\"items\": {\"w:sun\": {\"b\": 2.7, \"due\": 1.7e12, \"stars\": -4, \"top\": 900}}, \"days\": {\"2026-01-01\": {\"n\": -3}}}"
        ]
        for text in samples {
            let progress = LangProgress.decode(Data(text.utf8), lang: "es")
            XCTAssertEqual(progress.lang.isEmpty ? "es" : progress.lang, "es")
            for item in progress.items.values {
                XCTAssertTrue((0...5).contains(item.b))
                XCTAssertGreaterThanOrEqual(item.due, 0)
                XCTAssertTrue((0...3).contains(item.stars))
                XCTAssertEqual(item.sk.l.count, 2)
            }
        }
        let settings = LangSettings.decode(Data("{\"newPerDay\": -9, \"mic\": \"yes\", \"placed\": {\"es\": 3}}".utf8))
        XCTAssertFalse(settings.mic)                 // only a real "true" turns the microphone on
        XCTAssertEqual(settings.newPerDay, 0)
    }

    /// The recording made in memory copes with nothing, silence and damaged numbers.
    func testWavDataCopesWithOddSamples() {
        XCTAssertEqual(SpeechCoach.wavData(samples: [], sampleRate: 0).count, 44)
        XCTAssertEqual(SpeechCoach.wavData(samples: [0, 0, 0], sampleRate: 16_000).count, 50)
        XCTAssertEqual(SpeechCoach.wavData(samples: [.nan, .infinity, -.infinity, 2, -2], sampleRate: .nan).count, 54)
    }

    // MARK: Text maths

    func testTextHelpersCopeWithEmptyAndOddText() {
        XCTAssertEqual(LangStory.tokenIndex(starts: [], at: 3), -1)
        XCTAssertEqual(LangStory.tokenIndex(starts: [0, 4], at: -1), -1)
        XCTAssertEqual(LangPicker.capitalised(""), "")
        XCTAssertEqual(LangPicker.capitalised("¡"), "¡")
        XCTAssertEqual(LangPicker.soundDistance("", ""), 0)
        for text in ["", " ", "l'", "el", "'", "🐸", "ש", "森林", "क्ष", "e\u{301}"] {
            _ = LangSpell.spellWord(text, code: "fr")
            _ = LangSpell.articleLength(text, code: "es")
            _ = LangSpell.splitLetters(text)
        }
    }

    // MARK: Every bundled language

    /// Every feature's rounds, for every language in the app, built from the real content files.
    /// Whatever the machine-written files hold, this must finish without a crash or an endless loop.
    func testEveryLanguageBuildsItsRoundsWithoutTrouble() {
        let packs = LanguageLibrary.packs
        guard !packs.isEmpty else { return }   // no content in this test host
        for pack in packs {
            let merged = LangLevel2.merged(pack)
            let ctx = LangPlusContext(pack: merged, store: store, animalOrder: AnimalLibrary.all.map { $0.id },
                                      voiceLookup: { _ in nil })
            var keys: [String] = []
            for kind in ["w", "a", "m", "c", "s"] { keys += Array(ctx.keys(kind).prefix(20)) }
            for feature in LangPlusRegistry.available(ctx) {
                guard let make = feature.makeRound else { continue }
                for key in keys { _ = make(ctx, key) }
            }
            _ = LangSpell.rounds(ctx)
            _ = LangSounds.rounds(ctx)
            _ = LangSayIt.rounds(ctx)
            _ = LangPlacement.rounds(ctx)
            _ = LangFrogSays.rounds(ctx)
            _ = LangEars.rounds(ctx, game: .which)
            _ = LangEars.rounds(ctx, game: .same)
            _ = LangChant.chants(ctx)
            _ = LangGarden.beds(ctx)
            for book in LangStory.authored(ctx) { _ = LangStory.questions(ctx, book) }
        }
    }
}
