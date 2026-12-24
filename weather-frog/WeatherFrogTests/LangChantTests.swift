import XCTest
import SwiftUI
import AVFoundation
@testable import WeatherFrog

/// Language Animals "plus", feature 13: Count and Colour Chant. Which chants a language gets, the order of the
/// numbers, the "my turn" gap pattern, "seen" saved once per word per chant (and never for a rhyme line, never
/// scored), every tick stopped and the audio given back when the child leaves, the beat sound switch, and the chant
/// running the same with reduced motion and with no voice. Nothing is ever spoken (no voice is found) and nothing
/// sounds (a counting stand-in replaces the audio engine). Each test uses its own UserDefaults suite.
final class LangChantTests: XCTestCase {

    /// Counts what the beat asked to sound and whether it was stopped and closed.
    private final class FakeSound: LangChantSound {
        var ticks = 0
        var accents = 0
        var drums = 0
        var silenced = 0
        var closed = 0
        func tick(accent: Bool) -> Bool { ticks += 1; if accent { accents += 1 }; return true }
        func drum() -> Bool { drums += 1; return true }
        func silence() { silenced += 1 }
        func close() { closed += 1 }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangChantTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        store = LangProgressStore(defaults: defaults, clock: { now }, calendar: calendar)
        LangChantPlayer.beatSoundOn = true
    }

