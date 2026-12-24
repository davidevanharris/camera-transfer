import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 10: Weather Reporter. Every test uses its own UserDefaults suite, a clock
/// it controls and a pretend "listen" function, so the microphone is never opened and nothing here touches
/// the app's real saved data.
final class LangReporterTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    /// Notes which pretend takes were played and let go.
    private final class TakeLog {
        var made = 0
        var played: [Int] = []
        var released: [Int] = []
        var resume: ((LangSpeechAttempt, LangReporterTake?) -> Void)?

        func take() -> LangReporterTake {
            made += 1
            let n = made
            return LangReporterTake(play: { [weak self] in self?.played.append(n) },
                                    release: { [weak self] in self?.released.append(n) })
        }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangReporterTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 24; parts.hour = 10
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

    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": { "golden": { "t": "la rana dorada", "en": "the golden frog", "say": "la RA-na do-RA-da" } },
      "groups": [ { "id": "clothes", "en": "Clothes" }, { "id": "actions", "en": "Actions" }, { "id": "hello", "en": "Hello" } ],
      "words": [
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "say": "un som-BRE-ro", "icon": "animal:golden:6" },
        { "id": "leafumbrella", "group": "clothes", "t": "un paraguas de hoja", "en": "a leaf umbrella", "icon": "animal:golden:7" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:golden:8" },
        { "id": "nightcap", "group": "clothes", "t": "un gorro de dormir", "en": "a nightcap", "icon": "animal:golden:9" },
        { "id": "hops", "group": "actions", "t": "salta", "en": "hops", "icon": "animal:golden:1" },
        { "id": "walks", "group": "actions", "t": "camina", "en": "walks", "icon": "animal:golden:2" },
        { "id": "flies", "group": "actions", "t": "vuela", "en": "flies", "icon": "animal:golden:3" },
        { "id": "hi", "group": "hello", "t": "hola", "en": "hello", "say": "O-la" },
        { "id": "bye", "group": "hello", "t": "adiós", "en": "goodbye" },
        { "id": "goodnight", "group": "hello", "t": "buenas noches", "en": "good night" }
      ],
      "moods": {
        "sunny": { "t": "Hace sol.", "en": "It is sunny.", "say": "A-se SOL" },
        "hot": { "t": "Hace calor.", "en": "It is hot." },
        "rainy": { "t": "Está lloviendo.", "en": "It is raining." },
        "snowy": { "t": "Está nevando.", "en": "It is snowing." },
        "clearNight": { "t": "La noche está despejada.", "en": "The night is clear." },
        "cloudy": { "t": "Está nublado.", "en": "It is cloudy." }
      },
      "phrases": [
        { "id": "wears", "t": "{animal} lleva {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "en": "{animal} {action}." },
        { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" }
      ]
    }
    """

    private let hebrew = """
    {
      "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL"] },
      "animals": { "golden": { "t": "הצפרדע", "en": "the frog", "tr": "ha-tsfar-DE'a" } },
      "groups": [ { "id": "clothes", "en": "Clothes" }, { "id": "hello", "en": "Hello" } ],
      "words": [
        { "id": "sunhat", "group": "clothes", "t": "כובע", "en": "a hat", "tr": "KO-va", "icon": "animal:golden:6" },
        { "id": "scarf", "group": "clothes", "t": "צעיף", "en": "a scarf", "tr": "tsa-IF", "icon": "animal:golden:8" },
        { "id": "nightcap", "group": "clothes", "t": "כובע לילה", "en": "a nightcap", "tr": "KO-va LAI-la", "icon": "animal:golden:9" },
        { "id": "hi", "group": "hello", "t": "שלום", "en": "hello", "tr": "sha-LOM" }
      ],
      "moods": { "sunny": { "t": "שמשי.", "en": "It is sunny.", "tr": "shim-SHI" }, "rainy": { "t": "יורד גשם.", "en": "It is raining." },
                 "snowy": { "t": "יורד שלג.", "en": "It is snowing." } },
      "phrases": [ { "id": "wears", "t": "{animal} חובשת {clothes}.", "en": "{animal} is wearing {clothes}." } ]
    }
    """

    /// A context with no voice and no speaking helper.
    private func context(_ json: String? = nil, mood: String = "sunny", isDay: Bool = true) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data((json ?? spanish).utf8)))
        return LangPlusContext(pack: pack, plus: nil, loadsPlus: false, store: store,
                               weather: LangWeatherNow(mood: mood, isDay: isDay, tempC: 20),
                               animalsToday: ["golden"], animalOrder: ["golden"], voiceLookup: { _ in nil })
    }

    private func model(_ ctx: LangPlusContext, mode: LangSpeechMode = .off, seed: UInt64 = 7,
                       listen: LangReporterListen? = nil) -> LangReporterModel {
        let refused: LangReporterListen = { _, _ in
            let take: LangReporterTake? = nil
            return (attempt: LangSpeechAttempt(mode: .off, stars: 0, heard: ""), take: take)
        }
        return LangReporterModel(ctx: ctx, hasVoice: false, mode: mode, seed: seed, move: { _ in "hop" },
                                 listen: listen ?? refused)
    }

    /// From the studio to the script, choosing the right card each time.
    private func toScript(_ m: LangReporterModel) {
        m.begin()
        if m.step == .weather, let right = m.rightCard { m.choose(right); m.next() }
        if m.step == .second, let right = m.rightCard { m.choose(right); m.next() }
    }

    // MARK: The plan and the script

    func testReportLinesForEachMood() throws {
        let expected: [(String, Bool, LangReporter.Second?, [String])] = [
            ("sunny", true, LangReporter.Second(kind: .wears, key: "w:sunhat"), ["Hola", "Hace sol.", "La rana dorada lleva un sombrero.", "Adiós"]),
            ("rainy", true, LangReporter.Second(kind: .wears, key: "w:leafumbrella"), ["Hola", "Está lloviendo.", "La rana dorada lleva un paraguas de hoja.", "Adiós"]),
            ("snowy", true, LangReporter.Second(kind: .wears, key: "w:scarf"), ["Hola", "Está nevando.", "La rana dorada lleva una bufanda.", "Adiós"]),
            ("clearNight", false, LangReporter.Second(kind: .wears, key: "w:nightcap"), ["Hola", "La noche está despejada.", "La rana dorada lleva un gorro de dormir.", "Buenas noches"]),
            // Cloudy: the animal wears nothing, so the report says how it moves.
            ("cloudy", true, LangReporter.Second(kind: .does, key: "w:hops"), ["Hola", "Está nublado.", "La rana dorada salta.", "Adiós"]),
        ]
        for (mood, isDay, second, lines) in expected {
            let ctx = try context(mood: mood, isDay: isDay)
            let plan = LangReporter.plan(ctx, move: { _ in "hop" })
            XCTAssertEqual(plan.mood, "m:" + mood, mood)
            XCTAssertEqual(plan.animal, "a:golden", mood)
            XCTAssertEqual(plan.second, second, mood)
            XCTAssertEqual(plan.cell, second?.kind == .wears ? FrogMood(rawValue: mood)?.restingCell ?? -1 : 0, mood)
            let made = LangReporter.lines(ctx, plan)
            XCTAssertEqual(made.map { $0.t }, lines, mood)
            XCTAssertEqual(made.map { $0.key }, ["w:hi", "m:" + mood, second?.key ?? "", isDay ? "w:bye" : "w:goodnight"], mood)
            XCTAssertTrue(LangReporter.feature.available(ctx), mood)
        }
    }

    func testNoWeatherSentenceMeansNotAvailable() throws {
        let ctx = try context(mood: "windy")
        XCTAssertNil(LangReporter.plan(ctx).mood)
        XCTAssertFalse(LangReporter.feature.available(ctx))
    }

    func testAnAnimalInTheNoActionListGetsNoDoesLine() throws {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(spanish.utf8)))
        var plus = LangPlusContent()
        plus.noAction = ["golden"]
        let ctx = LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store,
                                  weather: LangWeatherNow(mood: "cloudy", isDay: true, tempC: 20),
                                  animalsToday: ["golden"], animalOrder: ["golden"], voiceLookup: { _ in nil })
        let plan = LangReporter.plan(ctx, move: { _ in "hop" })
        XCTAssertNil(plan.second)
        XCTAssertEqual(LangReporter.lines(ctx, plan).map { $0.id }, ["hello", "weather", "bye"])
    }

    func testWeatherCardsHoldTodayAndNeverAWeatherThatCouldAlsoBeTrue() throws {
        let ctx = try context()
        for seed in UInt64(1)...UInt64(30) {
            var generator = LangRandom(seed: seed)
            let cards = LangReporter.weatherCards(ctx, "m:sunny", using: &generator)
            XCTAssertEqual(cards.count, 3)
            XCTAssertTrue(cards.contains("m:sunny"))
            XCTAssertFalse(cards.contains("m:hot"), "sunny and hot can be true together")
            XCTAssertEqual(Set(cards).count, cards.count)
        }
    }

    func testClothesCardsNeverOfferASecondRightAnswer() throws {
        let ctx = try context()
        for seed in UInt64(1)...UInt64(30) {
            var generator = LangRandom(seed: seed)
            let cards = LangReporter.secondCards(ctx, LangReporter.Second(kind: .wears, key: "w:sunhat"), cell: 6, using: &generator)
            XCTAssertEqual(cards.count, 3)
            XCTAssertTrue(cards.contains("w:sunhat"))
            XCTAssertEqual(Set(cards).count, 3)
        }
    }

    func testHebrewLinesStayInReadingOrderWithTheirLatinSpelling() throws {
        let ctx = try context(hebrew)
        XCTAssertTrue(ctx.isRightToLeft)
        let lines = LangReporter.lines(ctx, LangReporter.plan(ctx, move: { _ in nil }))
        XCTAssertEqual(lines.map { $0.id }, ["hello", "weather", "wears"])
        XCTAssertEqual(lines[2].t, "הצפרדע חובשת כובע.")
        XCTAssertEqual(lines[0].tr, "Sha-LOM")
    }

    // MARK: Scoring

    func testCardsAreScoredKindly() throws {
        let ctx = try context()
        let m = model(ctx)
        XCTAssertEqual(m.step, .studio)
        m.begin()
        XCTAssertEqual(m.step, .weather)
        XCTAssertEqual(m.cards.count, 3)
        // A miss is never saved as wrong: the right card is shown and the child taps it.
        let miss = try XCTUnwrap(m.cards.first { $0 != "m:sunny" })
        m.choose(miss)
        XCTAssertEqual(m.missedCard, miss)
        XCTAssertFalse(m.answered)
        XCTAssertEqual(store.item("es", "m:sunny").n, 0)
        XCTAssertEqual(store.item("es", miss).lapses, 0)
        m.choose("m:sunny")
        XCTAssertTrue(m.answered)
        var item = store.item("es", "m:sunny")
        XCTAssertEqual([item.n, item.ok, item.lapses, item.b], [1, 0, 0, 1], "after a miss the right card counts as helped")
        XCTAssertEqual(item.sk.r, [0, 1])
        XCTAssertEqual(m.praise?.t, "¡Muy bien!")
        m.next()
        // The clothes, right first time: a real reading answer.
        XCTAssertEqual(m.step, .second)
        m.choose("w:sunhat")
        item = store.item("es", "w:sunhat")
        XCTAssertEqual([item.n, item.ok], [1, 1])
        XCTAssertEqual(store.item("es", "a:golden").seen, 1)
        m.next()
        XCTAssertEqual(m.step, .script)
        XCTAssertEqual(m.lines.count, 4)
    }

    func testAPeekTurnsARightAnswerIntoHelped() throws {
        let ctx = try context()
        let m = model(ctx)
        m.begin()
        m.peek()
        m.choose("m:sunny")
        let item = store.item("es", "m:sunny")
        XCTAssertEqual([item.n, item.ok], [1, 0])
    }

    func testAnActionCardIsOnlySeen() throws {
        let ctx = try context(mood: "cloudy")
        let m = model(ctx)
        m.begin()
        m.choose("m:cloudy")
        m.next()
        XCTAssertEqual(m.step, .second)
        m.choose("w:hops")
        let item = store.item("es", "w:hops")
        XCTAssertEqual([item.n, item.seen], [0, 1])
    }

    // MARK: On air

    func testMicrophoneOffMeansSayItOutLoud() throws {
        let ctx = try context()
        let m = model(ctx, mode: .off)
        toScript(m)
        m.goOnAir()
        XCTAssertEqual(m.step, .air)
        XCTAssertFalse(m.usesMicrophone)
        XCTAssertFalse(m.showsMicrophone)
        for _ in 0..<4 { m.saidIt() }
        XCTAssertEqual(m.step, .done)
        XCTAssertEqual(store.item("es", "w:hi").seen, 1)
        XCTAssertEqual(store.item("es", "w:bye").seen, 1)
        XCTAssertEqual(store.item("es", "w:hi").stars, 0)
        XCTAssertEqual(m.takesHeld, 0)
        XCTAssertTrue(m.takeLines.isEmpty)
    }

    @MainActor
    func testTakesPlayInOrderAndAreReleased() async throws {
        let ctx = try context()
        let log = TakeLog()
        // Recording only (no recognition): three stars from the helper must still count as one.
        let m = model(ctx, mode: .compare, listen: { _, _ in
            (attempt: LangSpeechAttempt(mode: .compare, stars: 3, heard: "SECRETWORD"), take: log.take())
        })
        toScript(m)
        m.goOnAir()
        await m.tryNow()
        XCTAssertEqual(m.tries, 1)
        XCTAssertEqual(m.lastStars, 1)
        XCTAssertEqual(m.feedback, LangReporter.heardYou)
        XCTAssertEqual(store.item("es", "w:hi").stars, 1)
        XCTAssertTrue(m.canHearMine)
        await m.hearMine()
        XCTAssertEqual(log.played, [1])
        // A new try on the same line lets the old take go.
        await m.tryNow()
        XCTAssertEqual(log.released, [1])
        XCTAssertEqual(m.takesHeld, 1)
        m.nextLine()
        for _ in 1..<4 {
            await m.tryNow()
            m.nextLine()
        }
        XCTAssertEqual(m.step, .done)
        XCTAssertEqual(m.takeLines, [0, 1, 2, 3])
        log.played = []
        await m.playReport()
        XCTAssertEqual(log.played, [2, 3, 4, 5], "the takes play in order with nothing in between")
        m.close()
        XCTAssertEqual(m.takesHeld, 0)
        XCTAssertEqual(log.released.sorted(), [1, 2, 3, 4, 5])
    }

    @MainActor
    func testAgainLetsTheTakesGo() async throws {
        let ctx = try context()
        let log = TakeLog()
        let m = model(ctx, mode: .asr, listen: { _, _ in
            (attempt: LangSpeechAttempt(mode: .asr, stars: 3, heard: ""), take: log.take())
        })
        toScript(m)
        m.goOnAir()
        await m.tryNow()
        XCTAssertEqual(m.lastStars, 3)
        XCTAssertFalse(m.showsMicrophone, "understood: no more tries needed")
        XCTAssertEqual(store.item("es", "w:hi").sk.s, [1, 1])
        m.startOver()
        XCTAssertEqual(m.step, .studio)
        XCTAssertEqual(m.takesHeld, 0)
        XCTAssertEqual(log.released, [1])
    }

    @MainActor
    func testARefusedMicrophoneCarriesOnOutLoudAndSavesNothing() async throws {
        let ctx = try context()
        let m = model(ctx, mode: .compare)   // the default listen says the microphone is off
        toScript(m)
        m.goOnAir()
        await m.tryNow()
        XCTAssertTrue(m.microphoneRefused)
        XCTAssertFalse(m.usesMicrophone)
        XCTAssertEqual(m.tries, 0)
        XCTAssertEqual(store.item("es", "w:hi").stars, 0)
        XCTAssertEqual(store.item("es", "w:hi").n, 0)
        m.saidIt()
        XCTAssertEqual(m.lineIndex, 1)
    }

    @MainActor
    func testATakeThatArrivesAfterClosingIsLetGo() async throws {
        let ctx = try context()
        let log = TakeLog()
        let m = model(ctx, mode: .compare, listen: { _, _ in
            await withCheckedContinuation { (c: CheckedContinuation<(attempt: LangSpeechAttempt, take: LangReporterTake?), Never>) in
                DispatchQueue.main.async {
                    log.resume = { attempt, take in c.resume(returning: (attempt: attempt, take: take)) }
                }
            }
        })
        toScript(m)
        m.goOnAir()
        let task = Task { @MainActor in await m.tryNow() }
        var waited = 0
        while log.resume == nil && waited < 200 {
            try await Task.sleep(nanoseconds: 10_000_000)
            waited += 1
        }
        XCTAssertTrue(m.listening)
        m.close()
        log.resume?(LangSpeechAttempt(mode: .compare, stars: 1, heard: ""), log.take())
        await task.value
        XCTAssertEqual(log.released, [1])
        XCTAssertEqual(m.takesHeld, 0)
        XCTAssertEqual(store.item("es", "w:hi").stars, 0, "nothing is saved after closing")
    }

    func testFeedbackWordsAreKind() {
        for mode in [LangSpeechMode.asr, .compare] {
            for stars in 0...3 {
                let words = LangReporter.feedback(stars: stars, mode: mode).lowercased()
                XCTAssertFalse(words.contains("wrong"))
                XCTAssertFalse(words.contains("score"))
            }
        }
        XCTAssertEqual(LangReporter.feedback(stars: 1, mode: .compare), LangReporter.heardYou)
    }
}
