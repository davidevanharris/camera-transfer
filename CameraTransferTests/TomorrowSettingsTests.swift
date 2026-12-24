import XCTest
@testable import CameraTransfer

// Tomorrow's settings: the fault tally, the minimum counts before the card speaks, the setup chosen per camera
// and fault, the wording with counts, and the "nothing stood out" card. Synthetic guides and frames only.

private enum TomorrowFixture {
    static func guideJSON(id: String, shortName: String, model: String, situations: String) -> String {
        """
        {
          "schemaVersion": 1, "id": "\(id)", "camera": "Test \(shortName)", "shortName": "\(shortName)", "family": "omSystem",
          "matchModels": ["\(model)"], "updated": "2026-12-22", "firmware": "1.0", "intro": "A test body.",
          "requiredSettings": ["Mode", "Shutter"],
          "sources": [{"id": "s1", "title": "Manual", "author": "Test Maker", "site": "Test Maker", "kind": "makerDoc"}],
          "quickStart": [], "tips": [],
          "situations": [\(situations)],
          "settingsTransfer": {"summary": "None.", "appCanWrite": false, "whyNot": "Not documented.", "options": []},
          "checklist": []
        }
        """
    }

    static func situation(_ id: String, _ title: String, genre: String, slot: String, rules: [String],
                          settings: [(String, String)]) -> String {
        let list = settings.map { "{\"name\": \"\($0.0)\", \"value\": \"\($0.1)\"}" }.joined(separator: ", ")
        let ruleList = rules.map { "\"\($0)\"" }.joined(separator: ", ")
        return """
        {"id": "\(id)", "title": "\(title)", "genre": "\(genre)", "summary": "S.", "settings": [\(list)],
         "why": "W.", "watchFor": [], "slot": "\(slot)", "learnRules": [\(ruleList)], "sources": ["s1"]}
        """
    }

    static let t1Situations = [
        situation("birds-in-flight", "Birds in flight", genre: "birds", slot: "C2", rules: ["motion.animalShutter"],
                  settings: [("Mode", "M with Auto ISO"), ("Shutter", "1/2000 s; faster for small birds"),
                             ("Focus mode", "C-AF"), ("Subject detection", "Birds"), ("Drive", "Sequential")]),
        situation("perched", "Small perched birds", genre: "birds", slot: "C1", rules: ["focus.smallSubjects"],
                  settings: [("Focus mode", "C-AF"), ("AF target", "Small"), ("Subject detection", "Birds")]),
        situation("forest", "Forest light", genre: "lowLight", slot: "", rules: ["motion.longLensSlow"],
                  settings: [("Shutter", "1/250 s")]),
        situation("mammals", "Mammals", genre: "wildlife", slot: "C3", rules: ["motion.longLensSlow", "focus.subjectDetection"],
                  settings: [("Shutter", "1/500 s"), ("Focus mode", "C-AF")]),
        situation("family", "Family portraits", genre: "family", slot: "", rules: ["people.blinks"],
                  settings: [("Drive", "Sequential low"), ("Shutter", "1/250 s")]),
    ].joined(separator: ",")

    static var t1: CameraGuide {
        // swiftlint:disable:next force_try
        try! CameraGuideLibrary.decode(Data(guideJSON(id: "t1", shortName: "T-1", model: "T-1", situations: t1Situations).utf8))
    }

    static var t2: CameraGuide {
        // swiftlint:disable:next force_try
        try! CameraGuideLibrary.decode(Data(guideJSON(id: "t2", shortName: "T-2", model: "T-2", situations: situation(
            "street", "Street", genre: "street", slot: "", rules: [], settings: [("Mode", "A")])).utf8))
    }

    static var library: CameraGuideLibrary { CameraGuideLibrary(guides: [t1, t2]) }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    /// Thu, Dec 24 2026, 20:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_798_142_400)
    /// The same day, 10:00 UTC.
    static let morning = Date(timeIntervalSince1970: 1_798_106_400)

