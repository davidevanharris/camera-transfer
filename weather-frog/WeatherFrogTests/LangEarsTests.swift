import XCTest
import SwiftUI
import AVFoundation
@testable import WeatherFrog

/// Language Animals "plus", feature 9: Careful Ears. The pair builder (only met words, each pair once,
/// nothing further apart than 0.5, the twelve closest), "Same or different?" being half and half, the kind
/// scoring rule (never "wrong"), and the feature staying away where there is no voice.
/// Every test uses its own UserDefaults suite and a clock it controls. Nothing is ever spoken: where a
/// test needs "this device has a voice", any system voice stands in and is never used.
final class LangEarsTests: XCTestCase {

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
        suiteName = "LangEarsTests-" + UUID().uuidString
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

    /// Words that sound alike, with no "the" or "a" in front, so the distance between two words is just
    /// the number of letter changes divided by the longer length (gato / pato = 1 / 4).
    /// There is no "yes" phrase and no plus file, so the runner has no praise line to say aloud.
    private let words: [(id: String, t: String)] = [
        ("gato", "gato"), ("pato", "pato"), ("mesa", "mesa"), ("pesa", "pesa"), ("luna", "luna"), ("cuna", "cuna"),
        ("sol", "sol"), ("sal", "sal"), ("elefante", "elefante"), ("azul", "azul"), ("papa1", "papá"), ("papa2", "papa"),
        ("rio", "río"), ("tio", "tío"), ("dedo", "dedo"), ("dado", "dado"),
    ]

    private func json(_ list: [(id: String, t: String)]) -> String {
        var lines: [String] = []
        for (index, word) in list.enumerated() {
            lines.append("{ \"id\": \"\(word.id)\", \"group\": \"things\", \"t\": \"\(word.t)\", \"en\": \"en \(word.id)\", \"icon\": \"dots:\(index % 10 + 1)\" }")
        }
        return """
        {
          "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
          "animals": { "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" } },
          "groups": [ { "id": "things", "en": "Things", "t": "Cosas" } ],
          "words": [ \(lines.joined(separator: ",\n")) ],
          "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
          "phrases": [ { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." } ]
        }
        """
    }

