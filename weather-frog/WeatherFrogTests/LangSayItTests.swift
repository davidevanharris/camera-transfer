import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 4: Say It (the speaking ladder). Every test uses its own UserDefaults
/// suite, a clock it controls and a pretend "listen" function, so the microphone is never opened and
/// nothing here touches the app's real saved data.
final class LangSayItTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    /// A pretend speaking helper: gives the stars in `stars` for each try in turn (the last one repeats).
    private final class Script {
        var mode: LangSpeechMode
        var stars: [Int]
        var calls = 0

        init(_ mode: LangSpeechMode, _ stars: [Int]) {
            self.mode = mode
            self.stars = stars
        }

        func attempt(_ text: String) async -> LangSpeechAttempt {
            let given = stars[min(calls, stars.count - 1)]
            calls += 1
            return LangSpeechAttempt(mode: mode, stars: given, heard: "SECRETWORD")
        }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangSayItTests-" + UUID().uuidString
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

    private func savedText(_ code: String) -> String {
        guard let data = defaults.data(forKey: "langProgress.v1." + code) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" }
      },
      "groups": [
        { "id": "weather", "en": "Weather" }, { "id": "colours", "en": "Colours" }, { "id": "nature", "en": "Nature" }
      ],
      "words": [
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "say": "el SOL", "icon": "wx:sun" },
        { "id": "moon", "group": "weather", "t": "la luna", "en": "the moon", "icon": "wx:moon" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" },
        { "id": "red", "group": "colours", "t": "rojo", "en": "red", "icon": "swatch:#ff0000" },
        { "id": "blue", "group": "colours", "t": "azul", "en": "blue", "icon": "swatch:#0000ff" },
        { "id": "salt", "group": "nature", "t": "la sal", "en": "the salt" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [
        { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." }
      ]
    }
    """

    /// A context with no voice and no speaking helper, as on a device without a Spanish voice.
    private func context() throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(spanish.utf8)))
        return LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store,
                               animalOrder: ["golden"], voiceLookup: { _ in nil })
    }

    private func ladder(_ ctx: LangPlusContext, _ key: String = "w:sun", voice: Bool = true,
                        script: Script) -> LangSayItModel {
        LangSayItModel(ctx: ctx, key: key, hasVoice: voice, mode: script.mode,
                       listen: { text in await script.attempt(text) })
    }

    // MARK: Which steps

    func testStepsForEveryMode() {
        XCTAssertEqual(LangSayIt.steps(hasVoice: true, mode: .asr, hasPicture: true), [.listen, .shadow, .alone, .name])
        XCTAssertEqual(LangSayIt.steps(hasVoice: true, mode: .compare, hasPicture: true), [.listen, .shadow, .alone, .name])
        // A word with no picture has no "name the picture" step.
        XCTAssertEqual(LangSayIt.steps(hasVoice: true, mode: .asr, hasPicture: false), [.listen, .shadow, .alone])
        // The microphone is off: listen, say along, say it out loud.
        XCTAssertEqual(LangSayIt.steps(hasVoice: true, mode: .off, hasPicture: true), [.listen, .shadow, .aloud])
        // No voice (Belize Kriol): read the sound guide with a grown-up, record, hear yourself.
        XCTAssertEqual(LangSayIt.steps(hasVoice: false, mode: .compare, hasPicture: true), [.guide, .record])
        XCTAssertEqual(LangSayIt.steps(hasVoice: false, mode: .asr, hasPicture: true), [.guide, .record])
        XCTAssertEqual(LangSayIt.steps(hasVoice: false, mode: .off, hasPicture: true), [.guide, .aloud])
        XCTAssertTrue(LangSayIt.Step.alone.isSpeaking)
        XCTAssertTrue(LangSayIt.Step.name.isSpeaking)
        XCTAssertTrue(LangSayIt.Step.record.isSpeaking)
        XCTAssertFalse(LangSayIt.Step.shadow.isSpeaking)
        XCTAssertFalse(LangSayIt.Step.aloud.isSpeaking)
    }

    func testAContextWithNoVoiceAndNoHelperGetsTheGuideAndSayItOutLoud() throws {
        let ctx = try context()
        XCTAssertEqual(LangSayIt.mode(ctx), .off)
        let model = LangSayItModel(ctx: ctx, key: "w:sun")
        XCTAssertFalse(model.hasVoice)
        XCTAssertEqual(model.steps, [.guide, .aloud])
        XCTAssertFalse(model.canTry)
        XCTAssertFalse(model.showsMicrophone)
    }

    func testFeedbackWordsAreKind() {
        XCTAssertEqual(LangSayIt.feedback(stars: 3), "The animal understood you!")
        XCTAssertEqual(LangSayIt.feedback(stars: 2), "So close. Listen once more.")
        XCTAssertEqual(LangSayIt.feedback(stars: 1), "I heard you! Let's listen again.")
        XCTAssertEqual(LangSayIt.feedback(stars: 0), "I didn't catch that. Try a bit louder?")
        for stars in 0...3 {
            let words = LangSayIt.feedback(stars: stars).lowercased()
            XCTAssertFalse(words.contains("wrong"))
            XCTAssertFalse(words.contains("score"))
        }
    }

    // MARK: The queue and the feature

    func testQueueTakesReadyItemsFirstThenTheBestKnown() throws {
        let ctx = try context()
        XCTAssertEqual(LangSayIt.queue(ctx), [])
        XCTAssertFalse(LangSayIt.feature.available(ctx))

        clock.now = date(2026, 12, 20, 10, 0)
        store.place("es", "w:rain", box: 3)      // ready on 23 December
        clock.now = date(2026, 12, 21, 10, 0)
        store.place("es", "w:sun", box: 2)       // ready on 22 December: waiting longest
        clock.now = date(2026, 12, 24, 10, 0)
        store.place("es", "w:moon", box: 5)      // not ready yet
        store.place("es", "w:red", box: 3)
        store.place("es", "a:golden", box: 2)
        store.place("es", "m:sunny", box: 2)
        store.record("es", "w:blue", skill: .l, result: .seen)   // box 1: not yet a sprout

        XCTAssertEqual(LangSayIt.queue(ctx), ["w:sun", "w:rain", "w:moon", "w:red", "a:golden"])
        XCTAssertEqual(LangSayIt.queue(ctx, limit: 10), ["w:sun", "w:rain", "w:moon", "w:red", "a:golden", "m:sunny"])
        XCTAssertEqual(LangSayIt.queue(ctx, limit: 1), ["w:sun"])
        XCTAssertTrue(LangSayIt.feature.available(ctx))
        XCTAssertEqual(LangSayIt.rounds(ctx).map { $0.key }, ["w:sun", "w:rain", "w:moon", "w:red", "a:golden"])
    }

    func testFeatureDescribesItselfAndLendsARound() throws {
        let ctx = try context()
        let feature = LangSayIt.feature
        XCTAssertEqual(feature.id, "sayit")
        XCTAssertEqual(feature.title, "Say it")
        XCTAssertEqual(feature.order, 4)
        XCTAssertNotEqual(LanguageIcon.parse(feature.icon), .letter)
        let make = try XCTUnwrap(feature.makeRound)
        let round = try XCTUnwrap(make(ctx, "w:sun"))
        XCTAssertEqual(round.key, "w:sun")
        XCTAssertEqual(round.skill, .s)
        XCTAssertNil(make(ctx, "w:nothing"))
    }

    // MARK: Stars go to the store

    @MainActor
    func testStarsAreSavedThroughRecordSpeakAndTheBestIsKept() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.asr, [1, 2, 3])
        let model = ladder(ctx, script: script)
        XCTAssertEqual(model.steps, [.listen, .shadow, .alone, .name])

        model.next()                                   // listen: "seen"
        model.next()                                   // shadow: "seen"
        XCTAssertEqual(model.step, .alone)
        XCTAssertEqual(store.item("es", "w:sun").seen, 2)
        XCTAssertTrue(model.showsMicrophone)
        XCTAssertTrue(model.showsSkip)
        XCTAssertNil(model.feedback)

        await model.tryNow()
        XCTAssertEqual(model.lastStars, 1)
        XCTAssertEqual(model.best, 1)
        XCTAssertEqual(model.feedback, "I heard you! Let's listen again.")
        XCTAssertTrue(model.showsStars)
        XCTAssertTrue(model.showsMicrophone)
        XCTAssertTrue(model.showsNext)
        XCTAssertFalse(model.showsSkip)
        var item = store.item("es", "w:sun")
        XCTAssertEqual(item.stars, 1)
        XCTAssertEqual(item.seen, 3, "one star is saved as 'seen'")
        XCTAssertEqual(item.n, 0)

        await model.tryNow()
        XCTAssertEqual(model.feedback, "So close. Listen once more.")
        item = store.item("es", "w:sun")
        XCTAssertEqual(item.stars, 2)
        XCTAssertEqual(item.n, 1, "two stars are saved as 'helped'")
        XCTAssertEqual(item.sk.s, [0, 1])

        await model.tryNow()
        XCTAssertEqual(model.feedback, "The animal understood you!")
        XCTAssertEqual(model.best, 3)
        XCTAssertFalse(model.showsMicrophone, "three stars: nothing more to try on this step")
        item = store.item("es", "w:sun")
        XCTAssertEqual(item.stars, 3)
        XCTAssertEqual(item.n, 2)
        XCTAssertEqual(item.ok, 1, "three stars are saved as 'right'")
        XCTAssertEqual(item.sk.s, [1, 2])
        XCTAssertEqual(item.lapses, 0)
        XCTAssertEqual(item.b, 2)
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.spk, 3)

        // A fourth try on the same step does nothing.
        await model.tryNow()
        XCTAssertEqual(script.calls, 3)
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.spk, 3)

        // The next step has its own tries; leaving it ends the ladder.
        var finished = 0
        model.onFinished = { finished += 1 }
        model.next()
        XCTAssertEqual(model.step, .name)
        XCTAssertEqual(model.tries, 0)
        XCTAssertEqual(model.best, -1)
        await model.tryNow()
        XCTAssertEqual(script.calls, 4)
        model.next()
        XCTAssertTrue(model.finished)
        XCTAssertNil(model.step)
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(store.item("es", "w:sun").seen, 3, "a speaking step saves nothing but its tries")

        // What the device thought it heard is never kept.
        XCTAssertFalse(savedText("es").contains("SECRETWORD"))
    }

    @MainActor
    func testNoMoreThanThreeTriesOnAStepAndAQuietTryIsNeverWrong() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.asr, [0])
        let model = ladder(ctx, script: script)
        model.next()
        model.next()
        for _ in 0..<5 { await model.tryNow() }
        XCTAssertEqual(script.calls, LangSayIt.maxTries)
        XCTAssertEqual(model.tries, 3)
        XCTAssertEqual(model.best, 0)
        XCTAssertEqual(model.feedback, "I didn't catch that. Try a bit louder?")
        XCTAssertFalse(model.showsMicrophone)
        XCTAssertTrue(model.showsNext)
        let item = store.item("es", "w:sun")
        XCTAssertEqual(item.stars, 0)
        XCTAssertEqual(item.lapses, 0)
        XCTAssertEqual(item.n, 0)
        XCTAssertEqual(item.b, 2)
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.spk, 3)
    }

    @MainActor
    func testCompareModeNeverGivesMoreThanOneStarAndTheChildDecides() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.compare, [3])
        let model = ladder(ctx, script: script)
        model.next()
        model.next()
        await model.tryNow()
        XCTAssertEqual(model.lastStars, 1)
        XCTAssertEqual(store.item("es", "w:sun").stars, 1)
        XCTAssertEqual(model.feedback, "I heard you!")
        XCTAssertTrue(model.selfJudging)
        XCTAssertFalse(model.showsStars, "no stars are shown when the device cannot listen for the word")
        XCTAssertFalse(model.showsMicrophone)
        XCTAssertFalse(model.showsNext)
        XCTAssertTrue(model.canTry, "'One more try' is still there")
        await model.tryNow()
        await model.tryNow()
        XCTAssertFalse(model.triesLeft)
        XCTAssertFalse(model.canTry)
        XCTAssertEqual(script.calls, 3)
        XCTAssertEqual(store.item("es", "w:sun").n, 0, "one star is 'seen'")

        // Nothing heard: kind words, and the microphone again.
        model.next()
        script.stars = [0]
        await model.tryNow()
        XCTAssertFalse(model.selfJudging)
        XCTAssertEqual(model.feedback, "I didn't catch that. Try a bit louder?")
        XCTAssertTrue(model.showsMicrophone)
        XCTAssertTrue(model.showsSkip)
    }

    @MainActor
    func testNoVoiceRecordsAndListensWithoutAModel() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.compare, [1])
        let model = ladder(ctx, voice: false, script: script)
        XCTAssertEqual(model.steps, [.guide, .record])
        model.next()
        XCTAssertEqual(store.item("es", "w:sun").seen, 1)
        await model.tryNow()
        XCTAssertTrue(model.selfJudging)
        XCTAssertEqual(store.item("es", "w:sun").stars, 1)
        model.next()
        XCTAssertTrue(model.finished)
    }

    // MARK: Microphone off or refused

    @MainActor
    func testMicrophoneOffNeverListens() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.off, [3])
        let model = ladder(ctx, script: script)
        XCTAssertEqual(model.steps, [.listen, .shadow, .aloud])
        model.next()
        model.next()
        XCTAssertEqual(model.step, .aloud)
        XCTAssertFalse(model.showsMicrophone)
        XCTAssertTrue(model.showsSkip)
        await model.tryNow()
        XCTAssertEqual(script.calls, 0)
        model.next()                                   // "I said it"
        XCTAssertTrue(model.finished)
        let item = store.item("es", "w:sun")
        XCTAssertEqual(item.seen, 3)
        XCTAssertEqual(item.stars, 0)
        XCTAssertEqual(store.load("es").days["2026-12-24"]?.spk ?? 0, 0, "no speaking try was counted")
    }

    @MainActor
    func testARefusedMicrophoneFallsBackToSayingItOutLoud() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.asr, [3])
        let model = ladder(ctx, script: script)
        model.next()
        model.next()
        let before = savedText("es")
        script.mode = .off                             // the system said no
        await model.tryNow()
        XCTAssertTrue(model.microphoneRefused)
        XCTAssertEqual(model.steps, [.listen, .shadow, .aloud])
        XCTAssertEqual(model.step, .aloud)
        XCTAssertEqual(model.tries, 0)
        XCTAssertEqual(savedText("es"), before, "a try that never happened saves nothing")
    }

    // MARK: Skip

    @MainActor
    func testSkipLeavesTheStoreUnchanged() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let script = Script(.asr, [3])
        let model = ladder(ctx, script: script)
        model.next()                                   // listening has no skip: it is saved as "seen"
        let before = savedText("es")
        XCTAssertFalse(before.isEmpty)
        XCTAssertTrue(model.showsSkip)
        model.skip()                                   // shadow
        model.skip()                                   // alone
        model.skip()                                   // name
        XCTAssertTrue(model.finished)
        XCTAssertEqual(script.calls, 0)
        XCTAssertEqual(savedText("es"), before)
        model.skip()                                   // nothing happens after the end
        XCTAssertEqual(savedText("es"), before)
    }

    // MARK: Under the round runner

    func testUnderTheRunnerTheFirstSeenIsSavedOnceByTheRunner() throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let runner = LangRunnerModel(ctx: ctx, rounds: [LangSayItRound(key: "w:sun")])
        let api = try XCTUnwrap(runner.api)
        let model = LangSayItModel(ctx: ctx, key: "w:sun", hasVoice: true, mode: .off, defersFirstSeen: true)
        model.onFinished = { api.answer(.seen) }
        model.next()                                   // listen: left to the runner
        XCTAssertEqual(store.item("es", "w:sun").seen, 0)
        model.next()                                   // shadow
        XCTAssertEqual(store.item("es", "w:sun").seen, 1)
        model.next()                                   // "I said it", then the runner's own "seen"
        XCTAssertEqual(store.item("es", "w:sun").seen, 3)
        XCTAssertTrue(runner.finished)
        XCTAssertEqual(runner.practised, ["w:sun"])
        let item = store.item("es", "w:sun")
        XCTAssertEqual(item.b, 2)
        XCTAssertEqual(item.n, 0)
    }
}