    static func frames(_ count: Int, subject: TomorrowSettings.Subject = .bird, faults: Set<TomorrowSettings.Fault> = [],
                       kept: Bool = false, exposure: Double? = nil, camera: String? = "T-1",
                       date: Date? = morning) -> [TomorrowSettings.Frame] {
        Array(repeating: TomorrowSettings.Frame(subject: subject, faults: faults, kept: kept, exposureTime: exposure,
                                                cameraName: camera, captureDate: date), count: count)
    }
}

final class TomorrowSettingsTallyTests: XCTestCase {
    private let library = TomorrowFixture.library

    func testTallyCountsFaultsPerCameraAndSubjectAndSkipsKeptFrames() {
        let frames = TomorrowFixture.frames(10, faults: [.motionBlur])
            + TomorrowFixture.frames(4, faults: [.motionBlur], kept: true)
            + TomorrowFixture.frames(6, faults: [.missedFocus, .motionBlur])
            + TomorrowFixture.frames(5, subject: .person, faults: [.eyesClosed])
            + TomorrowFixture.frames(20)
        let tallies = TomorrowSettings.tally(frames, library: library)
        XCTAssertEqual(tallies.first, TomorrowSettings.Tally(camera: "t1", subject: .bird, fault: .motionBlur, count: 16, total: 40))
        XCTAssertTrue(tallies.contains(TomorrowSettings.Tally(camera: "t1", subject: .bird, fault: .missedFocus, count: 6, total: 40)))
        XCTAssertTrue(tallies.contains(TomorrowSettings.Tally(camera: "t1", subject: .person, fault: .eyesClosed, count: 5, total: 5)))
        XCTAssertEqual(tallies.count, 3)
    }

    func testCameraNamesWithTheBrandInFrontAreOneCamera() {
        let frames = TomorrowFixture.frames(3, faults: [.motionBlur], camera: "T-1")
            + TomorrowFixture.frames(2, faults: [.motionBlur], camera: "Maker T-1")
        XCTAssertEqual(TomorrowSettings.tally(frames, library: library).map(\.count), [5])
        XCTAssertEqual(TomorrowSettings.guide(forCameraName: "Maker T-1", library: library)?.id, "t1")
        XCTAssertNil(TomorrowSettings.guide(forCameraName: "Other Cam 9", library: library))
        XCTAssertNil(TomorrowSettings.guide(forCameraName: nil, library: library))
        XCTAssertEqual(TomorrowSettings.cameraKey(nil, library: library), "camera")
    }
}

final class TomorrowSettingsThresholdTests: XCTestCase {
    private let library = TomorrowFixture.library
    private let calendar = TomorrowFixture.calendar
    private let now = TomorrowFixture.now

    private func finding(_ frames: [TomorrowSettings.Frame]) -> TomorrowSettings.Finding? {
        TomorrowSettings.finding(frames, library: library, calendar: calendar, now: now)
    }

    func testTooFewFramesSaysNothingAtAll() {
        XCTAssertNil(finding(TomorrowFixture.frames(19, faults: [.motionBlur])))
    }

    func testRareFaultsGiveNothingStoodOut() {
        let result = finding(TomorrowFixture.frames(5, faults: [.motionBlur]) + TomorrowFixture.frames(25))
        XCTAssertEqual(result?.outcome, .nothingStoodOut)
        XCTAssertEqual(result?.total, 30)
        XCTAssertNil(result?.fault)
    }

    func testALowShareIsNotNamed() {
        let result = finding(TomorrowFixture.frames(20, faults: [.motionBlur]) + TomorrowFixture.frames(180))
        XCTAssertEqual(result?.outcome, .nothingStoodOut)
    }

    func testASmallGroupIsNotNamedEvenWhenAllOfItHasTheFault() {
        let result = finding(TomorrowFixture.frames(15, faults: [.motionBlur]) + TomorrowFixture.frames(30, subject: .other))
        XCTAssertEqual(result?.outcome, .nothingStoodOut)
    }

