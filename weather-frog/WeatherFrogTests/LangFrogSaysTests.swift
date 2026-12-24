import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 7: Frog Says. Which commands a sitting asks and how (shown first, then
/// only said), the sitting-down list, what is saved for each way a round can end, tricky mode, and that the
/// feature is not offered without commands. Every test uses its own UserDefaults suite, a clock it controls
/// and a language with no voice, so nothing is spoken and nothing waits for real time.
final class LangFrogSaysTests: XCTestCase {

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangFrogSaysTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 24
        parts.hour = 10
        let now = calendar.date(from: parts) ?? Date(timeIntervalSince1970: 1_798_000_000)
        store = LangProgressStore(defaults: defaults, clock: { now }, calendar: calendar)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    // MARK: A small made-up language

    private func packJSON(withPlease: Bool = true) -> String {
        let please = withPlease ? #", { "id": "please", "group": "hello", "t": "por favor", "en": "please" }"# : ""
        return """
        {
          "language": { "code": "zz", "en": "Test", "own": "Test", "dir": "ltr", "voices": ["zz"] },
          "animals": { "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" } },
          "groups": [ { "id": "actions", "en": "Actions" }, { "id": "body", "en": "Body" }, { "id": "hello", "en": "Hello" } ],
          "words": [
            { "id": "hops", "group": "actions", "t": "salta", "en": "hops", "icon": "animal:glass-manduriacu:1" },
            { "id": "walks", "group": "actions", "t": "camina", "en": "walks", "icon": "dots:2" },
            { "id": "head", "group": "body", "t": "la cabeza", "en": "the head" }\(please)
          ],
          "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
          "phrases": [ { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." } ]
        }
        """
    }

    private let allCommands: [LangPlusCommand] = [
        LangPlusCommand(id: "jump", t: "¡Salta!", en: "Jump!", say: "SAL-ta", word: "w:hops"),
        LangPlusCommand(id: "walk", t: "¡Camina!", en: "Walk!", say: "ca-MI-na", word: "w:walks"),
        LangPlusCommand(id: "sleep", t: "¡Duerme!", en: "Sleep!", say: "DUER-me", word: "w:sleeps"),
        LangPlusCommand(id: "wave", t: "¡Saluda!", en: "Wave!", say: "sa-LU-da"),
        LangPlusCommand(id: "clap", t: "¡Aplaude!", en: "Clap your hands!", say: "a-PLAU-de"),
        LangPlusCommand(id: "touchHead", t: "¡Toca tu cabeza!", en: "Touch your head!", say: "TO-ca", word: "w:head"),
        LangPlusCommand(id: "touchNose", t: "¡Toca tu nariz!", en: "Touch your nose!", say: "TO-ca", word: "w:nose"),
        LangPlusCommand(id: "spin", t: "¡Gira!", en: "Spin around!", say: "HI-ra")
    ]

    private func plus(_ commands: [LangPlusCommand]) -> LangPlusContent {
        var content = LangPlusContent()
        content.code = "zz"
        content.commands = commands
        return content
    }

    private func context(plus: LangPlusContent?, withPlease: Bool = true) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(packJSON(withPlease: withPlease).utf8)))
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store, animalsToday: ["golden"],
                               animalOrder: ["golden"], voiceLookup: { _ in nil })
    }

    /// Saves a plan the way playing it would: shown rounds as "seen", the others as "right".
    private func play(_ steps: [LangFrogSaysStep]) {
        for step in steps {
            store.record("zz", step.key, skill: .l, result: step.mode == .show ? .seen : .right)
        }
    }

    /// The round the feature lends to others, or nil.
    private func lentRound(_ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        guard let make = LangFrogSays.feature.makeRound else { return nil }
        return make(ctx, key)
    }

    private func ids(_ steps: [LangFrogSaysStep]) -> [String] {
        steps.map { LangPlusContext.itemID(of: $0.key) }
    }

    private func hasNeighbours(_ steps: [LangFrogSaysStep]) -> Bool {
        guard steps.count > 1 else { return false }
        return (1..<steps.count).contains { steps[$0].key == steps[$0 - 1].key }
    }

    // MARK: Unavailable without commands

    func testUnavailableWithoutCommands() throws {
        let feature = LangFrogSays.feature
        XCTAssertEqual(feature.id, "frogsays")
        XCTAssertEqual(feature.title, "Frog Says")
        XCTAssertEqual(feature.order, 7)

        let none = try context(plus: nil)
        XCTAssertFalse(feature.available(none))
        XCTAssertTrue(LangFrogSays.plan(none).isEmpty)
        XCTAssertTrue(LangFrogSays.rounds(none).isEmpty)
        XCTAssertNil(lentRound(none, "c:jump"))
        none.features = [feature]
        XCTAssertTrue(LangPlusRegistry.available(none).isEmpty)

        let empty = try context(plus: plus([]))
        XCTAssertFalse(feature.available(empty))

        let ctx = try context(plus: plus(allCommands))
        XCTAssertTrue(feature.available(ctx))
        XCTAssertEqual(LangFrogSays.commandKeys(ctx).count, 8)
        ctx.features = [feature]
        XCTAssertEqual(LangPlusRegistry.available(ctx).map { $0.id }, ["frogsays"])
        XCTAssertEqual(LangPlusRegistry.round("frogsays", ctx, "c:jump")?.key, "c:jump")
        XCTAssertNil(lentRound(ctx, "w:hops"))
        XCTAssertNil(lentRound(ctx, "c:nothing"))
        XCTAssertNil(LangFrogSays.round(ctx, "a:golden"))

        let round = try XCTUnwrap(LangFrogSays.round(ctx, "c:jump"))
        XCTAssertEqual(round.mode, .show)
        XCTAssertEqual(round.skill, .l)
        XCTAssertEqual(round.word, "w:hops")
        XCTAssertEqual(round.peekText, "Jump!")
        XCTAssertEqual(round.replayText, "¡Salta!")
        XCTAssertEqual(round.motion, .bounce)
        XCTAssertNil(round.please)

        // A link to a word the language does not have is dropped; no link means today's animal is shown.
        XCTAssertNil(LangFrogSays.linkedWord(ctx, "c:sleep"))
        XCTAssertNil(LangFrogSays.linkedWord(ctx, "c:wave"))
        XCTAssertEqual(LangFrogSays.linkedWord(ctx, "c:touchHead"), "w:head")
        XCTAssertEqual(LangFrogSays.pictureSpec(ctx, "c:jump"), "animal:glass-manduriacu:1")
        XCTAssertEqual(LangFrogSays.pictureSpec(ctx, "c:walk"), "dots:2")
        XCTAssertEqual(LangFrogSays.pictureSpec(ctx, "c:touchHead"), "animal:golden")
        XCTAssertEqual(LangFrogSays.pictureSpec(ctx, "c:spin"), "animal:golden")
        XCTAssertEqual(["jump", "walk", "sleep", "wave", "clap", "touchHead", "touchNose", "spin", "other"].map { LangFrogSays.motion(for: $0) },
                       [.bounce, .sway, .sway, .sway, .bounce, .bounce, .bounce, .spin, .bounce])
    }

    // MARK: Shown first, then only said

    func testCommandsAreShownTwiceAndThenOnlySaid() throws {
        let ctx = try context(plus: plus(allCommands))

        let first = LangFrogSays.plan(ctx)
        XCTAssertEqual(ids(first), ["jump", "walk", "sleep", "jump", "walk", "sleep", "jump", "walk"])
        XCTAssertEqual(first.map { $0.mode }, [.show, .show, .show, .show, .show, .show, .listen, .listen])
        XCTAssertFalse(hasNeighbours(first))
        XCTAssertNil(defaults.data(forKey: "langProgress.v1.zz"))            // planning saves nothing

        play(first)
        XCTAssertEqual(["c:jump", "c:walk", "c:sleep", "c:wave"].map { LangFrogSays.timesMet(ctx, $0) }, [3, 3, 2, 0])

        let second = LangFrogSays.plan(ctx)
        XCTAssertEqual(ids(second), ["jump", "wave", "walk", "clap", "wave", "sleep", "clap", "touchHead"])
        XCTAssertEqual(second.map { $0.mode }, [.listen, .show, .listen, .show, .show, .listen, .show, .show])
        XCTAssertFalse(hasNeighbours(second))

        // Once every command has been met twice, all eight are only said.
        play(second)
        play(LangFrogSays.plan(ctx))
        play(LangFrogSays.plan(ctx))
        play(LangFrogSays.plan(ctx))
        let later = LangFrogSays.plan(ctx)
        XCTAssertTrue(later.allSatisfy { $0.mode == .listen })
        XCTAssertEqual(Set(later.map { $0.key }).count, 8)
        XCTAssertFalse(hasNeighbours(later))
        XCTAssertEqual(LangFrogSays.plan(ctx, rounds: 3).count, 3)
        XCTAssertTrue(LangFrogSays.plan(ctx, rounds: 0).isEmpty)
        XCTAssertEqual(LangFrogSays.rounds(ctx).count, 8)
        XCTAssertEqual((lentRound(ctx, "c:jump") as? LangFrogSaysRound)?.mode, .listen)
    }

    func testOneCommandAloneIsStillPlayed() throws {
        let ctx = try context(plus: plus([allCommands[0]]))
        XCTAssertEqual(LangFrogSays.plan(ctx, rounds: 4).map { $0.mode }, [.show, .show, .listen, .listen])
    }

    // MARK: Sitting down

    func testSittingModeUsesHandActionsOnly() throws {
        let ctx = try context(plus: plus(allCommands))
        XCTAssertEqual(LangFrogSays.sittingIDs, ["wave", "clap", "touchHead", "touchNose"])
        XCTAssertEqual(LangFrogSays.commandKeys(ctx, sitting: true), ["c:wave", "c:clap", "c:touchHead", "c:touchNose"])

        let steps = LangFrogSays.plan(ctx, sitting: true)
        XCTAssertEqual(ids(steps), ["wave", "clap", "touchHead", "wave", "clap", "touchHead", "wave", "clap"])
        XCTAssertEqual(steps.map { $0.mode }, [.show, .show, .show, .show, .show, .show, .listen, .listen])
        XCTAssertFalse(hasNeighbours(steps))
        XCTAssertEqual(LangFrogSays.rounds(ctx, sitting: true).map { $0.key },
                       ["c:wave", "c:clap", "c:touchHead", "c:wave", "c:clap", "c:touchHead", "c:wave", "c:clap"])

        // A language whose file has no hand actions has nothing to play sitting down.
        let noHands = try context(plus: plus([allCommands[0], allCommands[7]]))
        XCTAssertTrue(LangFrogSays.commandKeys(noHands, sitting: true).isEmpty)
        XCTAssertTrue(LangFrogSays.plan(noHands, sitting: true).isEmpty)
    }

    // MARK: What is saved

    func testStoreCallsForEachWayARoundCanEnd() throws {
        let ctx = try context(plus: plus(allCommands))
        let made: [LangFrogSaysRound] = try [
            XCTUnwrap(LangFrogSays.round(ctx, "c:jump", mode: .show)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:sleep", mode: .show)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:walk", mode: .listen)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:wave", mode: .listen)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:clap", mode: .listen)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:spin", mode: .listen))
        ]
        let runner = LangRunnerModel(ctx: ctx, rounds: made)
        func state(_ index: Int) throws -> LangFrogSaysState {
            XCTAssertEqual(runner.index, index)
            return LangFrogSaysState(round: made[index], api: try XCTUnwrap(runner.api))
        }

        // 1. Said and shown at once: "seen" for the command and for its word; the runner moves on.
        var s = try state(0)
        XCTAssertTrue(s.revealed)
        XCTAssertEqual(s.buttons, [.did])
        s.tap(.did)
        XCTAssertEqual(store.item("zz", "w:hops").seen, 1)
        XCTAssertEqual(store.item("zz", "c:jump").seen, 1)
        XCTAssertEqual(store.item("zz", "c:jump").n, 0)

        // 2. Shown, but its word is not in the language file: only the command is saved.
        s = try state(1)
        XCTAssertNil(made[1].word)
        s.tap(.did)
        XCTAssertEqual(store.item("zz", "c:sleep").seen, 1)
        XCTAssertEqual(store.item("zz", "w:sleeps").b, 0)

        // 3. Only said: the picture waits; "I did it!" brings it; "Yes!" is "right".
        s = try state(2)
        XCTAssertFalse(s.revealed)
        s.tap(.still)                                                 // not a button in this round
        s.tap(.yes)
        XCTAssertFalse(s.revealed)
        s.tap(.did)
        XCTAssertTrue(s.revealed)
        XCTAssertEqual(s.question, "Did you do the same?")
        XCTAssertEqual(s.buttons, [.yes, .again])
        XCTAssertEqual(s.moves, 1)
        XCTAssertEqual(store.item("zz", "c:walk").b, 0)               // nothing saved until the child says so
        s.tap(.yes)
        XCTAssertEqual(runner.api?.result, .right)
        var item = store.item("zz", "c:walk")
        XCTAssertEqual([item.n, item.ok], [1, 1])
        XCTAssertEqual(item.sk.l, [1, 1])
        s.tap(.again)                                                 // after the answer nothing more happens
        XCTAssertEqual(s.moves, 1)
        runner.advance()

        // 4. "Show me again" shows it again; the round is then saved as "helped", once.
        s = try state(3)
        s.tap(.did)
        s.tap(.again)
        s.tap(.again)
        XCTAssertEqual(s.moves, 3)
        XCTAssertEqual(s.buttons, [.nowDid, .again])
        XCTAssertEqual(store.item("zz", "c:wave").n, 0)
        s.tap(.nowDid)
        XCTAssertEqual(runner.api?.result, .helped)
        item = store.item("zz", "c:wave")
        XCTAssertEqual([item.n, item.ok], [1, 0])
        XCTAssertEqual(item.sk.l, [0, 1])
        runner.advance()

        // 5. The quiet wait only brings the answer: nothing is saved until the child says so.
        s = try state(4)
        s.quiet()
        XCTAssertTrue(s.revealed)
        XCTAssertEqual(s.buttons, [.yes, .again])
        XCTAssertEqual(store.item("zz", "c:clap").b, 0)
        s.quiet()                                                     // a second time changes nothing
        XCTAssertEqual(s.moves, 1)
        s.tap(.yes)
        XCTAssertEqual(store.item("zz", "c:clap").ok, 1)
        runner.advance()

        // 6. A peek at the English turns "right" into "helped" (the runner's rule).
        s = try state(5)
        XCTAssertEqual(runner.peekText, "Spin around!")
        runner.peek()
        s.tap(.did)
        s.tap(.yes)
        item = store.item("zz", "c:spin")
        XCTAssertEqual([item.n, item.ok], [1, 0])
        runner.advance()

        XCTAssertTrue(runner.finished)
        XCTAssertEqual(runner.practised, ["c:jump", "c:sleep", "c:walk", "c:wave", "c:clap", "c:spin"])
        // Frog Says never saves "wrong".
        XCTAssertEqual(store.load("zz").items.values.map { $0.lapses }.reduce(0, +), 0)
    }

    func testAfterLeavingARoundNothingMoreIsSaved() throws {
        let ctx = try context(plus: plus(allCommands))
        let round = try XCTUnwrap(LangFrogSays.round(ctx, "c:walk", mode: .listen))
        let runner = LangRunnerModel(ctx: ctx, rounds: [round])
        let state = LangFrogSaysState(round: round, api: try XCTUnwrap(runner.api))
        state.leave()
        state.quiet()
        state.tap(.did)
        XCTAssertFalse(state.revealed)
        XCTAssertEqual(store.item("zz", "c:walk").b, 0)
    }

    // MARK: Tricky mode

    func testTrickyModeIsOffUntilAGrownUpTurnsItOn() throws {
        let two = plus([allCommands[0], allCommands[1]])
        let ctx = try context(plus: two)
        for key in ["c:jump", "c:walk"] {
            store.record("zz", key, skill: .l, result: .seen)
            store.record("zz", key, skill: .l, result: .seen)
        }
        let allListen = Array(repeating: LangFrogSaysMode.listen, count: 8)
        let allPlease = Array(repeating: LangFrogSaysMode.please, count: 8)

        // Off by default, whatever the level.
        store.place("zz", "c:jump", box: 5)
        XCTAssertFalse(store.settingBool(LangFrogSays.trickySetting))
        XCTAssertNil(LangFrogSays.pleaseKey(ctx))
        XCTAssertEqual(LangFrogSays.plan(ctx, chance: { 0 }).map { $0.mode }, allListen)
        let plain = try XCTUnwrap(LangFrogSays.round(ctx, "c:jump", mode: .trick))
        XCTAssertEqual(plain.mode, .listen)
        XCTAssertNil(plain.please)

        // On: only for commands at the top level, never the first round, at most two tricks a sitting.
        store.setSetting(LangFrogSays.trickySetting, .bool(true))
        XCTAssertEqual(LangFrogSays.pleaseKey(ctx), "w:please")
        XCTAssertEqual(LangFrogSays.plan(ctx, chance: { 0 }).map { $0.mode },
                       [.please, .listen, .trick, .listen, .trick, .listen, .please, .listen])
        store.place("zz", "c:walk", box: 5)
        XCTAssertEqual(LangFrogSays.plan(ctx, chance: { 0 }).map { $0.mode },
                       [.please, .trick, .trick, .please, .please, .please, .please, .please])
        XCTAssertEqual(LangFrogSays.plan(ctx, chance: { 0.9 }).map { $0.mode }, allPlease)

        // A language with no word for "please" has no trick rounds.
        let noWord = try context(plus: two, withPlease: false)
        XCTAssertNil(LangFrogSays.pleaseKey(noWord))
        XCTAssertEqual(LangFrogSays.plan(noWord, chance: { 0 }).map { $0.mode }, allListen)

        // The ways a tricky round can end: "right" or "helped", never "wrong".
        let made: [LangFrogSaysRound] = try [
            XCTUnwrap(LangFrogSays.round(ctx, "c:jump", mode: .trick)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:walk", mode: .trick)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:jump", mode: .please)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:walk", mode: .please)),
            XCTUnwrap(LangFrogSays.round(ctx, "c:jump", mode: .trick))
        ]
        XCTAssertEqual(made[0].please, "w:please")
        XCTAssertEqual(made[0].replayText, "¡Salta!")
        XCTAssertEqual(made[2].replayText, "¡Salta! por favor")
        XCTAssertEqual(made[2].peekText, "Jump! Please.")
        let before = store.item("zz", "c:jump").n
        let runner = LangRunnerModel(ctx: ctx, rounds: made)
        func state(_ index: Int) throws -> LangFrogSaysState {
            XCTAssertEqual(runner.index, index)
            return LangFrogSaysState(round: made[index], api: try XCTUnwrap(runner.api))
        }

        var s = try state(0)                                          // no "please", and the child stayed still
        XCTAssertEqual(s.buttons, [.did, .still])
        XCTAssertFalse(s.revealed)
        s.tap(.still)
        XCTAssertEqual(runner.api?.result, .right)
        XCTAssertTrue(s.still)
        XCTAssertTrue(s.question.contains("listened carefully"))
        runner.advance()

        s = try state(1)                                              // no "please", but the child moved
        s.tap(.did)
        XCTAssertEqual(s.buttons, [.next])
        XCTAssertNil(runner.api?.result)
        s.tap(.next)
        XCTAssertEqual(runner.api?.result, .helped)
        runner.advance()

        s = try state(2)                                              // "please", but the child stayed still
        s.tap(.still)
        XCTAssertTrue(s.revealed)
        XCTAssertFalse(s.still)
        XCTAssertEqual(s.buttons, [.nowDid, .again])
        s.tap(.nowDid)
        XCTAssertEqual(runner.api?.result, .helped)
        runner.advance()

        s = try state(3)                                              // "please", and the child did it
        s.tap(.did)
        s.tap(.yes)
        XCTAssertEqual(runner.api?.result, .right)
        runner.advance()

        s = try state(4)                                              // the quiet wait on a trick round
        s.quiet()
        XCTAssertTrue(s.still)
        XCTAssertEqual(s.buttons, [.yes, .moved])
        s.tap(.moved)
        XCTAssertEqual(runner.api?.result, .helped)
        runner.advance()
        XCTAssertTrue(runner.finished)

        let jump = store.item("zz", "c:jump")
        let walk = store.item("zz", "c:walk")
        XCTAssertEqual(jump.n - before, 3)
        XCTAssertEqual(jump.lapses + walk.lapses, 0)
    }
}