    private func context(_ list: [(id: String, t: String)]? = nil, voice: AVSpeechSynthesisVoice? = nil) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json(list ?? words).utf8)))
        return LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store, animalsToday: ["golden"],
                               animalOrder: ["golden"], voiceLookup: { _ in voice })
    }

    /// Any voice on the device, to stand for "the language has a voice". It is never asked to speak.
    private func anyVoice() throws -> AVSpeechSynthesisVoice {
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("This device has no system voice to stand in for the language's voice.")
        }
        return voice
    }

    /// The child has met these words (looked at them once).
    private func meet(_ ids: [String]) {
        for id in ids { store.record("es", "w:" + id, skill: .l, result: .seen) }
    }

    private func flat(_ pairs: [LangEarsPair]) -> [String] {
        pairs.map { "\($0.a.dropFirst(2))-\($0.b.dropFirst(2)) \(Int(($0.distance * 100).rounded()))" }
    }

    // MARK: The pair builder

    func testPairsComeOnlyFromWordsTheChildHasMet() throws {
        let ctx = try context()
        XCTAssertEqual(LangEars.pairs(ctx), [])                       // nothing met yet
        XCTAssertFalse(LangEars.enoughPairs(ctx))

        meet(["gato", "pato", "mesa", "elefante", "azul"])
        XCTAssertEqual(LangEars.seenWords(ctx), ["w:gato", "w:pato", "w:mesa", "w:elefante", "w:azul"])
        XCTAssertEqual(flat(LangEars.pairs(ctx)), ["gato-pato 25"])   // far-apart words never pair
        XCTAssertFalse(LangEars.enoughPairs(ctx))

        // "cuna" is not met, so "luna" has no partner yet.
        meet(["pesa", "luna", "sol", "sal", "papa1", "papa2"])
        XCTAssertEqual(flat(LangEars.pairs(ctx)),
                       ["gato-pato 25", "mesa-pesa 25", "sol-sal 33", "pato-papa1 50", "pato-papa2 50"])
        XCTAssertTrue(LangEars.enoughPairs(ctx))
    }

    func testPairsAreListedOnceClosestFirstAndWithinTheThreshold() throws {
        let ctx = try context()
        meet(words.map { $0.id })
        let pairs = LangEars.pairs(ctx)
        XCTAssertEqual(flat(pairs), ["gato-pato 25", "mesa-pesa 25", "luna-cuna 25", "dedo-dado 25", "sol-sal 33",
                                     "rio-tio 33", "pato-papa1 50", "pato-papa2 50"])

        let order = ctx.keys("w")
        var names = Set<String>()
        var last = 0.0
        for pair in pairs {
            // The same pair whichever word found it: its first word comes first in the file, and the
            // distance is the same both ways round.
            let a = try XCTUnwrap(order.firstIndex(of: pair.a))
            let b = try XCTUnwrap(order.firstIndex(of: pair.b))
            XCTAssertLessThan(a, b)
            let there = LangPicker.soundDistance(ctx.get(pair.a)?.t ?? "", ctx.get(pair.b)?.t ?? "", languageCode: "es")
            let back = LangPicker.soundDistance(ctx.get(pair.b)?.t ?? "", ctx.get(pair.a)?.t ?? "", languageCode: "es")
            XCTAssertEqual(there, back)
            XCTAssertEqual(there, pair.distance)
            XCTAssertTrue(names.insert([pair.a, pair.b].sorted().joined(separator: "|")).inserted, "listed twice: \(pair)")
            XCTAssertGreaterThan(pair.distance, 0)
            XCTAssertLessThanOrEqual(pair.distance, LangEars.threshold)
            XCTAssertGreaterThanOrEqual(pair.distance, last)          // closest first
            last = pair.distance
        }
        // Words that sound the same once accents are taken off are not a pair.
        XCTAssertFalse(pairs.contains { $0.a == "w:papa1" && $0.b == "w:papa2" })
        XCTAssertEqual(LangPicker.soundDistance("elefante", "gato", languageCode: "es"), 0.75)
        XCTAssertEqual(LangPicker.soundDistance("azul", "sol", languageCode: "es"), 0.75)
        XCTAssertEqual(LangEars.threshold, 0.5)
        XCTAssertEqual(LangEars.minPairs, 4)
    }

    func testOnlyTheTwelveClosestPairsAreKept() throws {
        // Fifteen pairs of long words one letter apart ("bbbbba" / "bbbbbo"), all equally close.
        var many: [(id: String, t: String)] = []
        for (index, letter) in "bcdfghjklmnprst".enumerated() {
            let stem = String(repeating: letter, count: 5)
            many.append(("x\(index)a", stem + "a"))
            many.append(("x\(index)o", stem + "o"))
        }
        let ctx = try context(many)
        meet(many.map { $0.id })
        let pairs = LangEars.pairs(ctx)
        XCTAssertEqual(LangEars.maxPairs, 12)
        XCTAssertEqual(pairs.count, 12)
        XCTAssertEqual(pairs.first, LangEarsPair(a: "w:x0a", b: "w:x0o", distance: 1.0 / 6.0))
        XCTAssertEqual(pairs.last?.a, "w:x11a")                       // equally close: the file's order decides
        XCTAssertEqual(pairs.last?.b, "w:x11o")
    }

    // MARK: Same or different

    private func check(_ plan: [LangEarsSpec], pairs: [LangEarsPair], count: Int, _ message: String) {
        XCTAssertEqual(plan.count, count, message)
        XCTAssertEqual(plan.filter { $0.same }.count, count / 2, message)
        XCTAssertEqual(Set(plan.map { $0.key }).count, count, "no word is first twice. \(message)")
        for spec in plan {
            if spec.same {
                XCTAssertEqual(spec.other, spec.key, message)
            } else {
                XCTAssertNotEqual(spec.other, spec.key, message)
                XCTAssertTrue(pairs.contains { ($0.a == spec.key && $0.b == spec.other) || ($0.b == spec.key && $0.a == spec.other) },
                              "\(spec.key) and \(spec.other) are not a pair. \(message)")
            }
        }
    }

    func testSameOrDifferentIsHalfAndHalf() throws {
        let ctx = try context()
        meet(words.map { $0.id })
        let pairs = LangEars.pairs(ctx)
        XCTAssertEqual(LangEars.roundCount, 6)
        for seed in 1...8 {
            var generator = LangRandom(seed: UInt64(seed))
            check(LangEars.plan(pairs, using: &generator), pairs: pairs, count: 6, "seed \(seed)")
            // Four pairs still give six rounds: each pair can be asked both ways round.
            var second = LangRandom(seed: UInt64(seed))
            check(LangEars.plan(Array(pairs.prefix(4)), using: &second), pairs: pairs, count: 6, "four pairs, seed \(seed)")
            var third = LangRandom(seed: UInt64(seed))
            check(LangEars.plan(Array(pairs.prefix(1)), using: &third), pairs: pairs, count: 2, "one pair, seed \(seed)")
            var fourth = LangRandom(seed: UInt64(seed))
            XCTAssertEqual(LangEars.plan([], using: &fourth), [])
            var fifth = LangRandom(seed: UInt64(seed))
            let targets = LangEars.targets(pairs, using: &fifth)
            XCTAssertEqual(targets.count, 6)
            XCTAssertEqual(Set(targets).count, 6)
        }
    }

    func testSameRoundsNeedAVoiceAndTwoDifferentWords() throws {
        let quiet = try context()
        XCTAssertNil(LangEars.sameRound(quiet, LangEarsSpec(key: "w:gato", other: "w:pato", same: false)))

        let voiced = try context(voice: try anyVoice())
        let different = try XCTUnwrap(LangEars.sameRound(voiced, LangEarsSpec(key: "w:gato", other: "w:pato", same: false)))
        XCTAssertEqual(different.key, "w:gato")
        XCTAssertEqual(different.other, "w:pato")
        XCTAssertFalse(different.same)
        XCTAssertEqual(different.skill, .l)
        XCTAssertEqual(different.replayText, "gato. pato")            // hear-again says both words
        let same = try XCTUnwrap(LangEars.sameRound(voiced, LangEarsSpec(key: "w:mesa", other: "w:pesa", same: true)))
        XCTAssertEqual(same.other, "w:mesa")                          // a "same" round says its own word twice
        XCTAssertEqual(same.replayText, "mesa. mesa")
        XCTAssertNil(LangEars.sameRound(voiced, LangEarsSpec(key: "w:gato", other: "w:gato", same: false)))
        XCTAssertNil(LangEars.sameRound(voiced, LangEarsSpec(key: "w:nothing", other: "w:pato", same: false)))

        meet(words.map { $0.id })
        var generator = LangRandom(seed: 3)
        let rounds = LangEars.sameRounds(voiced, pairs: LangEars.pairs(voiced), using: &generator)
        XCTAssertEqual(rounds.count, 6)
        XCTAssertEqual(rounds.filter { $0.same }.count, 3)
    }

    // MARK: Scoring

    func testTheOtherAnswerIsHelpedAndNeverWrong() throws {
        XCTAssertEqual(LangEars.result(same: true, saidSame: true), .right)
        XCTAssertEqual(LangEars.result(same: false, saidSame: false), .right)
        XCTAssertEqual(LangEars.result(same: true, saidSame: false), .helped)
        XCTAssertEqual(LangEars.result(same: false, saidSame: true), .helped)

        // Through the shared runner, as the round's screen does it. No voice, so nothing is said.
        let ctx = try context()
        for id in ["gato", "mesa"] { store.place("es", "w:" + id, box: 3) }
        clock.now = clock.now.addingTimeInterval(30 * 24 * 3600)      // both are ready to grow again
        let rounds: [any LangRound] = [
            LangEarsSameRound(key: "w:gato", other: "w:pato", same: false, replay: "gato. pato"),
            LangEarsSameRound(key: "w:mesa", other: "w:mesa", same: true, replay: "mesa. mesa"),
        ]
        let model = LangRunnerModel(ctx: ctx, rounds: rounds)

        // "Different" words, and the child says "same".
        model.answered(LangEars.result(same: false, saidSame: true))
        XCTAssertEqual(model.api?.result, .helped)
        let gato = store.item("es", "w:gato")
        XCTAssertEqual(gato.b, 3)                                     // no box lost
        XCTAssertEqual(gato.lapses, 0)
        XCTAssertEqual(gato.n, 1)
        XCTAssertEqual(gato.ok, 0)
        XCTAssertEqual(gato.sk.l, [0, 1])
        XCTAssertEqual(store.item("es", "w:pato").n, 0)               // only the first word is scored
        XCTAssertEqual(model.steps.count, 2)                          // and it does not come back

        model.advance()
        // The same word twice, and the child says "same".
        model.answered(LangEars.result(same: true, saidSame: true))
        XCTAssertEqual(model.api?.result, .right)
        let mesa = store.item("es", "w:mesa")
        XCTAssertEqual(mesa.b, 4)
        XCTAssertEqual(mesa.n, 1)
        XCTAssertEqual(mesa.ok, 1)
        XCTAssertEqual(mesa.sk.l, [1, 1])
        model.advance()
        XCTAssertTrue(model.finished)
        XCTAssertEqual(model.practised, ["w:gato", "w:mesa"])
    }

    // MARK: Which one is it

    func testWhichRoundsOfferTwoSoundAlikes() throws {
        let ctx = try context(voice: try anyVoice())
        meet(words.map { $0.id })
        let round = try XCTUnwrap(LangEars.whichRound(ctx, "w:gato"))
        XCTAssertEqual(round.prompt, .hear)
        XCTAssertEqual(round.answers, .picture)
        XCTAssertEqual(round.skill, .l)
        XCTAssertEqual(Set(round.options), ["w:gato", "w:pato"])      // the nearest in sound

        // From box 4 the two choices are written words.
        store.place("es", "w:gato", box: 4)
        let reader = try XCTUnwrap(LangEars.whichRound(ctx, "w:gato"))
        XCTAssertEqual(reader.answers, .text)
        XCTAssertEqual(reader.skill, .r)
        XCTAssertEqual(reader.options.count, 2)
        XCTAssertNil(LangEars.whichRound(ctx, "w:nothing"))
        // "papá" and "papa" sound just the same: they are never the two choices of one listening round.
        let papa = try XCTUnwrap(LangEars.whichRound(ctx, "w:papa1"))
        XCTAssertFalse(papa.options.contains("w:papa2"), "\(papa.options)")
        XCTAssertEqual(papa.options.count, 2)

        var generator = LangRandom(seed: 5)
        let rounds = LangEars.whichRounds(ctx, pairs: LangEars.pairs(ctx), using: &generator)
        XCTAssertEqual(rounds.count, 6)
        XCTAssertEqual(Set(rounds.map { $0.key }).count, 6)
        for round in rounds {
            XCTAssertEqual(round.options.count, 2, round.key)
            XCTAssertTrue(round.options.contains(round.key))
        }
        XCTAssertEqual(LangEars.rounds(ctx, game: .which).count, 6)
        XCTAssertEqual(LangEars.rounds(ctx, game: .same).count, 6)
    }

    // MARK: The feature

    func testTheFeatureIsNotOfferedWithoutAVoice() throws {
        let feature = LangEars.feature
        XCTAssertEqual(feature.id, "ears")
        XCTAssertEqual(feature.title, "Careful ears")
        XCTAssertEqual(feature.order, 9)
        XCTAssertNotEqual(LanguageIcon.parse(feature.icon), .letter)

        // Belize Kriol and devices with no voice: all listening, so no tile and no rounds.
        let quiet = try context()
        meet(words.map { $0.id })
        XCTAssertFalse(feature.available(quiet))
        XCTAssertNil(feature.makeRound?(quiet, "w:gato"))
        XCTAssertNil(LangEars.whichRound(quiet, "w:gato"))
        XCTAssertTrue(LangEars.rounds(quiet, game: .which).isEmpty)
        XCTAssertTrue(LangEars.rounds(quiet, game: .same).isEmpty)

        let voiced = try context(voice: try anyVoice())
        XCTAssertTrue(feature.available(voiced))
        XCTAssertEqual(feature.makeRound?(voiced, "w:gato")?.key, "w:gato")
    }
}