    func testKeptFramesDoNotCount() {
        let result = finding(TomorrowFixture.frames(30, faults: [.motionBlur], kept: true) + TomorrowFixture.frames(10))
        XCTAssertEqual(result?.outcome, .nothingStoodOut)
    }

    func testTheMostCommonFaultWins() {
        let result = finding(TomorrowFixture.frames(10, faults: [.missedFocus])
                             + TomorrowFixture.frames(12, faults: [.motionBlur])
                             + TomorrowFixture.frames(30))
        XCTAssertEqual(result?.outcome, .fault)
        XCTAssertEqual(result?.fault, .motionBlur)
        XCTAssertEqual(result?.count, 12)
        XCTAssertEqual(result?.total, 52)
    }
}

final class TomorrowSettingsSetupTests: XCTestCase {
    private let t1 = TomorrowFixture.t1

    func testSetupPerSubjectAndFault() {
        XCTAssertEqual(TomorrowSettings.setup(for: .motionBlur, subject: .bird, in: t1)?.id, "birds-in-flight")
        XCTAssertEqual(TomorrowSettings.setup(for: .motionBlur, subject: .animal, in: t1)?.id, "mammals")
        XCTAssertEqual(TomorrowSettings.setup(for: .missedFocus, subject: .bird, in: t1)?.id, "perched")
        XCTAssertEqual(TomorrowSettings.setup(for: .missedFocus, subject: .animal, in: t1)?.id, "mammals")
        XCTAssertEqual(TomorrowSettings.setup(for: .eyesClosed, subject: .person, in: t1)?.id, "family")
    }

    func testNoSetupRatherThanAGuess() {
        XCTAssertNil(TomorrowSettings.setup(for: .cutOff, subject: .bird, in: t1))
        XCTAssertNil(TomorrowSettings.setup(for: .clippedHighlights, subject: .bird, in: t1))
        XCTAssertNil(TomorrowSettings.setup(for: .motionBlur, subject: .bird, in: TomorrowFixture.t2))
    }

    func testKeySettingsFollowTheFaultAndAreShortened() throws {
        let situation = try XCTUnwrap(t1.situation("birds-in-flight"))
        let settings = TomorrowSettings.keySettings(situation, fault: .motionBlur)
        XCTAssertEqual(settings.map(\.name), ["Shutter", "Focus mode", "Subject detection"])
        XCTAssertEqual(settings.map(\.value), ["1/2000 s", "C-AF", "Birds"])
    }

    func testShortValue() {
        XCTAssertEqual(TomorrowSettings.shortValue("On, Bird; persistence 4 to 5"), "On, Bird")
        XCTAssertEqual(TomorrowSettings.shortValue("Continuous AF (starting point)"), "Continuous AF")
        XCTAssertEqual(TomorrowSettings.shortValue("1/3200 s in sun, up to 1/8000 s for small fast birds, about 1/2000 s"),
                       "1/3200 s in sun")
        XCTAssertEqual(TomorrowSettings.shortValue("C-AF"), "C-AF")
    }

    /// The bundled guides (read from the source folder, like CameraGuideTests).
    func testBundledGuidesPairBlurredBirdsWithBirdsInFlight() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Resources/Guides", isDirectory: true)
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(CameraGuideLibrary.filePrefix) }
        let library = CameraGuideLibrary(guides: try urls.map { try CameraGuideLibrary.decode(Data(contentsOf: $0)) })
        for id in ["om-3", "om-5", "a7cr"] {
            let guide = try XCTUnwrap(library.guide(id: id))
            XCTAssertEqual(TomorrowSettings.setup(for: .motionBlur, subject: .bird, in: guide)?.id, "birds-in-flight", id)
        }
        XCTAssertEqual(TomorrowSettings.guide(forCameraName: "OM-3", library: library)?.id, "om-3")
        XCTAssertEqual(TomorrowSettings.guide(forCameraName: "Sony ILCE-7CR", library: library)?.id, "a7cr")
        XCTAssertEqual(TomorrowSettings.guide(forCameraName: "Sony A7CR", library: library)?.id, "a7cr")
        XCTAssertEqual(TomorrowSettings.guide(forCameraName: "OM System OM-5", library: library)?.id, "om-5")
    }
}

