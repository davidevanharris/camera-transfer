import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 11: Chat with an Animal. The script builder, the quiet gap that only
/// ever gets longer, both ways of answering and what each saves, the name turn (the child's name is never
/// asked for), and the short chat without the plus file. Every test uses its own UserDefaults suite, a clock
/// it controls and made-up language files; no device voice and no microphone are used.
final class LangChatTests: XCTestCase {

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
        suiteName = "LangChatTests-" + UUID().uuidString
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
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" }
      },
      "groups": [
        { "id": "weather", "en": "Weather" }, { "id": "actions", "en": "Actions" },
        { "id": "numbers", "en": "Numbers" }, { "id": "hello", "en": "Hello" }
      ],
      "words": [
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "dots:5" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "dots:6" },
        { "id": "coat", "group": "weather", "t": "un abrigo", "en": "a coat" },
        { "id": "hops", "group": "actions", "t": "salta", "en": "hops", "icon": "dots:7" },
        { "id": "one", "group": "numbers", "t": "uno", "en": "one", "icon": "dots:1" },
        { "id": "two", "group": "numbers", "t": "dos", "en": "two", "icon": "dots:2" },
        { "id": "hi", "group": "hello", "t": "hola", "en": "hello", "icon": "dots:9" },
        { "id": "bye", "group": "hello", "t": "adiós", "en": "goodbye", "icon": "dots:10" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [
        { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." },
        { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" }
      ]
    }
    """

    private let plusJSON = """
    {
      "version": 1, "code": "es",
      "praise": [ { "t": "¡Genial!", "en": "Great!" } ],
      "prompts": {
        "howAreYou": { "t": "¿Cómo estás?", "en": "How are you?" },
        "imFine": { "t": "Estoy bien, gracias.", "en": "I'm fine, thank you." },
        "whatIsIt": { "t": "¿Qué es?", "en": "What is it?" },
        "isIt": { "t": "¿Es {word}?", "en": "Is it {word}?" },
        "yes": { "t": "Sí.", "en": "Yes." },
        "no": { "t": "No.", "en": "No." },
        "whatsYourName": { "t": "¿Cómo te llamas?", "en": "What is your name?" },
        "myNameIs": { "t": "Me llamo {name}.", "en": "My name is {name}." }
      }
    }
    """

    private func context(_ json: String? = nil, withPlus: Bool = true) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data((json ?? spanish).utf8)))
        let plus = withPlus ? try XCTUnwrap(LangPlusContent.decode(Data(plusJSON.utf8))) : nil
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store, animalsToday: ["golden"],
                               animalOrder: ["golden"], voiceLookup: { _ in nil })
    }

    /// A script whose choices are all fixed: `chance` for every coin, `other` for every second bubble.
    private func script(_ ctx: LangPlusContext, chance: Double = 0, other: String? = "w:two") -> [LangChatTurn] {
        LangChat.script(ctx, chance: { chance }, other: { key in key == other ? "w:one" : other })
    }

    // MARK: The script

    func testScriptWhenNothingIsMetYet() throws {
        let ctx = try context()
        XCTAssertTrue(LangChat.feature.available(ctx))
        XCTAssertEqual(LangChat.feature.id, "chat")
        XCTAssertEqual(LangChat.feature.order, 11)
        let turns = script(ctx)
        // Hello, one friendly question, goodbye. A word never met is not asked about.
        XCTAssertEqual(turns.map { $0.kind }, [.greet, .how, .bye])
        XCTAssertEqual(turns.map { $0.mode }, [.bubbles, .say, .bubbles])
        XCTAssertEqual(turns[0].key, "w:hi")
        XCTAssertEqual(turns[0].right, "w:hi")
        XCTAssertEqual(Set(turns[0].bubbles.map { $0.id }), ["w:hi", "w:bye"])
        XCTAssertEqual(turns[1].ask?.t, "¿Cómo estás?")
        XCTAssertEqual(turns[1].answer.t, "Estoy bien, gracias.")
        XCTAssertNil(turns[1].key)
        XCTAssertNil(turns[1].speakKey)
        XCTAssertEqual(turns[2].key, "w:bye")
    }

    func testNameTurnUsesTheAnimalsOwnName() throws {
        let ctx = try context()
        let turns = script(ctx, chance: 0.9)
        XCTAssertEqual(turns.map { $0.kind }, [.greet, .name, .bye])
        let name = turns[1]
        XCTAssertEqual(name.ask?.t, "¿Cómo te llamas?")
        XCTAssertEqual(name.answer.t, "Me llamo Rana.")
        XCTAssertEqual(name.answer.en, "My name is Golden frog.")
        XCTAssertNil(name.key)
        XCTAssertFalse(name.listen, "the microphone is never used for the name turn")
        XCTAssertEqual(name.mode, .say)
    }

    func testWhatTurnsAskOnlyNamesOfThingsTheChildKnows() throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        store.place("es", "w:rain", box: 3)
        store.place("es", "w:hops", box: 5)   // an action: never "What is it?"
        store.place("es", "w:coat", box: 5)   // no picture: never asked
        XCTAssertEqual(LangChat.whatKeys(ctx, count: 5), ["w:rain", "w:sun"], "best known first when nothing is due")
        clock.now = clock.now.addingTimeInterval(2 * 86_400)
        XCTAssertEqual(LangChat.whatKeys(ctx, count: 2).first, "w:sun", "the one ready for review comes first")

        let turns = script(ctx)
        XCTAssertEqual(turns.map { $0.kind }, [.greet, .how, .what, .isit, .bye])
        let what = turns[2]
        XCTAssertEqual(what.key, "w:sun")
        XCTAssertEqual(what.speakKey, "w:sun")
        XCTAssertEqual(what.picture, "w:sun")
        XCTAssertEqual(what.ask?.t, "¿Qué es?")
        XCTAssertEqual(what.answer.t, "el sol")
        XCTAssertEqual(what.mode, .bubbles, "below level 3 the child taps a bubble")
        let isIt = turns[3]
        XCTAssertEqual(isIt.key, "w:rain")
        XCTAssertNil(isIt.speakKey)
        XCTAssertEqual(isIt.ask?.t, "¿Es la lluvia?")
        XCTAssertEqual(isIt.answer.t, "Sí.")
        XCTAssertEqual(isIt.right, "yes")
        XCTAssertEqual(isIt.bubbles.map { $0.id }, ["yes", "no"])
        XCTAssertEqual(isIt.mode, .say, "from level 3 the child says it")

        let noTurn = try XCTUnwrap(script(ctx, chance: 0.9).first { $0.kind == .isit })
        XCTAssertEqual(noTurn.answer.t, "No.")
        XCTAssertEqual(noTurn.then, "w:rain", "after \"No.\" the animal says the word itself")
        XCTAssertEqual(noTurn.right, "no")
    }

    func testShortChatWithoutThePlusFile() throws {
        let ctx = try context(withPlus: false)
        store.place("es", "w:sun", box: 3)
        let turns = script(ctx)
        XCTAssertEqual(turns.map { $0.kind }, [.greet, .show, .bye])
        XCTAssertNil(turns[1].ask, "\"What is it?\" becomes a picture and a wait")
        XCTAssertEqual(turns[1].picture, "w:sun")
        XCTAssertEqual(turns[1].answer.t, "el sol")

        // No hello words: no tile and no script.
        let bare = spanish.replacingOccurrences(of: "\"group\": \"hello\"", with: "\"group\": \"numbers\"")
        let none = try context(bare, withPlus: false)
        XCTAssertFalse(LangChat.feature.available(none))
        XCTAssertTrue(LangChat.script(none).isEmpty)
    }

    // MARK: The gap

    func testGapGrowsAndEndsWithoutMarkingAnything() throws {
        let ctx = try context()
        let how = script(ctx).filter { $0.kind == .how }
        let model = LangChatModel(ctx: ctx, turns: how, gap: 100, mode: .off, now: { self.clock.now })
        model.begin()
        model.asked()
        XCTAssertEqual(model.phase, .waiting)
        XCTAssertEqual(model.gapLength, 100)
        XCTAssertFalse(model.listening)
        model.moreTime()
        model.moreTime()
        XCTAssertEqual(model.gapLength, 300, "\"More time\" adds a gap each time")
        model.gapEnded()
        XCTAssertEqual(model.phase, .answering)
        XCTAssertEqual(model.shown.last?.side, .model)
        XCTAssertEqual(model.shown.last?.line?.t, "Estoy bien, gracias.")
        model.answered()
        XCTAssertEqual(model.phase, .check)
        XCTAssertEqual(store.summary("es", keys: ["w:hi"]).today.n, 0, "nothing is scored when the gap ends")

        XCTAssertEqual(LangChatGapDots.full(elapsed: 0, length: 4), 0)
        XCTAssertEqual(LangChatGapDots.full(elapsed: 1.4, length: 4), 1)
        XCTAssertEqual(LangChatGapDots.full(elapsed: 9, length: 4), 3)
        XCTAssertEqual(LangChatGapDots.full(elapsed: 1, length: 0), 3)
    }

    // MARK: Answering

    func testBubblesSaveListeningOnceAndWrongIsKind() throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 2)
        let turns = script(ctx).filter { $0.kind == .greet || $0.kind == .what || $0.kind == .bye }
        XCTAssertEqual(turns.map { $0.mode }, [.bubbles, .bubbles, .bubbles])
        let model = LangChatModel(ctx: ctx, turns: turns, gap: 100, mode: .off, now: { self.clock.now })
        model.begin()
        model.asked()
        XCTAssertEqual(model.phase, .bubbles)
        model.tap("w:hi")
        XCTAssertEqual(model.result, .right)
        XCTAssertEqual(model.kindLine?.t, "¡Genial!")
        XCTAssertEqual(store.item("es", "w:hi").sk.l, [1, 1])
        model.answered()
        XCTAssertEqual(model.phase, .done)
        model.next()

        // A wrong tap first: nothing saved on the tap itself, the almost line, then "wrong" once.
        model.asked()
        model.tap("w:two")
        XCTAssertEqual(model.missed, "w:two")
        XCTAssertNil(model.result)
        XCTAssertEqual(model.kindLine?.t, "¡Casi! Es el sol.")
        model.tap("w:two")
        model.tap("w:sun")
        XCTAssertEqual(model.result, .wrong)
        let sun = store.item("es", "w:sun")
        XCTAssertEqual(sun.b, 1, "never more than one box down")
        XCTAssertEqual(sun.lapses, 1)
        XCTAssertEqual(sun.sk.l, [0, 1])
        model.tap("w:sun")
        XCTAssertEqual(store.item("es", "w:sun").n, 1, "a turn is saved once")
        model.answered()
        model.next()

        // A peek at the English first: the right answer is "helped".
        model.asked()
        XCTAssertTrue(model.canPeek)
        model.peek()
        XCTAssertTrue(model.showsEnglish)
        model.tap("w:bye")
        XCTAssertEqual(model.result, .helped)
        model.answered()
        model.next()
        XCTAssertEqual(model.phase, .ended)
    }

    func testSayItWithoutListeningIsSavedAsSeenOnce() throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 3)
        let what = script(ctx).filter { $0.kind == .what || $0.kind == .show }
        XCTAssertEqual(what.first?.mode, .say)
        let model = LangChatModel(ctx: ctx, turns: what, gap: 100, mode: .off, now: { self.clock.now })
        model.begin()
        model.asked()
        model.gapEnded()
        model.answered()
        XCTAssertEqual(model.phase, .check)
        model.sayNow()
        XCTAssertEqual(model.phase, .sayNow)
        let item = store.item("es", "w:sun")
        XCTAssertEqual(item.seen, 1)
        XCTAssertEqual(item.n, 0, "\"Did you say it?\" never scores")
        XCTAssertEqual(item.b, 3)
        model.saidIt()
        XCTAssertEqual(store.item("es", "w:sun").seen, 1, "saved once")
        XCTAssertEqual(model.phase, .ended)
    }

    @MainActor
    func testListeningGivesStarsAndNeverListensForTheName() async throws {
        let ctx = try context()
        store.place("es", "w:sun", box: 3)
        var asked: [String] = []
        let what = try XCTUnwrap(script(ctx).first { $0.kind == .what })
        let name = try XCTUnwrap(script(ctx, chance: 0.9).first { $0.kind == .name })
        let model = LangChatModel(ctx: ctx, turns: [what, name], gap: 100, mode: .asr,
                                  listen: { text in asked.append(text); return LangSpeechAttempt(mode: .asr, stars: 3, heard: "SECRETWORD") },
                                  now: { self.clock.now })
        model.begin()
        model.asked()
        XCTAssertTrue(model.listening)
        await model.hear()
        model.answered()   // (the voice-less "finished" call may already have done this; it runs once either way)
        XCTAssertEqual(model.stars, 3)
        XCTAssertEqual(model.note, LangChat.understood)
        XCTAssertEqual(store.item("es", "w:sun").stars, 3)
        XCTAssertEqual(store.item("es", "w:sun").sk.s, [1, 1])
        XCTAssertEqual(asked, ["w:sun"])
        model.next()

        XCTAssertEqual(model.turn?.kind, .name)
        model.asked()
        XCTAssertFalse(model.listening, "the name turn never listens")
        await model.hear()
        XCTAssertEqual(asked.count, 1)
        model.gapEnded()
        model.answered()
        XCTAssertEqual(model.phase, .check)
        XCTAssertFalse(model.shown.contains { ($0.line?.t ?? "").contains("SECRETWORD") }, "what was heard is never shown")
        let saved = defaults.dictionaryRepresentation().values.compactMap { $0 as? Data }.compactMap { String(data: $0, encoding: .utf8) }
        XCTAssertFalse(saved.contains { $0.contains("SECRETWORD") }, "what was heard is never kept")
        model.saidYes()
        XCTAssertEqual(model.phase, .ended)
    }

    func testHebrewBubblesKeepTheTextRightToLeft() throws {
        let hebrew = """
        {
          "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL"] },
          "animals": { "golden": { "t": "הצפרדע הזהובה", "tr": "ha-tsfardea ha-zehuva", "en": "the golden frog", "kind": "צפרדע" } },
          "groups": [ { "id": "hello", "en": "Hello" } ],
          "words": [
            { "id": "hi", "group": "hello", "t": "שלום", "tr": "shalom", "en": "hello", "say": "sha-LOM", "icon": "dots:9" },
            { "id": "bye", "group": "hello", "t": "להתראות", "tr": "lehitraot", "en": "goodbye", "say": "le-hit-ra-OT", "icon": "dots:10" }
          ]
        }
        """
        let ctx = try context(hebrew, withPlus: false)
        XCTAssertTrue(ctx.isRightToLeft)
        XCTAssertFalse(ctx.hasVoice)
        let turns = LangChat.script(ctx, chance: { 0 })
        XCTAssertEqual(turns.map { $0.kind }, [.greet, .bye])
        XCTAssertEqual(turns[0].ask?.t, "שלום")
        XCTAssertEqual(turns[0].ask?.tr, "shalom")
        XCTAssertEqual(turns[0].ask?.say, "sha-LOM", "with no voice the sound guide is there to read")
        // With no device voice the chat still moves on.
        let model = LangChatModel(ctx: ctx, turns: turns, gap: 100, mode: .off, now: { self.clock.now })
        model.begin()
        model.asked()
        model.tap("w:hi")
        model.answered()
        XCTAssertEqual(model.phase, .done)
    }
}
