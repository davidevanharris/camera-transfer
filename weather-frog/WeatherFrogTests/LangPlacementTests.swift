import XCTest
import SwiftUI
import AVFoundation
@testable import WeatherFrog

/// Language Animals "plus", feature 14: Quick Peek. The same cases as web/tests/test_langplus_placement.py:
/// sampling, placement writes, early stop, never lowering a box, the placed flag, and agreement with the
/// level card (LangLevel.swift). Every test uses its own UserDefaults suite and a clock it controls.
/// Nothing is ever spoken: where a test needs "this device has a voice", any system voice stands in.
final class LangPlacementTests: XCTestCase {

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
        suiteName = "LangPlacementTests-" + UUID().uuidString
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

    // MARK: Content: five groups of four words, every word with its own picture except g3w1.

    private func json(code: String = "zz", dir: String = "ltr") -> String {
        var words: [String] = []
        for (gi, g) in ["g1", "g2", "g3", "g4", "g5"].enumerated() {
            for i in 1...4 {
                let n = gi * 4 + i
                let id = "\(g)w\(i)"
                let icon = id == "g3w1" ? "" : n <= 10 ? "\"icon\": \"dots:\(n)\"," : "\"icon\": \"swatch:#\(String(format: "%02x", n * 11))4080\","
                words.append("{ \"id\": \"\(id)\", \"group\": \"\(g)\", \(icon) \"t\": \"palabra\(n)\", \"en\": \"word \(n)\", \"say\": \"say \(n)\" }")
            }
        }
        let groups = ["g1", "g2", "g3", "g4", "g5"].map { "{ \"id\": \"\($0)\", \"t\": \"Grupo \($0)\", \"en\": \"Group \($0)\" }" }
        return """
        {
          "language": { "code": "\(code)", "en": "Test", "own": "Test", "dir": "\(dir)", "voices": ["\(code)"] },
          "groups": [\(groups.joined(separator: ","))],
          "words": [\(words.joined(separator: ","))],
          "phrases": [ { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." }, { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" } ]
        }
        """
    }

