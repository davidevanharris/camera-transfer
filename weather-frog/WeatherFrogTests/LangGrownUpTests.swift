import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 15: the grown-up area. The rules behind the screen: the numbers equal
/// store.summary, the microphone is off by default and only this area turns it on, clearing progress forgets one
/// language only, options persist, Quick peek can be asked for again, and nothing breaks with no voice or for a
/// right-to-left language. Every test uses its own UserDefaults suite and a clock it controls.
final class LangGrownUpTests: XCTestCase {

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
        suiteName = "LangGrownUpTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 24; parts.hour = 10
        clock = Clock(calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0))
        store = makeStore()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    private func makeStore() -> LangProgressStore {
        let clock = self.clock!
        return LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
    }

    private func pack(code: String = "es", dir: String = "ltr") -> String {
        """
        {
          "language": { "code": "\(code)", "en": "Test \(code)", "own": "Test", "dir": "\(dir)", "voices": ["\(code)"] },
          "animals": { "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" } },
          "groups": [ { "id": "weather", "en": "Weather" } ],
          "words": [
            { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "say": "el SOL", "icon": "wx:sun" },
            { "id": "moon", "group": "weather", "t": "la luna", "en": "the moon", "say": "la LOO-na", "icon": "wx:moon" },
            { "id": "rain", "group": "weather", "t": "la lluvia", "en": "the rain", "icon": "wx:rain" }
          ],
          "moods": { "sunny": { "t": "Hace sol.", "en": "It is sunny." } },
          "phrases": []
        }
        """
    }

    private func context(code: String = "es", dir: String = "ltr") throws -> LangPlusContext {
        let decoded = try XCTUnwrap(LanguagePack.decode(Data(pack(code: code, dir: dir).utf8)))
        let ctx = LangPlusContext(pack: decoded, plus: nil, loadsPlus: false, store: store,
                                  animalOrder: ["golden"], voiceLookup: { _ in nil })
        ctx.features = []
        return ctx
    }

    // MARK: Registry

    func testListedInTheRegistryAndAlwaysAvailable() throws {
        let feature = try XCTUnwrap(LangPlusRegistry.feature("grownup"))
        XCTAssertEqual(feature.order, 15)
        XCTAssertTrue(feature.available(try context()))
    }

    // MARK: Numbers

    func testReportEqualsStoreSummary() throws {
        let ctx = try context()
        store.record("es", "w:sun", skill: .l, result: .right)
        store.record("es", "w:moon", skill: .l, result: .wrong)
        store.record("es", "w:moon", skill: .l, result: .wrong)
        store.record("es", "w:rain", skill: .r, result: .wrong)
        store.recordSpeak("es", "a:golden", stars: 2)
        store.addTime("es", seconds: 150)
        let keys = LangGrownUp.allKeys(ctx)
        XCTAssertEqual(Set(keys), Set(["w:sun", "w:moon", "w:rain", "a:golden", "m:sunny"]))
        let report = LangGrownUp.report(ctx)
        XCTAssertEqual(report.summary, store.summary("es", keys: keys))
        XCTAssertEqual(report.total, 5)
        XCTAssertEqual(report.met, 4)
        XCTAssertEqual(report.levels, store.summary("es", keys: keys).levels)
        XCTAssertEqual(report.enjoy.map { $0.key }, ["w:moon", "w:rain"], "most help first")
        XCTAssertEqual(report.speakingTries, 1)
        XCTAssertEqual(report.bestStars, 2)
        XCTAssertEqual(report.secondsWeek, 150)
        XCTAssertEqual(report.minutesWeek, 3)
        XCTAssertEqual(report.visits, 1)
        XCTAssertEqual(report.practised[.l], 3)
        XCTAssertEqual(report.practised[.r], 1)
        XCTAssertEqual(report.practised[.s], 1)
    }

    func testNoWordsWords() {
        XCTAssertEqual(LangGrownUp.practisedLine(.l, 0), "Listening: not practised yet.")
        XCTAssertEqual(LangGrownUp.practisedLine(.s, 1), "Speaking: practised once.")
        let all = ([LangGrownUp.micLabel, LangGrownUp.micText, LangGrownUp.limitsNote] + LangGrownUp.tips
                   + LangGrownUp.limitsCan + LangGrownUp.limitsCannot).joined(separator: " ").lowercased()
        for bad in ["score", "streak", "%", "wrong", "fail"] {
            XCTAssertFalse(all.contains(bad), "no grades or failure words: \(bad)")
        }
        XCTAssertEqual(LangGrownUp.tips.count, 6)
    }

    // MARK: Microphone

    @MainActor
    func testMicOffByDefaultAndTurnedOnHere() async throws {
        let ctx = try context()
        XCTAssertFalse(store.settings.mic, "the microphone is off by default")
        XCTAssertNil(ctx.speech)
        XCTAssertNil(LangGrownUp.deviceMode(ctx).mode, "with no speaking helper the area says it cannot be used")
        await LangGrownUp.setMic(ctx, true)
        XCTAssertTrue(store.settings.mic)
        XCTAssertTrue(makeStore().settings.mic, "saved")
        await LangGrownUp.setMic(ctx, false)
        XCTAssertFalse(makeStore().settings.mic)
    }

    // MARK: Options and clearing

    func testOptionsPersist() throws {
        XCTAssertEqual(LangGrownUp.newPerDay(store), 6)
        XCTAssertTrue(LangGrownUp.guideAlways(store))
        XCTAssertFalse(store.settingBool(LangGrownUp.trickySetting))
        store.settings.newPerDay = 3
        store.settings.peek = "always"
        LangGrownUp.setGuideAlways(store, false)
        store.setSetting(LangGrownUp.trickySetting, .bool(true))
        LangGrownUp.playQuickPeekAgain(try context())
        let again = makeStore()
        XCTAssertEqual(LangGrownUp.newPerDay(again), 3)
        XCTAssertEqual(again.settings.peek, "always")
        XCTAssertFalse(LangGrownUp.guideAlways(again))
        XCTAssertTrue(again.settingBool(LangFrogSays.trickySetting))
        XCTAssertEqual(again.settings.placed["es"], false, "false: a grown-up asked for Quick peek again")
    }

    func testClearProgressForgetsOneLanguageOnly() throws {
        let ctx = try context()
        store.record("es", "w:sun", skill: .l, result: .right)
        store.record("pt", "w:sun", skill: .l, result: .right)
        XCTAssertEqual(LangGrownUp.otherLanguages(ctx).map { $0.code }, ["pt"])
        LangGrownUp.clearProgress(ctx)
        XCTAssertEqual(LangGrownUp.report(ctx).met, 0)
        XCTAssertEqual(makeStore().item("es", "w:sun").b, 0)
        XCTAssertGreaterThanOrEqual(makeStore().item("pt", "w:sun").b, 1)
    }

    // MARK: Hebrew, no voice

    func testRightToLeftWithNoVoice() throws {
        let ctx = try context(code: "he", dir: "rtl")
        XCTAssertTrue(ctx.isRightToLeft)
        XCTAssertFalse(ctx.hasVoice)
        store.record("he", "w:moon", skill: .l, result: .wrong)
        let report = LangGrownUp.report(ctx)
        XCTAssertEqual(report.enjoy.map { $0.key }, ["w:moon"])
        _ = LangGrownUpView(ctx: ctx).body
        XCTAssertTrue(LangGrownUp.levelLine(ctx).hasPrefix("Starting level: not chosen yet"))
    }
}