    override func tearDown() {
        LangChantPlayer.beatSoundOn = true
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    // MARK: Content

    /// The numbers are out of order in the file on purpose: the chant counts by the dots.
    private let standardWords = """
      { "id": "two", "group": "numbers", "t": "dos", "en": "two", "say": "DOS", "icon": "dots:2" },
      { "id": "one", "group": "numbers", "t": "uno", "en": "one", "say": "OO-no", "icon": "dots:1" },
      { "id": "three", "group": "numbers", "t": "tres", "en": "three", "say": "TRES", "icon": "dots:3" },
      { "id": "four", "group": "numbers", "t": "cuatro", "en": "four", "say": "KWA-tro", "icon": "dots:4" },
      { "id": "red", "group": "colours", "t": "rojo", "en": "red", "say": "RO-ho", "icon": "swatch:#d93a3a" },
      { "id": "blue", "group": "colours", "t": "azul", "en": "blue", "say": "a-SOOL", "icon": "swatch:#2f6fdb" },
      { "id": "green", "group": "colours", "t": "verde", "en": "green", "say": "BER-de", "icon": "swatch:#2e9e4f" },
      { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "say": "el SOL", "icon": "wx:sun" }
    """

    private func pack(words: String? = nil, dir: String = "ltr", code: String = "es") throws -> LanguagePack {
        let json = """
        {
          "language": { "code": "\(code)", "en": "Test", "own": "Test", "dir": "\(dir)", "voices": ["\(code)"] },
          "animals": { "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" } },
          "groups": [ { "id": "numbers", "en": "Numbers", "t": "Números" }, { "id": "colours", "en": "Colours", "t": "Colores" },
                      { "id": "weather", "en": "Weather", "t": "Tiempo" } ],
          "words": [ \(words ?? standardWords) ],
          "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
          "phrases": [ { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." } ]
        }
        """
        return try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
    }

    private func plus(_ chant: String = """
        [ { "t": "Uno, dos, tres, ¡salta otra vez!", "en": "One, two, three, jump again!" },
          { "t": "Cuatro, cinco, seis, la rana salta.", "en": "Four, five, six, the frog hops." },
          { "t": "Siete, ocho, nueve.", "en": "Seven, eight, nine." },
          { "t": "¡Diez! Adiós.", "en": "Ten! Goodbye." } ]
        """) throws -> LangPlusContent {
        let json = "{ \"version\": 1, \"code\": \"es\", \"praise\": [ { \"t\": \"¡Genial!\", \"en\": \"Great!\" } ], \"chant\": \(chant) }"
        return try XCTUnwrap(LangPlusContent.decode(Data(json.utf8)))
    }

    private func context(words: String? = nil, plus: LangPlusContent?, dir: String = "ltr",
                         reduceMotion: Bool = false) throws -> LangPlusContext {
        LangPlusContext(pack: try pack(words: words, dir: dir), plus: plus, loadsPlus: false, store: store,
                        animalsToday: ["golden"], reduceMotion: reduceMotion, animalOrder: ["golden"],
                        voiceLookup: { _ in nil })
    }

    /// Runs a pass to its end (the beat is a few milliseconds long).
    @MainActor
    private func play(_ player: LangChantPlayer, _ pass: LangChantPass) async {
        await player.run(pass)?.value
    }

    // MARK: Sequence and gap pattern

    func testChantsNumberOrderAndGapPattern() throws {
        let ctx = try context(plus: try plus())
        XCTAssertEqual(LangChant.feature.id, "chant")
        XCTAssertEqual(LangChant.feature.order, 13)
        XCTAssertEqual(LangChant.feature.icon, "dots:3")
        XCTAssertNil(LangChant.feature.makeRound)
        XCTAssertTrue(LangPlusRegistry.all.contains { $0.id == "chant" }, "the chant is on the hub")
        XCTAssertEqual(LangChant.beatSeconds, 0.75, accuracy: 0.0001, "80 beats a minute")

        XCTAssertEqual(LangChant.numberKeys(ctx), ["w:one", "w:two", "w:three", "w:four"], "counting order, by the dots")
        XCTAssertEqual(LangChant.colourKeys(ctx), ["w:red", "w:blue", "w:green"])
        let all = LangChant.chants(ctx)
        XCTAssertEqual(all.map(\.id), ["numbers", "colours", "rhyme"])
        XCTAssertEqual(all.map(\.icon), ["dots:3", "swatch:#d93a3a", "animal:golden"])
        XCTAssertEqual(all.map { $0.items.count }, [4, 3, 4])
        XCTAssertTrue(all[2].items.allSatisfy { $0.key == nil }, "rhyme lines are not words")

        let numbers = all[0].items
        let plain = LangChant.sequence(numbers, pass: .listen)
        XCTAssertEqual(plain.map(\.gap), [false, false, false, false])
        XCTAssertEqual(LangChant.sequence(numbers, pass: .together), plain)
        let mine = LangChant.sequence(numbers, pass: .mine)
        XCTAssertEqual(mine.map(\.gap), [false, true, false, true], "every second word is a gap")
        XCTAssertEqual(mine.map(\.beats), [0, 1, 0, 1], "a word's gap is one beat")
        XCTAssertEqual(mine.map(\.key), ["w:one", "w:two", "w:three", "w:four"])
        XCTAssertEqual(LangChant.sequence(all[2].items, pass: .mine).map(\.beats), [0, 6, 0, 2],
                       "a line gets one beat per word, two at least")
        XCTAssertTrue(LangChant.sequence([], pass: .mine).isEmpty)
    }

    func testWhichChantsALanguageGets() throws {
        XCTAssertEqual(LangChant.chants(try context(plus: nil)).map(\.id), ["numbers", "colours"], "no plus file: no rhyme")
        XCTAssertEqual(LangChant.chants(try context(plus: try plus("[]"))).map(\.id), ["numbers", "colours"])
        let many = try plus("[ {\"t\": \"\"}, {\"t\": \"a b\"}, {\"t\": \"c\"}, {\"t\": \"d\"}, {\"t\": \"e\"}, {\"t\": \"f\"} ]")
        XCTAssertEqual(LangChant.rhymeLines(many).map(\.t), ["a b", "c", "d", "e"], "empty lines dropped, four at most")

        let plainWords = """
          { "id": "two", "group": "numbers", "t": "dos", "en": "two" },
          { "id": "one", "group": "numbers", "t": "uno", "en": "one" }
        """
        XCTAssertEqual(LangChant.numberKeys(try context(words: plainWords, plus: nil)), ["w:two", "w:one"],
                       "without dots pictures the file order is kept")
        let twelve = (1...12).map { "{ \"id\": \"n\($0)\", \"group\": \"numbers\", \"t\": \"num\($0)\", \"en\": \"\($0)\", \"icon\": \"dots:\(($0 - 1) % 10 + 1)\" }" }
            .joined(separator: ",\n")
        XCTAssertEqual(LangChant.numberKeys(try context(words: twelve, plus: nil)).count, 10, "ten numbers at most")

        let lone = """
          { "id": "one", "group": "numbers", "t": "uno", "en": "one", "icon": "dots:1" },
          { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" }
        """
        XCTAssertFalse(LangChant.feature.available(try context(words: lone, plus: nil)), "one number is not a chant")
        XCTAssertTrue(LangChant.feature.available(try context(words: lone, plus: try plus())), "a rhyme alone is")
        XCTAssertTrue(LangChant.feature.available(try context(plus: nil)))
        XCTAssertTrue(store.load("es").items.isEmpty, "working out the chants saves nothing")
    }

    // MARK: Seen, once per word per chant

    @MainActor
    func testSeenOncePerWordPerChantAndNeverScored() async throws {
        let ctx = try context(plus: try plus())
        let sound = FakeSound()
        let player = LangChantPlayer(ctx: ctx, beatSeconds: 0.004, sound: sound)
        XCTAssertFalse(ctx.hasVoice)
        XCTAssertNil(player.open("nothing"))

        await player.open("numbers")?.value
        XCTAssertEqual(player.state, .done)
        XCTAssertEqual(player.pass, .listen)
        XCTAssertEqual(player.marks, [.done, .done, .done, .done])
        XCTAssertEqual(player.nextUp, .together)
        XCTAssertEqual(player.status, LangChantPass.listen.after)
        for key in ["w:one", "w:two", "w:three", "w:four"] {
            let item = store.item("es", key)
            XCTAssertEqual(item.seen, 1, key)
            XCTAssertEqual(item.b, 1, key)
            XCTAssertEqual(item.n, 0, "never scored: \(key)")
        }

        await play(player, .together)
        await play(player, .mine)
        XCTAssertEqual(player.gaps, [1, 3], "my turn: gaps at the 2nd and 4th word")
        XCTAssertNil(player.nextUp)
        XCTAssertEqual(player.praise?.t, "¡Genial!")
        XCTAssertEqual(store.item("es", "w:one").seen, 1, "more passes of the same chant save nothing more")

        player.tap(2)
        XCTAssertEqual(player.current, 2)
        XCTAssertEqual(store.item("es", "w:three").seen, 1, "a tap in the same chant saves nothing more")

        player.backToChooser()
        XCTAssertNil(player.chant)
        await player.open("numbers")?.value
        XCTAssertEqual(store.item("es", "w:one").seen, 2, "opening the chant again counts once more")

        player.backToChooser()
        await player.open("rhyme")?.value
        XCTAssertEqual(player.state, .done)
        XCTAssertEqual(Set(store.load("es").items.keys), ["w:one", "w:two", "w:three", "w:four"],
                       "rhyme lines are never saved")
        XCTAssertEqual(store.item("es", "w:one").ok, 0)
        player.leave()
    }

    @MainActor
    func testGapHidesTheWordThenSaysIt() async throws {
        let ctx = try context(plus: nil)
        let player = LangChantPlayer(ctx: ctx, beatSeconds: 0.05, sound: FakeSound())
        player.open("numbers")
        player.run(.mine)
        var sawGap = false
        for _ in 0..<400 {
            if player.inGap { sawGap = true; break }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTAssertTrue(sawGap, "the second word becomes a gap")
        XCTAssertEqual(player.current, 1)
        XCTAssertEqual(player.marks[1], .lit)
        XCTAssertEqual(player.gaps, [1])
        player.leave()
        XCTAssertEqual(player.state, .playing, "leaving mid-pass does not finish the pass")
    }

    // MARK: Audio stopped on unmount

    @MainActor
    func testEveryTickStoppedAndAudioGivenBackOnLeave() async throws {
        let ctx = try context(plus: nil)
        let sound = FakeSound()
        let player = LangChantPlayer(ctx: ctx, beatSeconds: 0.01, sound: sound)
        XCTAssertEqual(sound.ticks, 0, "the chooser makes no sound")
        player.open("colours")
        XCTAssertEqual(sound.ticks, 1, "the first tick comes with the chant")
        XCTAssertEqual(sound.accents, 1)
        try await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertTrue(player.beat.running)
        XCTAssertGreaterThan(sound.ticks, 1)
        player.drum()
        XCTAssertEqual(sound.drums, 1)

        player.leave()
        let ticks = sound.ticks
        XCTAssertFalse(player.beat.running)
        XCTAssertTrue(player.beat.closed)
        XCTAssertEqual(sound.closed, 1, "the audio is given back")
        XCTAssertGreaterThan(sound.silenced, 0, "everything sounding is stopped")
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(sound.ticks, ticks, "no more ticks after leaving")
        player.leave()
        XCTAssertEqual(sound.closed, 1, "leaving twice is safe")
        XCTAssertNil(player.open("numbers"), "nothing starts after leaving")
        player.drum()
        XCTAssertEqual(sound.drums, 1, "after close nothing can sound")
    }

    @MainActor
    func testBeatWaitsEndOnTicksAndOnStop() async throws {
        let sound = FakeSound()
        let beat = LangChantBeat(beatSeconds: 0.005, sound: sound)
        await beat.wait(3) // not running: at once
        XCTAssertEqual(beat.count, 0)
        beat.start()
        XCTAssertEqual(beat.count, 1)
        await beat.wait(2)
        XCTAssertGreaterThanOrEqual(beat.count, 3)
        let waiting = Task { @MainActor in await beat.wait(100_000) }
        try await Task.sleep(nanoseconds: 2_000_000)
        beat.stop()
        await waiting.value // stop ends every wait
        XCTAssertFalse(beat.running)
        beat.close()
        beat.start()
        XCTAssertFalse(beat.running, "a closed beat never starts again")
        XCTAssertFalse(beat.drum())
    }

    @MainActor
    func testBeatSoundOffStillChantsAndIsRemembered() async throws {
        let ctx = try context(plus: nil)
        let sound = FakeSound()
        let player = LangChantPlayer(ctx: ctx, beatSeconds: 0.004, sound: sound)
        player.toggleSound()
        XCTAssertFalse(player.soundOn)
        XCTAssertFalse(LangChantPlayer.beatSoundOn)
        await player.open("numbers")?.value
        player.drum()
        XCTAssertEqual(sound.ticks, 0, "no ticks with the beat sound off")
        XCTAssertEqual(sound.drums, 0)
        XCTAssertEqual(player.marks, [.done, .done, .done, .done], "the chant still runs on screen")
        player.leave()

        let again = LangChantPlayer(ctx: ctx, beatSeconds: 0.004, sound: FakeSound())
        XCTAssertFalse(again.soundOn, "the switch is remembered")
        again.leave()
    }

    // MARK: Reduced motion, no voice, Hebrew

    @MainActor
    func testReducedMotionNoVoiceAndRightToLeftRunTheSameChant() async throws {
        let calm = try context(plus: nil, reduceMotion: true)
        XCTAssertTrue(calm.reduceMotion)
        let player = LangChantPlayer(ctx: calm, beatSeconds: 0.004, sound: FakeSound())
        await player.open("colours")?.value
        XCTAssertEqual(player.state, .done)
        XCTAssertEqual(player.marks, [.done, .done, .done], "reduced motion: the same chant")
        XCTAssertFalse(calm.hasVoice, "no voice: the chant runs on screen with the sound guide")
        player.leave()

        let rtl = try context(plus: nil, dir: "rtl")
        XCTAssertTrue(rtl.isRightToLeft)
        let hebrew = LangChantPlayer(ctx: rtl, beatSeconds: 0.004, sound: FakeSound())
        await hebrew.open("numbers")?.value
        XCTAssertEqual(LangChant.numberKeys(rtl), ["w:one", "w:two", "w:three", "w:four"], "logical order, right to left on screen")
        XCTAssertEqual(hebrew.marks, [.done, .done, .done, .done])
        hebrew.leave()

    }
}
