import XCTest
import SwiftUI
import AVFoundation
@testable import WeatherFrog

/// Language Animals "plus", feature 2: Listen and Tap. How a word is asked in each box, words without
/// pictures, the group chooser's counts, the size of a sitting, and the "Where is ...?" line.
/// Every test uses its own UserDefaults suite and a clock it controls. Nothing is ever spoken: where a
/// test needs "this device has a voice", any system voice stands in and is never used.
final class LangListenTapTests: XCTestCase {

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
        suiteName = "LangListenTapTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 24
        parts.hour = 10
        clock = Clock(calendar.date(from: parts) ?? Date(timeIntervalSince1970: 1_798_000_000))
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
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" }
      },
      "groups": [
        { "id": "weather", "en": "Weather", "t": "El tiempo", "say": "el TIEM-po" },
        { "id": "clothes", "en": "Clothes", "t": "La ropa", "say": "la RO-pa" },
        { "id": "numbers", "en": "Numbers", "t": "Los números", "say": "los NÚ-me-ros" },
        { "id": "empty", "en": "Nothing here", "t": "Nada" }
      ],
      "words": [
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" },
        { "id": "moon", "group": "weather", "t": "la luna", "en": "the moon", "icon": "wx:moon" },
        { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" },
        { "id": "cloud", "group": "weather", "t": "la nube", "en": "the cloud", "icon": "wx:cloud" },
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "icon": "animal:golden:6" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:panda-red:8" },
        { "id": "coat", "group": "clothes", "t": "un abrigo", "en": "a coat" },
        { "id": "boots", "group": "clothes", "t": "unas botas", "en": "boots" },
        { "id": "one", "group": "numbers", "t": "uno", "en": "one", "icon": "dots:1" },
        { "id": "two", "group": "numbers", "t": "dos", "en": "two", "icon": "dots:2" },
        { "id": "three", "group": "numbers", "t": "tres", "en": "three", "icon": "dots:3" },
        { "id": "four", "group": "numbers", "t": "cuatro", "en": "four", "icon": "dots:4" },
        { "id": "five", "group": "numbers", "t": "cinco", "en": "five", "icon": "dots:5" },
        { "id": "six", "group": "numbers", "t": "seis", "en": "six", "icon": "dots:6" },
        { "id": "seven", "group": "numbers", "t": "siete", "en": "seven", "icon": "dots:7" },
        { "id": "eight", "group": "numbers", "t": "ocho", "en": "eight", "icon": "dots:8" },
        { "id": "nine", "group": "numbers", "t": "nueve", "en": "nine", "icon": "dots:9" },
        { "id": "ten", "group": "numbers", "t": "diez", "en": "ten", "icon": "dots:10" }
      ],
      "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
      "phrases": [ { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." } ]
    }
    """

    /// A language with nothing but one word that has no picture.
    private let wordsOnly = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "groups": [ { "id": "clothes", "en": "Clothes", "t": "La ropa" } ],
      "words": [
        { "id": "coat", "group": "clothes", "t": "un abrigo", "en": "a coat" },
        { "id": "boots", "group": "clothes", "t": "unas botas", "en": "boots" }
      ]
    }
    """

    private func context(_ json: String, plus: LangPlusContent? = nil, voice: AVSpeechSynthesisVoice? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store, animalsToday: ["panda-red"],
                               animalOrder: ["golden", "panda-red"], voiceLookup: { _ in voice })
    }

    /// Any voice on the device, to stand for "the language has a voice". It is never asked to speak.
    private func anyVoice() throws -> AVSpeechSynthesisVoice {
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("This device has no system voice to stand in for the language's voice.")
        }
        return voice
    }

    private func mode(_ prompt: LangPromptKind, _ answers: LangAnswerKind, _ count: Int) -> LangListenTapMode {
        LangListenTapMode(prompt: prompt, answers: answers, count: count)
    }

    // MARK: How a word is asked

    func testModeFollowsTheBox() {
        XCTAssertEqual(LangListenTap.mode(box: 0), mode(.hear, .picture, 2))
        XCTAssertEqual(LangListenTap.mode(box: 1), mode(.hear, .picture, 2))
        XCTAssertEqual(LangListenTap.mode(box: 2), mode(.hear, .picture, 3))
        XCTAssertEqual(LangListenTap.mode(box: 3), mode(.picture, .sound, 3))
        XCTAssertEqual(LangListenTap.mode(box: 4), mode(.hear, .text, 4))
        XCTAssertEqual(LangListenTap.mode(box: 5), mode(.hear, .text, 4))
        // Boxes outside 0 to 5 are treated as the nearest one.
        XCTAssertEqual(LangListenTap.mode(box: -3), mode(.hear, .picture, 2))
        XCTAssertEqual(LangListenTap.mode(box: 99), mode(.hear, .text, 4))
    }

    func testAWordWithNoPictureIsOnlyReadAndOnlyFromBoxTwo() {
        XCTAssertNil(LangListenTap.mode(box: 0, hasPicture: false))
        XCTAssertNil(LangListenTap.mode(box: 1, hasPicture: false))
        XCTAssertEqual(LangListenTap.mode(box: 2, hasPicture: false), mode(.hear, .text, 3))
        XCTAssertEqual(LangListenTap.mode(box: 3, hasPicture: false), mode(.hear, .text, 3))
        XCTAssertEqual(LangListenTap.mode(box: 4, hasPicture: false), mode(.hear, .text, 4))
        XCTAssertEqual(LangListenTap.mode(box: 5, hasPicture: false), mode(.hear, .text, 4))
    }

    func testWithNoVoiceEveryRoundIsPictureToWrittenWords() {
        XCTAssertEqual(LangListenTap.mode(box: 0, hasVoice: false), mode(.picture, .text, 2))
        XCTAssertEqual(LangListenTap.mode(box: 1, hasVoice: false), mode(.picture, .text, 2))
        XCTAssertEqual(LangListenTap.mode(box: 2, hasVoice: false), mode(.picture, .text, 3))
        XCTAssertEqual(LangListenTap.mode(box: 3, hasVoice: false), mode(.picture, .text, 3))
        XCTAssertEqual(LangListenTap.mode(box: 4, hasVoice: false), mode(.picture, .text, 4))
        XCTAssertEqual(LangListenTap.mode(box: 5, hasVoice: false), mode(.picture, .text, 4))
        for box in 0...5 {
            XCTAssertNil(LangListenTap.mode(box: box, hasPicture: false, hasVoice: false), "box \(box)")
        }
    }

    func testRoundsFollowTheBoxWhenThereIsAVoice() throws {
        let ctx = try context(spanish, voice: try anyVoice())
        XCTAssertTrue(ctx.hasVoice)
        let expected: [(prompt: LangPromptKind, answers: LangAnswerKind, count: Int, skill: LangSkill)] = [
            (.hear, .picture, 2, .l), (.hear, .picture, 2, .l), (.hear, .picture, 3, .l),
            (.picture, .sound, 3, .l), (.hear, .text, 4, .r), (.hear, .text, 4, .r),
        ]
        for box in 0...5 {
            if box > 0 { store.place("es", "w:sun", box: box) }
            XCTAssertEqual(store.item("es", "w:sun").b, box)
            let round = try XCTUnwrap(LangListenTap.listenRound(ctx, "w:sun"), "box \(box)")
            let want = expected[box]
            XCTAssertEqual(round.key, "w:sun")
            XCTAssertEqual(round.inner.prompt, want.prompt, "box \(box)")
            XCTAssertEqual(round.inner.answers, want.answers, "box \(box)")
            XCTAssertEqual(round.inner.options.count, want.count, "box \(box)")
            XCTAssertEqual(Set(round.inner.options).count, want.count, "box \(box)")
            XCTAssertTrue(round.inner.options.contains("w:sun"), "box \(box)")
            XCTAssertEqual(round.skill, want.skill, "box \(box)")
            XCTAssertEqual(round.mode, mode(want.prompt, want.answers, want.count), "box \(box)")
            if round.inner.answers == .picture {
                // Picture tiles are only ever made from words that have a picture.
                for option in round.inner.options {
                    XCTAssertEqual(ctx.get(option)?.hasPicture, true, "\(option) in box \(box)")
                }
            }
        }
        XCTAssertNil(LangListenTap.listenRound(ctx, "w:nothing"))
        XCTAssertNil(LangListenTap.plan(ctx, "w:nothing"))
    }

    func testWordsWithoutPicturesStayOutOfPictureRounds() throws {
        let ctx = try context(spanish, voice: try anyVoice())
        XCTAssertEqual(ctx.get("w:coat")?.hasPicture, false)
        // New, and then a seed: not asked at all (reading comes after listening).
        XCTAssertNil(LangListenTap.plan(ctx, "w:coat"))
        XCTAssertNil(LangListenTap.round(ctx, "w:coat"))
        store.record("es", "w:coat", skill: .l, result: .seen)
        XCTAssertEqual(store.item("es", "w:coat").b, 1)
        XCTAssertNil(LangListenTap.round(ctx, "w:coat"))
        var clothes = try XCTUnwrap(LangListenTap.groups(ctx).first { $0.id == "clothes" })
        XCTAssertEqual(clothes.keys, ["w:sunhat", "w:scarf", "w:coat", "w:boots"])
        XCTAssertEqual(clothes.askable, ["w:sunhat", "w:scarf"])

        // A sprout: asked by ear with written words.
        store.place("es", "w:coat", box: 2)
        XCTAssertEqual(LangListenTap.plan(ctx, "w:coat"), mode(.hear, .text, 3))
        let round = try XCTUnwrap(LangListenTap.listenRound(ctx, "w:coat"))
        XCTAssertEqual(round.inner.prompt, .hear)
        XCTAssertEqual(round.inner.answers, .text)
        XCTAssertEqual(round.inner.options.count, 3)
        XCTAssertEqual(round.skill, .r)
        clothes = try XCTUnwrap(LangListenTap.groups(ctx).first { $0.id == "clothes" })
        XCTAssertEqual(clothes.askable, ["w:sunhat", "w:scarf", "w:coat"])

        // In every box, no round ever shows a picture for a word that has none.
        for box in 1...5 {
            for key in ctx.keys("w") { store.place("es", key, box: box) }
            for key in ctx.keys("w") {
                guard let made = LangListenTap.listenRound(ctx, key) else {
                    XCTAssertEqual(ctx.get(key)?.hasPicture, false, "\(key) in box \(box) should have a round")
                    XCTAssertLessThan(box, 2, "\(key) in box \(box) should have a round")
                    continue
                }
                var pictured: [String] = made.inner.answers == .picture ? made.inner.options : []
                if made.inner.prompt == .picture { pictured.append(key) }
                for shown in pictured {
                    XCTAssertEqual(ctx.get(shown)?.hasPicture, true, "\(shown) shown as a picture for \(key) in box \(box)")
                }
                if ctx.get(key)?.hasPicture == false {
                    XCTAssertEqual(made.inner.answers, .text, "\(key) in box \(box)")
                }
            }
        }
    }

    func testNoVoiceRoundsAreReadWithPicturesAndLeaveOutWordsWithoutOne() throws {
        let ctx = try context(spanish)
        XCTAssertFalse(ctx.hasVoice)
        let round = try XCTUnwrap(LangListenTap.listenRound(ctx, "w:sun"))
        XCTAssertEqual(round.inner.prompt, .picture)
        XCTAssertEqual(round.inner.answers, .text)
        XCTAssertEqual(round.inner.options.count, 2)
        XCTAssertEqual(round.skill, .r)
        XCTAssertNil(round.lead)
        for box in 1...5 {
            for key in ctx.keys("w") { store.place("es", key, box: box) }
            for key in ctx.keys("w") {
                let made = LangListenTap.listenRound(ctx, key)
                if ctx.get(key)?.hasPicture == true {
                    XCTAssertEqual(made?.inner.prompt, .picture, "\(key) in box \(box)")
                    XCTAssertEqual(made?.inner.answers, .text, "\(key) in box \(box)")
                } else {
                    XCTAssertNil(made, "\(key) in box \(box)")
                }
            }
        }
        let clothes = try XCTUnwrap(LangListenTap.groups(ctx).first { $0.id == "clothes" })
        XCTAssertEqual(clothes.askable, ["w:sunhat", "w:scarf"])
    }

    // MARK: The group chooser

    func testGroupsAreTheFilesGroupsThenTheAnimals() throws {
        let ctx = try context(spanish, voice: try anyVoice())
        let groups = LangListenTap.groups(ctx)
        // A group with no words is not listed.
        XCTAssertEqual(groups.map { $0.id }, ["weather", "clothes", "numbers", "animals"])
        XCTAssertEqual(groups.map { $0.t }, ["El tiempo", "La ropa", "Los números", ""])
        XCTAssertEqual(groups.map { $0.keys.count }, [4, 4, 10, 2])
        XCTAssertEqual(groups.map { $0.askable.count }, [4, 2, 10, 2])
        XCTAssertEqual(groups.map { $0.icon }, ["w:sun", "w:sunhat", "w:one", "a:panda-red"])
        XCTAssertEqual(groups.last?.keys, ["a:golden", "a:panda-red"])
        XCTAssertTrue(groups.allSatisfy { LangListenTap.playable($0) })

        // One item alone cannot be a game, and neither can a group with nothing to ask.
        var lonely = groups[0]
        lonely.keys = ["w:sun"]
        lonely.askable = ["w:sun"]
        XCTAssertFalse(LangListenTap.playable(lonely))
        lonely.keys = ["w:sun", "w:moon"]
        lonely.askable = []
        XCTAssertFalse(LangListenTap.playable(lonely))
    }

    func testGroupCountsEqualTheStoresSummary() throws {
        let ctx = try context(spanish, voice: try anyVoice())
        store.place("es", "w:sun", box: 2)                               // a sprout
        store.record("es", "w:moon", skill: .l, result: .seen)          // a seed
        store.place("es", "w:one", box: 5)                               // a flower
        store.place("es", "w:two", box: 3)                               // a bud
        store.record("es", "a:golden", skill: .l, result: .right)       // a seed
        for group in LangListenTap.groups(ctx) {
            XCTAssertEqual(LangListenTap.levelCounts(ctx, keys: group.keys), store.summary("es", keys: group.keys).levels, group.id)
            XCTAssertEqual(LangListenTap.levelCounts(ctx, keys: group.keys).reduce(0, +), group.keys.count, group.id)
        }
        XCTAssertEqual(LangListenTap.levelCounts(ctx, keys: ctx.keys("w", group: "weather")), [2, 1, 1, 0, 0])
        XCTAssertEqual(LangListenTap.levelCounts(ctx, keys: ctx.keys("w", group: "clothes")), [4, 0, 0, 0, 0])
        XCTAssertEqual(LangListenTap.levelCounts(ctx, keys: ctx.keys("w", group: "numbers")), [8, 0, 0, 1, 1])
        XCTAssertEqual(LangListenTap.levelCounts(ctx, keys: ctx.keys("a")), [1, 1, 0, 0, 0])
        XCTAssertEqual(LangListenTap.levelWords([2, 1, 1, 0, 0]), "2 new, 1 seed, 1 sprout")
        XCTAssertEqual(LangListenTap.levelWords([0, 0, 0, 1, 1]), "1 bud, 1 flower")
        XCTAssertEqual(LangListenTap.levelWords([0, 0, 0, 0, 0]), "")
    }

    // MARK: A sitting

    func testASittingHasAtMostTwoNewWordsAndEightRounds() throws {
        let ctx = try context(spanish, voice: try anyVoice())
        // Nothing met yet: two new words and no more.
        XCTAssertEqual(LangListenTap.sessionKeys(ctx, group: "weather"), ["w:sun", "w:moon"])
        XCTAssertEqual(LangListenTap.listenRounds(ctx, group: "weather").map { $0.key }, ["w:sun", "w:moon"])
        XCTAssertEqual(LangListenTap.rounds(ctx, group: "weather").count, 2)
        // The words without pictures are not among the new ones.
        XCTAssertEqual(LangListenTap.sessionKeys(ctx, group: "clothes"), ["w:sunhat", "w:scarf"])
        XCTAssertEqual(LangListenTap.sessionKeys(ctx, group: "nothing"), [])
        XCTAssertEqual(LangListenTap.sessionKeys(ctx, group: "empty"), [])

        // Ten words ready at once: eight are asked, none twice.
        for key in ctx.keys("w", group: "numbers") {
            store.record("es", key, skill: .l, result: .seen)
        }
        let numbers = LangListenTap.sessionKeys(ctx, group: "numbers")
        XCTAssertEqual(numbers.count, 8)
        XCTAssertEqual(Set(numbers).count, 8)
        XCTAssertEqual(LangListenTap.rounds(ctx, group: "numbers").count, 8)

        // Today's new words are used up and nothing in this group has been met: nothing to ask for now.
        XCTAssertEqual(store.newLeftToday("es"), 0)
        XCTAssertEqual(LangListenTap.sessionKeys(ctx, group: "weather"), [])
        XCTAssertTrue(LangListenTap.rounds(ctx, group: "weather").isEmpty)
    }

    // MARK: "Where is ...?"

    func testTheWhereIsLineComesFromThePlusFileAndOnlyForHearingRounds() throws {
        let json = """
        { "version": 1, "code": "es", "prompts": { "whereIs": { "t": "¿Dónde está {word}?", "en": "Where is {word}?" } } }
        """
        let plus = try XCTUnwrap(LangPlusContent.decode(Data(json.utf8)))
        let ctx = try context(spanish, plus: plus, voice: try anyVoice())
        XCTAssertEqual(LangListenTap.lead(ctx, "w:moon"), "¿Dónde está la luna?")
        var round = try XCTUnwrap(LangListenTap.listenRound(ctx, "w:moon"))
        XCTAssertEqual(round.inner.prompt, .hear)
        XCTAssertEqual(round.lead, "¿Dónde está la luna?")
        // Hear-again and the words after a miss stay the bare word.
        XCTAssertNil(round.replayText)

        // Box 3 shows the picture and asks which speaker says it: no question is said first.
        store.place("es", "w:moon", box: 3)
        round = try XCTUnwrap(LangListenTap.listenRound(ctx, "w:moon"))
        XCTAssertEqual(round.inner.prompt, .picture)
        XCTAssertNil(round.lead)

        // No plus file, or no such line: just the word.
        let plain = try context(spanish, voice: try anyVoice())
        XCTAssertNil(LangListenTap.lead(plain, "w:sun"))
        XCTAssertNil(try XCTUnwrap(LangListenTap.listenRound(plain, "w:sun")).lead)
        var noGap = LangPlusContent()
        noGap.prompts["whereIs"] = LangPlusLine(t: "¿Dónde está?", en: "Where is it?")
        XCTAssertNil(LangListenTap.lead(try context(spanish, plus: noGap, voice: try anyVoice()), "w:sun"))
        var onlyGap = LangPlusContent()
        onlyGap.prompts["whereIs"] = LangPlusLine(t: "{word}", en: "{word}")
        XCTAssertNil(LangListenTap.lead(try context(spanish, plus: onlyGap, voice: try anyVoice()), "w:sun"))
    }

    // MARK: The feature

    func testTheFeatureDescribesItself() throws {
        let feature = LangListenTap.feature
        XCTAssertEqual(feature.id, "listentap")
        XCTAssertEqual(feature.title, "Listen and tap")
        XCTAssertEqual(feature.order, 2)
        XCTAssertNotEqual(LanguageIcon.parse(feature.icon), .letter)

        let voiced = try context(spanish, voice: try anyVoice())
        XCTAssertTrue(feature.available(voiced))
        XCTAssertEqual(feature.makeRound?(voiced, "w:sun")?.key, "w:sun")
        XCTAssertNil(feature.makeRound?(voiced, "w:coat"))

        // Belize Kriol and devices with no voice still play, with pictures and written words.
        let quiet = try context(spanish)
        XCTAssertTrue(feature.available(quiet))
        XCTAssertEqual(feature.makeRound?(quiet, "w:sun")?.skill, .r)

        // Nothing but new words without pictures: nothing to ask yet, so no tile.
        XCTAssertFalse(feature.available(try context(wordsOnly, voice: try anyVoice())))
        XCTAssertFalse(feature.available(try context(wordsOnly)))
    }
}