    private func context(voice: AVSpeechSynthesisVoice? = nil, code: String = "zz", dir: String = "ltr") throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json(code: code, dir: dir).utf8)))
        return LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store, animalsToday: [],
                               animalOrder: [], voiceLookup: { _ in voice })
    }

    private func anyVoice() throws -> AVSpeechSynthesisVoice {
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first else {
            throw XCTSkip("This device has no system voice to stand in for the language's voice.")
        }
        return voice
    }

    private func K(_ ids: [String]) -> [String] { ids.map { "w:" + $0 } }

    private let firstTen = ["w:g1w1", "w:g2w1", "w:g3w2", "w:g4w1", "w:g5w1", "w:g1w2", "w:g2w2", "w:g3w3", "w:g4w2", "w:g5w2"]

    private func boxes(_ keys: [String], code: String = "zz") -> [Int] { keys.map { store.item(code, $0).b } }

    // MARK: Sampling

    func testSamplingTakesOneWordFromEveryGroupThenASecond() throws {
        let ctx = try context()
        XCTAssertEqual(LangPlacement.sample(ctx), firstTen)
        XCTAssertEqual(LangPlacement.sample(ctx, size: 4), Array(firstTen.prefix(4)))
        XCTAssertEqual(LangPlacement.sample(ctx, perGroup: 1), Array(firstTen.prefix(5)))
        XCTAssertEqual(LangPlacement.sample(ctx, size: 0), [])
        XCTAssertEqual(LangPlacement.sample(ctx, size: 16).count, 10, "never more than two words from one group")
        XCTAssertFalse(LangPlacement.sample(ctx).contains("w:g3w1"), "a word with no picture is never asked")
        // A word only met is still asked; a sprout already is not.
        _ = store.record("zz", "w:g2w1", skill: .l, result: .seen)
        store.place("zz", "w:g1w1", box: 2)
        XCTAssertEqual(LangPlacement.sample(ctx), K(["g1w2", "g2w1", "g3w2", "g4w1", "g5w1", "g1w3", "g2w2", "g3w3", "g4w2", "g5w2"]))
    }

    func testRoundsHearOrReadAndOfferThreeDifferentPictures() throws {
        let voiced = try context(voice: try anyVoice())
        let rounds = LangPlacement.rounds(voiced)
        XCTAssertEqual(rounds.map { $0.key }, firstTen)
        for round in rounds {
            XCTAssertEqual(round.prompt, .hear)
            XCTAssertEqual(round.options.count, 3)
            XCTAssertEqual(Set(round.options).count, 3)
            XCTAssertTrue(round.options.contains(round.key))
            XCTAssertTrue(round.options.allSatisfy { voiced.get($0)?.hasPicture ?? false })
        }
        let quiet = try context()
        XCTAssertEqual(LangPlacement.round(quiet, "w:g1w1")?.prompt, .text, "no voice: the written word instead")
        XCTAssertEqual(LangPlacement.round(quiet, "w:g1w1")?.options.count, 3)
        XCTAssertNil(LangPlacement.round(quiet, "w:g3w1"), "no picture, no round")
        XCTAssertNil(LangPlacement.round(quiet, "w:nothing"))
    }

    func testRightToLeftLanguageSamplesTheSameWay() throws {
        let ctx = try context(code: "he", dir: "rtl")
        XCTAssertEqual(ctx.dir, "rtl")
        XCTAssertEqual(LangPlacement.sample(ctx), firstTen)
        XCTAssertEqual(LangPlacement.round(ctx, "w:g1w1")?.options.count, 3)
    }

    // MARK: Placement writes

    func testARightAnswerPlacesBoxTwoDueTomorrowAndIsNotNew() throws {
        let ctx = try context()
        var game = LangPlacementGame(LangPlacement.sample(ctx))
        let outcome = try XCTUnwrap(LangPlacement.answer(ctx, &game, right: true))
        XCTAssertEqual(outcome.box, 2)
        XCTAssertEqual(outcome.prevBox, 0)
        XCTAssertTrue(outcome.promoted)
        let item = store.item("zz", "w:g1w1")
        XCTAssertEqual(item.b, 2)
        XCTAssertEqual(item.due, store.dayStart(daysAhead: 1), "due tomorrow at 04:00")
        XCTAssertEqual(item.up, store.today)
        XCTAssertEqual([item.n, item.ok, item.seen, item.lapses], [0, 0, 0, 0], "no answer is counted")
        XCTAssertEqual(store.newLeftToday("zz"), store.settings.newPerDay, "a placed word is not one of today's new words")
        XCTAssertEqual(store.due("zz", keys: ctx.keys("w")), [], "placed words wait until tomorrow")
        // A miss saves nothing at all.
        XCTAssertNil(LangPlacement.answer(ctx, &game, right: false))
        XCTAssertEqual(Array(store.load("zz").items.keys), ["w:g1w1"])
        XCTAssertEqual(game.at, 2)
        XCTAssertEqual(game.right, ["w:g1w1"])
        XCTAssertEqual(game.missed, ["w:g2w1"])
        XCTAssertEqual(game.run, 1)
        XCTAssertFalse(game.over)
    }

    // MARK: Early stop

    func testThreeMissesInARowEndTheGame() throws {
        let ctx = try context()
        var game = LangPlacementGame(LangPlacement.sample(ctx))
        for right in [true, false, false, true, false, false] { LangPlacement.answer(ctx, &game, right: right) }
        XCTAssertEqual([game.at, game.run], [6, 2])
        XCTAssertFalse(game.over)
        LangPlacement.answer(ctx, &game, right: false)
        XCTAssertEqual([game.at, game.run], [7, 3])
        XCTAssertTrue(game.over)
        XCTAssertTrue(game.early)
        XCTAssertEqual(game.right, ["w:g1w1", "w:g4w1"])
        XCTAssertNil(LangPlacement.answer(ctx, &game, right: true), "nothing more is taken after the end")
        XCTAssertEqual(game.at, 7)
        let result = LangPlacement.finish(ctx, game)
        XCTAssertEqual(result, LangPlacementResult(groups: [], extra: [], early: true))
        XCTAssertEqual(store.settings.placed["zz"], true)

        var whole = LangPlacementGame(LangPlacement.sample(ctx))
        for i in 0..<10 { whole.step(i % 3 != 2) }
        XCTAssertTrue(whole.over)
        XCTAssertFalse(whole.early, "misses that are not in a row do not end it")
        XCTAssertEqual([whole.right.count, whole.missed.count], [7, 3])

        var empty = LangPlacementGame([])
        XCTAssertTrue(empty.over)
        empty.step(true)
        XCTAssertEqual(empty.at, 0)
    }

    // MARK: Never lowers a box

    func testGroupsArePlacedFromEightRightAndNoBoxIsLowered() throws {
        let ctx = try context()
        XCTAssertEqual([10, 16, 5, 2].map(LangPlacement.passMark), [8, 8, 4, 2])
        store.place("zz", "w:g1w4", box: 4)
        let highDue = store.item("zz", "w:g1w4").due
        _ = store.record("zz", "w:g2w3", skill: .l, result: .seen)   // a seed
        var game = LangPlacementGame(LangPlacement.sample(ctx))
        let misses = Set(K(["g5w1", "g5w2"]))
        for key in game.keys { LangPlacement.answer(ctx, &game, right: !misses.contains(key)) }
        let result = LangPlacement.finish(ctx, game)
        XCTAssertEqual(result.groups, ["g1", "g2", "g3", "g4"])
        XCTAssertEqual(result.extra, K(["g1w3", "g2w3", "g2w4", "g3w1", "g3w4", "g4w3", "g4w4"]))
        XCTAssertEqual(boxes(ctx.keys("w", group: "g1")), [2, 2, 2, 4], "a flower stays a flower")
        XCTAssertEqual(store.item("zz", "w:g1w4").due, highDue)
        XCTAssertEqual(boxes(ctx.keys("w", group: "g2")), [2, 2, 2, 2])
        XCTAssertEqual(boxes(ctx.keys("w", group: "g5")), [0, 0, 0, 0], "a missed group is left alone")
        XCTAssertEqual(LangPlacement.finish(ctx, game).extra, [], "a second time moves nothing")

        var one = LangPlacementGame(["w:g1w4"])
        let kept = try XCTUnwrap(LangPlacement.answer(ctx, &one, right: true))
        XCTAssertEqual([kept.box, store.item("zz", "w:g1w4").b], [4, 4])
        XCTAssertFalse(kept.promoted)
    }

    func testUnderEightRightOnlyTheRightWordsArePlacedUnlessGroupByGroup() throws {
        let ctx = try context()
        let misses = Set(K(["g4w1", "g5w1", "g5w2"]))
        var game = LangPlacementGame(LangPlacement.sample(ctx))
        for key in game.keys { LangPlacement.answer(ctx, &game, right: !misses.contains(key)) }
        let result = LangPlacement.finish(ctx, game)
        XCTAssertEqual(result.groups, [])
        XCTAssertEqual(boxes(K(["g1w1", "g1w2", "g1w3", "g1w4", "g4w1", "g4w2"])), [2, 2, 0, 0, 0, 2])
        let byGroup = LangPlacement.finish(ctx, game, perGroup: true)
        XCTAssertEqual(byGroup.groups, ["g1", "g2", "g3"])
        XCTAssertEqual(byGroup.extra, K(["g1w3", "g1w4", "g2w3", "g2w4", "g3w1", "g3w4"]))
        XCTAssertEqual(boxes(K(["g1w3", "g3w1", "g4w3", "g5w3"])), [2, 2, 0, 0])

        var half = LangPlacementGame(K(["g1w1", "g2w1", "g2w2"]))
        for _ in 0..<3 { half.step(true) }
        XCTAssertEqual(LangPlacement.knownGroups(ctx, half, perGroup: true), ["g2"], "one asked word is not enough")
    }

    // MARK: The placed flag and the level card

    func testPlacedFlagAndAvailability() throws {
        let quiet = try context()
        let voiced = try context(voice: try anyVoice())
        XCTAssertEqual(LangPlacement.placedState(voiced), .never)
        XCTAssertTrue(LangPlacement.available(voiced))
        XCTAssertFalse(LangPlacement.available(quiet), "not offered where the language has no voice")
        store.setLearnerLevel(.starting, for: "zz")
        XCTAssertFalse(LangPlacement.available(voiced), "\"I'm just starting\": not offered")
        store.setLearnerLevel(.someWords, for: "zz")
        XCTAssertTrue(LangPlacement.available(voiced))
        store.settings.placed = ["yy": true]
        LangPlacement.again(quiet)
        XCTAssertEqual(LangPlacement.placedState(quiet), .asked)
        XCTAssertTrue(LangPlacement.available(quiet), "a grown-up asked for it: also with no voice")
        XCTAssertEqual(store.settings.placed, ["yy": true, "zz": false])
        LangPlacement.markPlaced(voiced)
        XCTAssertEqual(store.settings.placed, ["yy": true, "zz": true], "another language's mark is kept")
        XCTAssertFalse(LangPlacement.available(voiced))
        store.reset("zz")
        XCTAssertEqual(LangPlacement.placedState(voiced), .never)
        XCTAssertEqual(store.settings.placed["yy"], true)
        for key in voiced.keys("w") { store.place("zz", key, box: 2) }
        XCTAssertFalse(LangPlacement.available(voiced), "with nothing left to ask there is no tile")
    }

    func testPlanAgreesWithTheLevelCard() throws {
        let ctx = try context()
        XCTAssertEqual(LangPlacement.plan(ctx), LangPlacementPlan(size: 10, perGroup: false, ask: true))
        store.setLearnerLevel(.someWords, for: "zz")
        XCTAssertEqual(LangPlacement.plan(ctx), LangPlacementPlan(size: levelPlan(.someWords).sampleSize, perGroup: false, ask: false))
        store.setLearnerLevel(.aLot, for: "zz")
        XCTAssertEqual(LangPlacement.plan(ctx), LangPlacementPlan(size: levelPlan(.aLot).sampleSize, perGroup: levelPlan(.aLot).perGroup, ask: false))
        XCTAssertEqual(LangPlacement.plan(ctx).size, 16)
        XCTAssertTrue(LangPlacement.plan(ctx).perGroup)
        store.clearLearnerLevel("zz")
        LangPlacement.again(ctx)
        XCTAssertFalse(LangPlacement.plan(ctx).ask, "started again by a grown-up: straight to the words")
        // The level check's own end marks the language as placed, so the first question is not asked twice.
        store.settings.placed = [:]
        store.finishLevelCheck(ctx, said: .someWords, answers: [])
        XCTAssertEqual(LangPlacement.placedState(ctx), .done)
        XCTAssertFalse(LangPlacement.available(ctx))
    }

    func testTheFeatureIsRegistered() {
        let feature = LangPlacement.feature
        XCTAssertEqual(feature.id, "placement")
        XCTAssertEqual(feature.title, "Quick peek")
        XCTAssertEqual(feature.order, 14)
        XCTAssertNil(feature.makeRound)
        XCTAssertTrue(LangPlusRegistry.builtIn().contains { $0.id == "placement" })
    }

    func testNoWordingCountsOrJudges() {
        let all = [LangPlacement.Words.ask, LangPlacement.Words.yes, LangPlacement.Words.no, LangPlacement.Words.game,
                   LangPlacement.Words.early, LangPlacement.Words.end, LangPlacement.Words.done].joined(separator: " ").lowercased()
        for banned in ["wrong", "score", "test", "fail", "points", "streak"] {
            XCTAssertFalse(all.contains(banned), banned)
        }
        XCTAssertNil(all.rangeOfCharacter(from: .decimalDigits))
    }
}