final class TomorrowSettingsShutterTests: XCTestCase {
    func testSlowShutterIsTheSpeedMostBlurredFramesWereAtOrSlowerThan() {
        let times = [1.0 / 2000, 1.0 / 1000] + Array(repeating: 1.0 / 500, count: 4) + Array(repeating: 1.0 / 250, count: 3)
        XCTAssertEqual(TomorrowSettings.slowShutter(times) ?? 0, 1.0 / 500, accuracy: 1e-9)
    }

    func testTooFewSamplesGiveNoShutterClause() {
        XCTAssertNil(TomorrowSettings.slowShutter([1.0 / 500, 1.0 / 500, 1.0 / 250, 1.0 / 250]))
        XCTAssertNil(TomorrowSettings.slowShutter([]))
    }

    func testSnappingNeverClaimsAFasterSpeedThanMeasured() {
        XCTAssertEqual(TomorrowSettings.slowShutter(Array(repeating: 1.0 / 480, count: 6)) ?? 0, 1.0 / 500, accuracy: 1e-9)
        XCTAssertEqual(TomorrowSettings.slowShutter(Array(repeating: 1.0 / 520, count: 6)) ?? 0, 1.0 / 640, accuracy: 1e-9)
    }

    func testSpeedText() {
        XCTAssertEqual(TomorrowSettings.speedText(1.0 / 500), "1/500 s")
        XCTAssertEqual(TomorrowSettings.speedText(2), "2 s")
    }
}

final class TomorrowSettingsWordingTests: XCTestCase {
    private let library = TomorrowFixture.library
    private let calendar = TomorrowFixture.calendar
    private let now = TomorrowFixture.now

    private func card(_ frames: [TomorrowSettings.Frame]) throws -> TomorrowSettings.Card {
        let finding = try XCTUnwrap(TomorrowSettings.finding(frames, library: library, calendar: calendar, now: now))
        return TomorrowSettings.card(finding, library: library, now: now, calendar: calendar)
    }

    func testFaultWithCountsShutterAndSetup() throws {
        let blurred = TomorrowFixture.frames(30, faults: [.motionBlur], exposure: 1.0 / 500)
            + TomorrowFixture.frames(8, faults: [.motionBlur], exposure: 1.0 / 2000)
        let card = try card(blurred + TomorrowFixture.frames(82, exposure: 1.0 / 1000))
        XCTAssertEqual(card.title, "Tomorrow\u{2019}s Settings")
        XCTAssertEqual(card.headline, "Today 38 of 120 bird frames were blurred by movement, mostly at 1/500 s or slower.")
        XCTAssertEqual(card.suggestion, "Try the T-1 \u{201C}Birds in flight\u{201D} setup tomorrow.")
        XCTAssertEqual(card.settings.map(\.value), ["1/2000 s", "C-AF", "Birds"])
        XCTAssertEqual(card.slotNote, "Save it to C2.")
        XCTAssertEqual(card.guideID, "t1")
        XCTAssertEqual(card.situationID, "birds-in-flight")
        XCTAssertTrue(card.hasSetup)
    }

    func testFaultWithoutASetupHasNoSuggestionOrButton() throws {
        let card = try card(TomorrowFixture.frames(10, faults: [.cutOff]) + TomorrowFixture.frames(20))
        XCTAssertEqual(card.headline, "Today 10 of 30 bird frames had the bird cut off by the frame edge.")
        XCTAssertNil(card.suggestion)
        XCTAssertTrue(card.settings.isEmpty)
        XCTAssertFalse(card.hasSetup)
    }

