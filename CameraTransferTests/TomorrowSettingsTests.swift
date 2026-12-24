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

    func testASetupForAnotherKindOfShootingIsNeverOffered() {
        // "Mammals" lists focus.subjectDetection, but it is no setup for people.
        XCTAssertNil(TomorrowSettings.setup(for: .missedFocus, subject: .person, in: t1))
        XCTAssertNil(TomorrowSettings.setup(for: .eyesClosed, subject: .bird, in: t1))
        XCTAssertFalse(TomorrowSettings.canName(.cutOff, subject: .other))
        XCTAssertTrue(TomorrowSettings.canName(.cutOff, subject: .animal))
    }

    func testADetectionSettingThatIsOffIsSkipped() throws {
        let json = TomorrowFixture.guideJSON(id: "t3", shortName: "T-3", model: "T-3", situations: TomorrowFixture.situation(
            "flight", "Flight", genre: "birds", slot: "", rules: ["motion.animalShutter"],
            settings: [("Shutter", "1/2000 s"), ("Focus mode", "C-AF"), ("Subject detection", "Face priority off"),
                       ("Stabilisation", "On")]))
        let guide = try CameraGuideLibrary.decode(Data(json.utf8))
        let situation = try XCTUnwrap(TomorrowSettings.setup(for: .motionBlur, subject: .bird, in: guide))
        XCTAssertEqual(TomorrowSettings.keySettings(situation, fault: .motionBlur).map(\.name), ["Shutter", "Focus mode", "Stabilisation"])
    }

    func testNoSetupRatherThanAGuess() {
        XCTAssertNil(TomorrowSettings.setup(for: .cutOff, subject: .bird, in: t1))
        XCTAssertNil(TomorrowSettings.setup(for: .clippedHighlights, subject: .bird, in: t1))
        XCTAssertNil(TomorrowSettings.setup(for: .motionBlur, subject: .bird, in: TomorrowFixture.t2))
    }

    func testBlurredAnimalsAndCutOffUseASetupWhoseSettingsAnswerTheFault() throws {
        let wild = TomorrowFixture.situation("wild", "Active animals", genre: "wildlife", slot: "", rules: [],
                                             settings: [("Shutter", "1/250 s; 1/1000 s when they move"), ("AF target", "9-target group")])
        let kids = TomorrowFixture.situation("kids", "Kids", genre: "kids", slot: "", rules: [],
                                             settings: [("Shutter", "1/1000 s"), ("Focus area", "Tracking: Wide")])
        let street = TomorrowFixture.situation("street", "Street", genre: "street", slot: "", rules: [],
                                               settings: [("Shutter", "1/2000 s"), ("AF target", "All")])
        let guide = try CameraGuideLibrary.decode(Data(TomorrowFixture.guideJSON(
            id: "t3", shortName: "T-3", model: "T-3", situations: [wild, kids, street].joined(separator: ",")).utf8))
        XCTAssertEqual(TomorrowSettings.setup(for: .motionBlur, subject: .animal, in: guide)?.id, "wild")
        XCTAssertEqual(TomorrowSettings.setup(for: .cutOff, subject: .animal, in: guide)?.id, "wild")
        XCTAssertEqual(TomorrowSettings.setup(for: .cutOff, subject: .person, in: guide)?.id, "kids")
        // Never a setup for another kind of shooting, and never for a subject the card cannot place.
        XCTAssertNil(TomorrowSettings.setup(for: .cutOff, subject: .bird, in: guide))
        XCTAssertNil(TomorrowSettings.setup(for: .motionBlur, subject: .other, in: guide))
        XCTAssertNil(TomorrowSettings.setup(for: .missedFocus, subject: .animal, in: guide))
    }

    func testSlowShutterOrNarrowAreaDoesNotAnswer() throws {
        let slow = TomorrowFixture.situation("slow", "Still animals", genre: "wildlife", slot: "", rules: [],
                                             settings: [("Shutter", "1/500 s"), ("AF target", "Small target on the eye")])
        let guide = try CameraGuideLibrary.decode(Data(TomorrowFixture.guideJSON(
            id: "t4", shortName: "T-4", model: "T-4", situations: slow).utf8))
        XCTAssertNil(TomorrowSettings.setup(for: .motionBlur, subject: .animal, in: guide))
        XCTAssertNil(TomorrowSettings.setup(for: .cutOff, subject: .animal, in: guide))
    }

    func testFastestDenominator() {
        XCTAssertEqual(TomorrowSettings.fastestDenominator("1/250 s; 1/1000 s when they move"), 1000)
        XCTAssertEqual(TomorrowSettings.fastestDenominator("ISO AUTO Min. SS 1/500 s"), 500)
        XCTAssertNil(TomorrowSettings.fastestDenominator("Auto"))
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

    private func bundledLibrary() throws -> CameraGuideLibrary {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Resources/Guides", isDirectory: true)
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(CameraGuideLibrary.filePrefix) }
        return CameraGuideLibrary(guides: try urls.map { try CameraGuideLibrary.decode(Data(contentsOf: $0)) })
    }

    /// Every fault the card can name, for every subject, on each of the five cameras: the setup it offers from
    /// that camera's guide, or none. A setup is only offered when the guide links it to the fault's rule and it
    /// is for that kind of shooting.
    func testEveryCameraFaultAndSubjectPairsWithARealSetupOrNone() throws {
        let library = try bundledLibrary()
        typealias Row = (camera: String, fault: TomorrowSettings.Fault, subject: TomorrowSettings.Subject, setup: String?)
        let table: [Row] = [
            ("om-3", .motionBlur, .bird, "birds-in-flight"), ("om-3", .motionBlur, .animal, "mammals"),
            ("om-3", .motionBlur, .person, "kids-in-motion"), ("om-3", .motionBlur, .other, nil),
            ("om-3", .missedFocus, .bird, "perched-small-birds"), ("om-3", .missedFocus, .animal, "mammals"),
            ("om-3", .missedFocus, .person, "kids-in-motion"), ("om-3", .missedFocus, .other, "street"),
            ("om-3", .clippedHighlights, .bird, "herons-waders"), ("om-3", .clippedHighlights, .animal, nil),
            ("om-3", .clippedHighlights, .person, nil), ("om-3", .clippedHighlights, .other, nil),
            ("om-3", .cutOff, .bird, "birds-in-flight"), ("om-3", .cutOff, .animal, nil), ("om-3", .cutOff, .person, "kids-in-motion"),
            ("om-3", .eyesClosed, .person, "family-portraits"),

            ("om-5", .motionBlur, .bird, "birds-in-flight"), ("om-5", .motionBlur, .animal, "mammals"),
            ("om-5", .motionBlur, .person, "kids-in-motion"), ("om-5", .motionBlur, .other, "travel-walkaround"),
            ("om-5", .missedFocus, .bird, "perched-birds-foliage"), ("om-5", .missedFocus, .animal, nil),
            ("om-5", .missedFocus, .person, "kids-in-motion"), ("om-5", .missedFocus, .other, nil),
            ("om-5", .clippedHighlights, .bird, "herons-waders"), ("om-5", .clippedHighlights, .animal, nil),
            ("om-5", .clippedHighlights, .person, nil), ("om-5", .clippedHighlights, .other, nil),
            ("om-5", .cutOff, .bird, "birds-in-flight"), ("om-5", .cutOff, .animal, "mammals"), ("om-5", .cutOff, .person, "kids-in-motion"),
            ("om-5", .eyesClosed, .person, "family-portraits"),

            ("gr-iv", .motionBlur, .bird, nil), ("gr-iv", .motionBlur, .animal, nil),
            ("gr-iv", .motionBlur, .person, "kids-moving"), ("gr-iv", .motionBlur, .other, "low-light"),
            ("gr-iv", .missedFocus, .bird, nil), ("gr-iv", .missedFocus, .animal, nil),
            ("gr-iv", .missedFocus, .person, "portrait"), ("gr-iv", .missedFocus, .other, "street-zone"),
            ("gr-iv", .clippedHighlights, .bird, nil), ("gr-iv", .clippedHighlights, .animal, nil),
            ("gr-iv", .clippedHighlights, .person, "high-contrast"), ("gr-iv", .clippedHighlights, .other, "high-contrast"),
            ("gr-iv", .cutOff, .bird, nil), ("gr-iv", .cutOff, .animal, nil), ("gr-iv", .cutOff, .person, nil),
            ("gr-iv", .eyesClosed, .person, nil),

            ("osmo-action-6", .motionBlur, .bird, nil), ("osmo-action-6", .motionBlur, .animal, nil),
            ("osmo-action-6", .motionBlur, .person, nil), ("osmo-action-6", .motionBlur, .other, nil),
            ("osmo-action-6", .missedFocus, .bird, nil), ("osmo-action-6", .missedFocus, .animal, nil),
            ("osmo-action-6", .missedFocus, .person, nil), ("osmo-action-6", .missedFocus, .other, nil),
            ("osmo-action-6", .clippedHighlights, .bird, nil), ("osmo-action-6", .clippedHighlights, .animal, nil),
            ("osmo-action-6", .clippedHighlights, .person, nil), ("osmo-action-6", .clippedHighlights, .other, "stills-landscape"),
            ("osmo-action-6", .cutOff, .bird, nil), ("osmo-action-6", .cutOff, .animal, nil), ("osmo-action-6", .cutOff, .person, nil),
            ("osmo-action-6", .eyesClosed, .person, "stills-group"),

            ("a7cr", .motionBlur, .bird, "birds-in-flight"), ("a7cr", .motionBlur, .animal, nil),
            ("a7cr", .motionBlur, .person, "kids-in-motion"), ("a7cr", .motionBlur, .other, "travel-walkaround"),
            ("a7cr", .missedFocus, .bird, nil), ("a7cr", .missedFocus, .animal, "mammals"),
            ("a7cr", .missedFocus, .person, "kids-in-motion"), ("a7cr", .missedFocus, .other, "street"),
            ("a7cr", .clippedHighlights, .bird, "herons-waders"), ("a7cr", .clippedHighlights, .animal, nil),
            ("a7cr", .clippedHighlights, .person, nil), ("a7cr", .clippedHighlights, .other, nil),
            ("a7cr", .cutOff, .bird, "birds-in-flight"), ("a7cr", .cutOff, .animal, nil), ("a7cr", .cutOff, .person, "kids-in-motion"),
            ("a7cr", .eyesClosed, .person, "family-portraits"),
        ]
        var covered = Set<String>()
        for row in table {
            let guide = try XCTUnwrap(library.guide(id: row.camera), row.camera)
            let label = "\(row.camera) \(row.fault) \(row.subject)"
            covered.insert(label)
            let setup = TomorrowSettings.setup(for: row.fault, subject: row.subject, in: guide)
            XCTAssertEqual(setup?.id, row.setup, label)
            guard let setup else { continue }
            // The setup really is in the guide, linked to one of the fault's rules, for that kind of shooting.
            let wanted = TomorrowSettings.rules(for: row.fault, subject: row.subject)
            XCTAssertNotNil(guide.situation(setup.id), label)
            // Linked to one of the fault's rules, or (blurred animals, a subject cut off) its own settings
            // answer the fault; always for the subject's kind of shooting.
            let linked = !Set(setup.learnRules).isDisjoint(with: wanted.rules)
            let answers = TomorrowSettings.hasSettingsFallback(row.fault, subject: row.subject)
                && TomorrowSettings.settingsAnswer(row.fault, in: setup)
            XCTAssertTrue(linked || answers, label)
            XCTAssertFalse(wanted.genres.isEmpty, label)
            XCTAssertTrue(wanted.genres.contains(setup.genre), label)
            XCTAssertFalse(TomorrowSettings.keySettings(setup, fault: row.fault).isEmpty, label)
        }
        // Every camera, fault and subject the card can name is in the table.
        for camera in ["om-3", "om-5", "gr-iv", "osmo-action-6", "a7cr"] {
            for fault in TomorrowSettings.Fault.allCases {
                for subject in TomorrowSettings.Subject.allCases where TomorrowSettings.canName(fault, subject: subject) {
                    XCTAssertTrue(covered.contains("\(camera) \(fault) \(subject)"), "\(camera) \(fault) \(subject) missing")
                }
            }
        }
    }

    /// A camera without bird detection (the OM-5, per its guide) is never told to turn it on.
    func testNoCardSuggestsDetectionTheCameraLacks() throws {
        let library = try bundledLibrary()
        for guide in library.guides {
            for fault in TomorrowSettings.Fault.allCases {
                for subject in TomorrowSettings.Subject.allCases where TomorrowSettings.canName(fault, subject: subject) {
                    guard let setup = TomorrowSettings.setup(for: fault, subject: subject, in: guide) else { continue }
                    for setting in TomorrowSettings.keySettings(setup, fault: fault)
                    where ["subject detection", "subject recognition"].contains(setting.name.lowercased()) {
                        XCTAssertFalse(setting.value.lowercased().contains("off"), "\(guide.id) \(setup.id)")
                    }
                }
            }
        }
        let om5 = try XCTUnwrap(library.guide(id: "om-5"))
        // The OM-5 guide never sets bird detection; the card must not either.
        let om5Detection = om5.situations.flatMap(\.settings)
            .filter { $0.name.lowercased() == "subject detection" }.map { $0.value.lowercased() }
        XCTAssertFalse(om5Detection.contains { $0.contains("bird") })
        for subject in [TomorrowSettings.Subject.bird, .animal] {
            for fault in [TomorrowSettings.Fault.motionBlur, .missedFocus] {
                guard let setup = TomorrowSettings.setup(for: fault, subject: subject, in: om5) else { continue }
                let values = TomorrowSettings.keySettings(setup, fault: fault).map { "\($0.name) \($0.value)".lowercased() }
                XCTAssertFalse(values.contains { $0.contains("detection") && $0.contains("bird") }, setup.id)
            }
        }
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
        XCTAssertEqual(card.headline, "Nothing stood out today. No one fault was common enough in your 40 frames to suggest a change.")
        XCTAssertNil(card.suggestion)
        XCTAssertFalse(card.hasSetup)
    }

    func testFramesWithoutACameraNameAreNeverCalledTheCamera() throws {
        let frames = TomorrowFixture.frames(10, faults: [.missedFocus], camera: nil) + TomorrowFixture.frames(20, camera: nil)
            + TomorrowFixture.frames(25, subject: .other, camera: "T-2")
        let card = try card(frames)
        XCTAssertEqual(card.headline, "Today 10 of 30 bird frames missed focus on the bird.")
        XCTAssertNil(card.suggestion)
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
        // An unsure burst does not hide the frame's own kind.
        XCTAssertEqual(TomorrowSettings.subject(burstKind: unknown, frameKind: bird, why: why), .bird)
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