    func testSecondCameraIsNamedAndOtherFaultWords() throws {
        let frames = TomorrowFixture.frames(9, subject: .person, faults: [.eyesClosed]) + TomorrowFixture.frames(21, subject: .person)
            + TomorrowFixture.frames(25, subject: .other, camera: "T-2")
        let card = try card(frames)
        XCTAssertEqual(card.headline, "Today 9 of 30 frames of people from the T-1 caught closed eyes.")
        XCTAssertEqual(card.suggestion, "Try the T-1 \u{201C}Family portraits\u{201D} setup tomorrow.")
        XCTAssertNil(card.slotNote)
    }

    func testNothingStoodOut() throws {
        let card = try card(TomorrowFixture.frames(40))
        XCTAssertEqual(card.headline, "Nothing stood out today. Movement blur, missed focus and clipped highlights each stayed rare across your 40 frames.")
        XCTAssertNil(card.suggestion)
        XCTAssertFalse(card.hasSetup)
    }

    func testOlderDaysSayNextTime() throws {
        let yesterday = TomorrowFixture.morning.addingTimeInterval(-86_400)
        let sunday = TomorrowFixture.morning.addingTimeInterval(-4 * 86_400)
        let a = try card(TomorrowFixture.frames(10, faults: [.missedFocus], date: yesterday) + TomorrowFixture.frames(20, date: yesterday))
        XCTAssertEqual(a.title, "Settings for Next Time")
        XCTAssertEqual(a.headline, "Yesterday 10 of 30 bird frames missed focus on the bird.")
        XCTAssertEqual(a.suggestion, "Try the T-1 \u{201C}Small perched birds\u{201D} setup next time.")
        let b = try card(TomorrowFixture.frames(10, faults: [.missedFocus], date: sunday) + TomorrowFixture.frames(20, date: sunday))
        XCTAssertEqual(b.headline, "On Sun, Dec 20, 10 of 30 bird frames missed focus on the bird.")
        let c = try card(TomorrowFixture.frames(10, faults: [.missedFocus], date: sunday) + TomorrowFixture.frames(20, date: yesterday))
        XCTAssertEqual(c.headline, "In this cull, 10 of 30 bird frames missed focus on the bird.")
    }

    func testASavedCardIsWordedForTheDayItIsShown() throws {
        let finding = try XCTUnwrap(TomorrowSettings.finding(TomorrowFixture.frames(10, faults: [.missedFocus]) + TomorrowFixture.frames(20),
                                                             library: library, calendar: calendar, now: now))
        let later = TomorrowSettings.card(finding, library: library, now: now.addingTimeInterval(86_400), calendar: calendar)
        XCTAssertTrue(later.headline.hasPrefix("Yesterday 10 of 30"))
    }
}

final class TomorrowSettingsCullReadingTests: XCTestCase {
    private func rank(_ suggestion: CullSuggestion = .soft, _ edit: (inout CullWhy) -> Void = { _ in }) -> FrameRank {
        var why = CullWhy()
        edit(&why)
        return FrameRank(score: 0.5, relativeSharpness: 0.5, sharpnessRank: 2, suggestion: suggestion, why: why)
    }

    func testFaultsFromTheRanking() {
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.penalties = [.motionBlur] }, subject: .bird), [.motionBlur])
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.penalties = [.motionBlur]; $0.blur = CullBlurVerdict(kind: .partMotion, certain: true) },
                                               subject: .bird), [])
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.focusMissed = true }, subject: .bird), [.missedFocus])
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.penalties = [.skyClipped] }, subject: .other), [.clippedHighlights])
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.penalties = [.eyeClosed] }, subject: .animal), [])
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.penalties = [.eyeClosed] }, subject: .person), [.eyesClosed])
        XCTAssertEqual(TomorrowSettings.faults(rank { $0.penalties = [.cutOff] }, subject: .other), [])
    }

    func testSubjectPrefersTheBurstKindThenTheFrameThenTheNoun() {
        let bird = SubjectKindEvidence(kind: .animal, confidence: 0.9, source: .region, noun: "bird")
        let person = SubjectKindEvidence(kind: .person, confidence: 0.9, source: .face)
        let unknown = SubjectKindEvidence(kind: .unknown, confidence: 0.1, source: .classifier)
        var why = CullWhy()
        why.subjectNoun = "animal"
        XCTAssertEqual(TomorrowSettings.subject(burstKind: person, frameKind: bird, why: why), .person)
        XCTAssertEqual(TomorrowSettings.subject(burstKind: nil, frameKind: bird, why: why), .bird)
        XCTAssertEqual(TomorrowSettings.subject(burstKind: unknown, frameKind: nil, why: why), .animal)
        XCTAssertEqual(TomorrowSettings.subject(burstKind: nil, frameKind: nil, why: nil), .other)
    }

    func testFramesSkipUnanalysedOnesAndCarryDecisionsAndEXIF() {
        func item(_ name: String) -> CullItem {
            CullItem(id: CullContentID(rawValue: name), name: name, captureDate: TomorrowFixture.morning,
                     shot: CullShotInfo(exposureTime: 1.0 / 250), cameraName: "T-1")
        }
        let items = [item("a"), item("b"), item("c"), item("d")]
        let ranks: [CullContentID: FrameRank] = [
            CullContentID(rawValue: "a"): rank { $0.penalties = [.motionBlur]; $0.subjectNoun = "bird" },
            CullContentID(rawValue: "b"): rank(.keep),
            CullContentID(rawValue: "c"): rank(.pending),
        ]
        let frames = TomorrowSettings.frames(items: items, ranks: ranks, decisions: [CullContentID(rawValue: "b"): .keep])
        XCTAssertEqual(frames.count, 2)
        XCTAssertEqual(frames[0].subject, .bird)
        XCTAssertEqual(frames[0].faults, [.motionBlur])
        XCTAssertEqual(frames[0].exposureTime ?? 0, 1.0 / 250, accuracy: 1e-12)
        XCTAssertEqual(frames[0].cameraName, "T-1")
        XCTAssertFalse(frames[0].kept)
        XCTAssertTrue(frames[1].kept)
    }
}

final class TomorrowSettingsStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "TomorrowSettingsStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func finding(count: Int = 38, madeAt: Date = TomorrowFixture.now) -> TomorrowSettings.Finding {
        TomorrowSettings.Finding(outcome: .fault, day: TomorrowFixture.calendar.startOfDay(for: TomorrowFixture.morning),
                                 count: count, total: 120, subject: .bird, fault: .motionBlur, slowShutter: 1.0 / 500,
                                 cameraLabel: nil, guideID: "t1", situationID: "birds-in-flight", madeAt: madeAt)
    }

    func testSavesAndReadsTheLatestFinding() {
        let store = TomorrowSettingsStore(defaults: defaults)
        XCTAssertNil(store.latest(now: TomorrowFixture.now))
        store.save(finding())
        XCTAssertEqual(store.latest(now: TomorrowFixture.now), finding())
    }

    func testForgetsFindingsAfterAWeek() {
        let store = TomorrowSettingsStore(defaults: defaults)
        store.save(finding())
        XCTAssertNotNil(store.latest(now: TomorrowFixture.now.addingTimeInterval(6 * 86_400)))
        XCTAssertNil(store.latest(now: TomorrowFixture.now.addingTimeInterval(8 * 86_400)))
    }

    func testHideRemovesItAndKeepsTheSameNumbersHidden() {
        let store = TomorrowSettingsStore(defaults: defaults)
        store.save(finding())
        store.hide(signature: finding().signature)
        XCTAssertNil(store.latest(now: TomorrowFixture.now))
        XCTAssertTrue(store.isHidden(finding()))
        store.save(finding())
        XCTAssertNil(store.latest(now: TomorrowFixture.now))
        store.save(finding(count: 40))
        XCTAssertEqual(store.latest(now: TomorrowFixture.now)?.count, 40)
    }

    func testSignatureNamesDayFaultSubjectAndCounts() {
        XCTAssertEqual(finding().signature, "2026-12-24|motionBlur|bird|38|120")
    }
}
