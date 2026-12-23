import XCTest
@testable import CameraTransfer

// Camera Guides: every bundled guide file is complete and consistent (schema, required fields, sources,
// settings per situation, Learn links), carries web addresses only as source links that pass
// CameraGuideLink, and the search and step flow behave.
// Flow and search tests use a small synthetic guide.

final class CameraGuideFileTests: XCTestCase {
    private static var folder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Resources/Guides", isDirectory: true)
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func guides() throws -> [(URL, CameraGuide)] {
        try files().map { url in (url, try CameraGuideLibrary.decode(Data(contentsOf: url))) }
    }

    func testEverySourceURLIsASafeLinkAndNeverEmpty() throws {
        var linked = 0
        for url in try files() {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            let sources = try XCTUnwrap(object?["sources"] as? [[String: Any]], url.lastPathComponent)
            for source in sources where source.keys.contains("url") {
                let id = source["id"] as? String ?? "?"
                let text = try XCTUnwrap(source["url"] as? String, "\(url.lastPathComponent) \(id): url is not text")
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(url.lastPathComponent) \(id): empty url")
                XCTAssertNotNil(CameraGuideLink.openableURL(text), "\(url.lastPathComponent) \(id): \(text)")
                linked += 1
            }
        }
        XCTAssertGreaterThan(linked, 0, "the guides cite sources with addresses")
    }

    /// The minimum tips per guide.
    private let minimumTips = ["om-3": 25, "om-5": 25, "gr-iv": 25, "osmo-action-6": 20, "a7cr": 20]

    func testEveryFileIsAGuideNamedForItsID() throws {
        let all = try guides()
        XCTAssertFalse(all.isEmpty, "no guide files in \(Self.folder.path)")
        for (url, guide) in all {
            XCTAssertEqual(url.lastPathComponent, "\(CameraGuideLibrary.filePrefix)\(guide.id).json")
            XCTAssertEqual(guide.schemaVersion, CameraGuide.schemaVersion)
        }
        XCTAssertEqual(Set(all.map(\.1.id)).count, all.count, "two files with the same guide id")
    }

    func testTheAppBundlesEveryGuide() throws {
        // The tests run inside the app, so the main bundle is the app's.
        let ids = Set(CameraGuideLibrary.bundled().guides.map(\.id))
        XCTAssertEqual(ids, Set(try guides().map(\.1.id)))
        XCTAssertEqual(CameraGuideLibrary.shared.guides.map(\.id).count, ids.count)
    }

    func testRequiredFieldsAreFilled() throws {
        for (_, guide) in try guides() {
            let name = guide.id
            for text in [guide.camera, guide.shortName, guide.updated, guide.firmware, guide.intro] {
                XCTAssertFalse(blank(text), "\(name): an empty top-level field")
            }
            XCTAssertFalse(guide.matchModels.isEmpty, name)
            XCTAssertFalse(guide.requiredSettings.isEmpty, name)
            XCTAssertEqual(guide.quickStart.count, 10, "\(name): quick start must have 10 items")
            XCTAssertGreaterThanOrEqual(guide.tips.count, minimumTips[guide.id] ?? 20, "\(name): too few tips")
            XCTAssertFalse(guide.situations.isEmpty, name)
            XCTAssertGreaterThanOrEqual(guide.checklist.count, 3, "\(name): checklist groups")
            for item in guide.quickStart {
                XCTAssertFalse(blank(item.title) || blank(item.detail) || blank(item.menu ?? ""), "\(name) \(item.id)")
            }
            for item in guide.tips {
                XCTAssertFalse(blank(item.title) || blank(item.detail), "\(name) \(item.id)")
                XCTAssertNotNil(item.topic, "\(name) \(item.id): tip without a topic")
                XCTAssertFalse(item.genres.isEmpty, "\(name) \(item.id): tip without a genre")
            }
            for look in guide.looks {
                XCTAssertFalse(blank(look.name) || blank(look.base) || blank(look.description), "\(name) \(look.id)")
                XCTAssertGreaterThanOrEqual(look.parameters.count, 2, "\(name) \(look.id)")
                XCTAssertFalse(look.parameters.contains { blank($0.name) || blank($0.value) }, "\(name) \(look.id)")
            }
            for group in guide.checklist {
                XCTAssertFalse(blank(group.title) || group.items.isEmpty || group.items.contains(where: blank), "\(name) checklist")
            }
        }
    }

    func testEverySituationIsComplete() throws {
        for (_, guide) in try guides() {
            for situation in guide.situations {
                let label = "\(guide.id) \(situation.id)"
                XCTAssertFalse(blank(situation.title) || blank(situation.summary) || blank(situation.why), label)
                XCTAssertFalse(situation.watchFor.isEmpty || situation.watchFor.contains(where: blank), "\(label): watch for")
                XCTAssertFalse(situation.sources.isEmpty, "\(label): no sources")
                // The slot is a short label ("C2", "Dial 1"); notes about sharing go in watchFor.
                XCTAssertLessThanOrEqual(situation.slot.count, 20, "\(label): slot is a label, not a note")
                XCTAssertFalse(situation.slot.contains("("), "\(label): slot is a label, not a note")
                let names = situation.settings.map(\.name)
                for required in guide.requiredSettings {
                    XCTAssertTrue(names.contains(required), "\(label): missing setting \(required)")
                }
                XCTAssertEqual(Set(names).count, names.count, "\(label): a setting is listed twice")
                for setting in situation.settings {
                    XCTAssertFalse(blank(setting.name) || blank(setting.value), "\(label): empty setting")
                    if setting.check { XCTAssertFalse(blank(setting.checkNote ?? ""), "\(label) \(setting.name): check without a note") }
                }
            }
        }
    }

    func testIDsAreUniqueAndSourcesResolve() throws {
        for (_, guide) in try guides() {
            var ids: [String] = []
            ids += guide.quickStart.map(\.id) + guide.tips.map(\.id) + guide.situations.map(\.id)
            ids += guide.looks.map(\.id) + guide.settingsTransfer.options.map(\.id)
            XCTAssertEqual(Set(ids).count, ids.count, "\(guide.id): duplicate ids")
            XCTAssertEqual(Set(guide.sources.map(\.id)).count, guide.sources.count, "\(guide.id): duplicate source ids")
            for source in guide.sources {
                XCTAssertFalse(blank(source.title) || blank(source.author) || blank(source.site), "\(guide.id) \(source.id)")
                if let url = source.url {
                    XCTAssertFalse(url.isEmpty, "\(guide.id) \(source.id): empty url (leave it out instead)")
                    XCTAssertNotNil(CameraGuideLink.openableURL(url), "\(guide.id) \(source.id): not a safe https link: \(url)")
                    XCTAssertEqual(source.link, CameraGuideLink.openableURL(url), "\(guide.id) \(source.id)")
                } else {
                    XCTAssertNil(source.link, "\(guide.id) \(source.id)")
                }
            }
            let titleOnly = Set(guide.sources.filter { $0.kind == .videoTitleOnly }.map(\.id))
            let known = Set(guide.sources.map(\.id))
            var cited: [(String, [String])] = []
            cited += guide.quickStart.map { ($0.id, $0.sources) } + guide.tips.map { ($0.id, $0.sources) }
            cited += guide.situations.map { ($0.id, $0.sources) } + guide.looks.map { ($0.id, $0.sources) }
            cited += guide.settingsTransfer.options.map { ($0.id, $0.sources) }
            for (id, sources) in cited {
                XCTAssertFalse(sources.isEmpty, "\(guide.id) \(id): no sources")
                for source in sources {
                    XCTAssertTrue(known.contains(source), "\(guide.id) \(id): unknown source \(source)")
                    XCTAssertFalse(titleOnly.contains(source), "\(guide.id) \(id): cites a video known only by its title")
                }
            }
            for item in guide.quickStart + guide.tips where item.check {
                XCTAssertFalse(blank(item.checkNote ?? ""), "\(guide.id) \(item.id): check without a note")
            }
            for look in guide.looks where look.check {
                XCTAssertFalse(blank(look.checkNote ?? ""), "\(guide.id) \(look.id): check without a note")
            }
        }
    }

    func testLearnLinksPointAtRealRulesOncePerGuide() throws {
        let rules = Set(LearnRules.all.map(\.id))
        for (_, guide) in try guides() {
            let linked = guide.situations.flatMap(\.learnRules)
            XCTAssertEqual(Set(linked).count, linked.count, "\(guide.id): a Learn rule links to two setups")
            for rule in linked { XCTAssertTrue(rules.contains(rule), "\(guide.id): unknown Learn rule \(rule)") }
        }
    }

    func testTheAppNeverClaimsToWriteSettings() throws {
        for (_, guide) in try guides() {
            let transfer = guide.settingsTransfer
            XCTAssertFalse(transfer.appCanWrite, "\(guide.id): no camera has a documented way for this app to write settings")
            XCTAssertFalse(blank(transfer.summary) || blank(transfer.whyNot), guide.id)
            XCTAssertFalse(transfer.options.isEmpty, guide.id)
            for option in transfer.options {
                XCTAssertFalse(option.steps.isEmpty || option.steps.contains(where: blank) || blank(option.limits), "\(guide.id) \(option.id)")
            }
        }
    }

    /// The same check the offline scanner runs on bundled JSON, per guide, with a clearer message: web
    /// addresses and keys named "url" only as a source's url (checked above); nothing personal.
    func testNoWebAddressesOutsideSourceLinksOrPersonalDetails() throws {
        let sourceURL = try NSRegularExpression(pattern: #"^\.sources\[\d+\]\.url$"#)
        for url in try files() {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            var problems: [String] = []
            walk(object, path: "") { path, value in
                let isSourceURL = sourceURL.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
                if !isSourceURL {
                    if path.lowercased().hasSuffix(".url") { problems.append("\(path): url key") }
                    if !ScannedSwiftFile.urlProblems(in: value).isEmpty { problems.append("\(path): \(value)") }
                }
                let lowered = value.lowercased()
                for word in ["costa rica", "david"] where lowered.contains(word) { problems.append("\(path): \(word)") }
            }
            XCTAssertEqual(problems, [], url.lastPathComponent)
        }
    }

    private func walk(_ object: Any, path: String, _ visit: (String, String) -> Void) {
        if let text = object as? String {
            visit(path, text)
        } else if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                if key.lowercased() == "url" { visit("\(path).url", "") }
                walk(value, path: "\(path).\(key)", visit)
            }
        } else if let array = object as? [Any] {
            for (index, value) in array.enumerated() { walk(value, path: "\(path)[\(index)]", visit) }
        }
    }

    private func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// A small synthetic guide for the behaviour tests.
enum CameraGuideFixture {
    static let json = """
    {
      "schemaVersion": 1, "id": "test-cam", "camera": "Test Maker T-1", "shortName": "T-1", "family": "omSystem",
      "matchModels": ["T-1", "TEST T1"], "updated": "2026-12-22", "firmware": "Firmware 1.0.", "intro": "A test body.",
      "requiredSettings": ["Mode", "Shutter", "Focus mode"],
      "sources": [
        {"id": "s1", "title": "Instruction manual", "author": "Test Maker", "site": "Test Maker", "kind": "makerDoc", "detail": "Burst section"},
        {"id": "s2", "title": "Field notes", "author": "A. Writer", "site": "Example Journal", "date": "2026", "kind": "article"},
        {"id": "v1", "title": "Setup video", "author": "Some Channel", "site": "YouTube", "kind": "videoTitleOnly"}
      ],
      "quickStart": [{"id": "qs-1", "title": "Turn on pre-burst", "detail": "Catches take-offs.", "menu": "Menu 2", "sources": ["s1"]}],
      "tips": [
        {"id": "tip-burst", "title": "Short bursts for perched birds", "detail": "Use the low burst rate.", "topic": "drive", "genres": ["birds"], "sources": ["s1"]},
        {"id": "tip-zone", "title": "Zone focus on the street", "detail": "Pre-focus at 2 m.", "topic": "focus", "genres": ["street"], "check": true, "checkNote": "Menu name", "sources": ["s2"]}
      ],
      "situations": [
        {"id": "takeoffs", "title": "Take-offs", "genre": "birds", "summary": "Birds about to fly.",
         "settings": [
           {"name": "Focus mode", "value": "C-AF", "menu": "AF menu"},
           {"name": "Pre-burst frames", "value": "20"},
           {"name": "Mode", "value": "M"},
           {"name": "Shutter", "value": "1/2000 s"},
           {"name": "Flash", "value": "Not used"}
         ],
         "why": "Fast.", "watchFor": ["Battery"], "slot": "C2", "learnRules": ["features.proCapture"], "sources": ["s1"]},
        {"id": "street", "title": "Street", "genre": "street", "summary": "Walking around.",
         "settings": [{"name": "Mode", "value": "A"}, {"name": "Shutter", "value": "Auto"}, {"name": "Focus mode", "value": "MF"}],
         "why": "Quick.", "watchFor": ["Light"], "slot": "", "sources": ["s2"]}
      ],
      "looks": [{"id": "look-warm", "name": "Warm", "base": "Natural", "description": "Warm.", "parameters": [{"name": "Saturation", "value": "+1"}, {"name": "Contrast", "value": "-1"}], "slot": "", "sources": ["s2"]}],
      "settingsTransfer": {"summary": "Custom modes only.", "appCanWrite": false, "whyNot": "Not documented.",
        "options": [{"id": "custom", "title": "Custom modes", "kind": "onCamera", "confidence": "maker", "steps": ["Open Menu 1", "Assign"], "limits": "On this body only.", "sources": ["s1"]}]},
      "checklist": [{"title": "Before", "items": ["Charge"]}]
    }
    """

    static var guide: CameraGuide {
        // swiftlint:disable:next force_try
        try! CameraGuideLibrary.decode(Data(json.utf8))
    }
}

final class CameraGuideBehaviourTests: XCTestCase {
    func testDecodesWithDefaultsAndCitations() {
        let guide = CameraGuideFixture.guide
        XCTAssertEqual(guide.variants, [])
        XCTAssertFalse(guide.tips[0].check)
        XCTAssertEqual(guide.source("s1")?.citation, "Test Maker: \u{201C}Instruction manual\u{201D}, Burst section")
        XCTAssertEqual(guide.source("s2")?.citation, "A. Writer, \u{201C}Field notes\u{201D}, Example Journal (2026)")
        XCTAssertEqual(guide.source("v1")?.citation, "Some Channel: \u{201C}Setup video\u{201D} (YouTube video)")
        XCTAssertEqual(guide.sources(for: ["s2", "missing", "s1"]).map(\.id), ["s2", "s1"])
    }

    func testRefusesOtherSchemaVersions() {
        let newer = CameraGuideFixture.json.replacingOccurrences(of: "\"schemaVersion\": 1", with: "\"schemaVersion\": 2")
        XCTAssertThrowsError(try CameraGuideLibrary.decode(Data(newer.utf8))) { error in
            XCTAssertEqual(error as? CameraGuideLibrary.LoadError, .unsupportedVersion(2))
        }
    }

    func testModelMatching() {
        let guide = CameraGuideFixture.guide
        XCTAssertTrue(guide.matches(model: "T-1"))
        XCTAssertTrue(guide.matches(model: "t1"))
        XCTAssertTrue(guide.matches(model: "T-1 Mark II"), "a variant of the same body")
        XCTAssertFalse(guide.matches(model: "T-10"), "another body")
        XCTAssertFalse(guide.matches(model: ""))
        XCTAssertTrue(guide.matches(model: "Test T1"))

        let library = CameraGuideLibrary(guides: [guide])
        let camera = LearnCamera(key: "TEST MAKER|T-1", name: "Test Maker T-1", family: .omSystem)
        XCTAssertEqual(library.guide(for: camera)?.id, "test-cam")
        XCTAssertNil(library.guide(for: LearnCamera(key: "TEST MAKER|T-2", name: "T-2", family: .omSystem)))
    }

    func testLearnTipFindsItsSetup() {
        let library = CameraGuideLibrary(guides: [CameraGuideFixture.guide])
        let camera = LearnCamera(key: "TEST MAKER|T-1", name: "Test Maker T-1", family: .omSystem)
        XCTAssertEqual(library.setup(forRule: "features.proCapture", camera: camera)?.situation.id, "takeoffs")
        XCTAssertNil(library.setup(forRule: "focus.snapFocus", camera: camera))
    }

    func testLearnFocusCardNamesTheMatchingSetup() throws {
        let library = CameraGuideLibrary.shared
        try XCTSkipIf(library.guide(id: "om-3") == nil, "guides not bundled")
        let match = library.setup(forDrillSituation: "perched-birds", cameraKey: "OM DIGITAL SOLUTIONS|OM-3")
        XCTAssertEqual(match?.situation.id, "perched-small-birds", "the setup whose name matches the drill wins")
        XCTAssertEqual(library.setup(forDrillSituation: "family-groups", cameraKey: "OM DIGITAL SOLUTIONS|OM-3")?.situation.id,
                       "family-portraits")
        XCTAssertNil(library.setup(forDrillSituation: "no-such-drill", cameraKey: "OM DIGITAL SOLUTIONS|OM-3"))
        XCTAssertNil(library.setup(forDrillSituation: "perched-birds", cameraKey: "APPLE|TEST PHONE"))
        CameraGuideLibrary.installLearnHook(library)
        defer { LearnGuideHook.setupTitle = nil }
        XCTAssertEqual(LearnGuideHook.setupTitle?("OM DIGITAL SOLUTIONS|OM-3", "perched-birds"),
                       "Setup in the OM-3 guide: Small perched birds in dense foliage, C1")
    }

    func testSearch() {
        let guides = [CameraGuideFixture.guide]
        XCTAssertEqual(CameraGuideSearch.search("  ", in: guides), [])
        let burst = CameraGuideSearch.search("burst", in: guides)
        XCTAssertEqual(burst.first?.itemID, "tip-burst", "a title match ranks first")
        XCTAssertTrue(burst.contains { $0.itemID == "qs-1" })
        // Every word must match; settings values are searched too.
        XCTAssertEqual(CameraGuideSearch.search("take-offs c-af", in: guides).map(\.itemID), ["takeoffs"])
        XCTAssertEqual(CameraGuideSearch.search("STREET", in: guides).first?.itemID, "street")
        XCTAssertEqual(CameraGuideSearch.search("saturation", in: guides).map(\.kind), [.look])
        XCTAssertEqual(CameraGuideSearch.search("assign", in: guides).map(\.kind), [.transfer])
        XCTAssertEqual(CameraGuideSearch.search("burst", in: guides, guideID: "other"), [])
        XCTAssertEqual(CameraGuideSearch.search("zebra", in: guides), [])
    }

    func testStepFlowOrderAndProgress() {
        let guide = CameraGuideFixture.guide
        let situation = guide.situations[0]
        var flow = CameraGuideSetupFlow(guide: guide, situation: situation)
        // Required order first, then extras; "Not used" left out; save last.
        XCTAssertEqual(flow.steps.map(\.id), ["Mode", "Shutter", "Focus mode", "Pre-burst frames", "save"])
        XCTAssertEqual(flow.steps.last?.title, "Save to C2")
        XCTAssertEqual(flow.current, 0)
        XCTAssertEqual(flow.progressText, "0 of 5 set")

        flow.completeCurrent()
        XCTAssertEqual(flow.current, 1)
        flow.go(to: 3)
        flow.completeCurrent()
        XCTAssertEqual(flow.current, 4, "moves to the next unticked step after it")
        flow.completeCurrent()
        XCTAssertEqual(flow.current, 1, "wraps to the first unticked step")
        flow.toggle("Shutter")
        flow.toggle("Focus mode")
        XCTAssertTrue(flow.isComplete)
        XCTAssertEqual(flow.progress, 1)
        flow.toggle("Mode")
        XCTAssertFalse(flow.isComplete)
        flow.toggle("nonexistent")
        XCTAssertEqual(flow.doneCount, 4)

        flow.back()
        flow.skip()
        flow.go(to: 99)
        XCTAssertTrue(flow.steps.indices.contains(flow.current))
        flow.reset()
        XCTAssertEqual(flow.doneCount, 0)
        XCTAssertEqual(flow.current, 0)

        let street = CameraGuideSetupFlow(guide: guide, situation: guide.situations[1])
        XCTAssertFalse(street.steps.contains { $0.id == "save" }, "no slot, no save step")
    }

    func testStepTicksAreKept() throws {
        let suite = "CameraGuideTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CameraGuideSetupStore(defaults: defaults)
        let guide = CameraGuideFixture.guide
        let situation = guide.situations[0]
        var flow = store.flow(guide: guide, situation: situation)
        flow.completeCurrent()
        flow.completeCurrent()
        store.save(flow)
        let again = store.flow(guide: guide, situation: situation)
        XCTAssertEqual(again.doneCount, 2)
        XCTAssertEqual(again.current, 2, "opens on the first step not yet set")
        // A stored step that no longer exists is ignored.
        defaults.set(["Mode", "Old setting"], forKey: CameraGuideSetupStore.key(guide: guide.id, situation: situation.id))
        XCTAssertEqual(store.flow(guide: guide, situation: situation).doneCount, 1)
        var cleared = again
        cleared.reset()
        store.save(cleared)
        XCTAssertNil(defaults.object(forKey: CameraGuideSetupStore.key(guide: guide.id, situation: situation.id)))
    }

    func testPrintableText() {
        let guide = CameraGuideFixture.guide
        let text = CameraGuideText.situation(guide, guide.situations[0])
        XCTAssertTrue(text.hasPrefix("Test Maker T-1: Take-offs"))
        XCTAssertTrue(text.contains("[ ] Focus mode: C-AF (AF menu)"))
        XCTAssertTrue(text.hasSuffix("Save to C2."))
        XCTAssertTrue(CameraGuideText.checklist(guide).contains("[ ] Charge"))
    }

    func testWording() {
        let guide = CameraGuideFixture.guide
        XCTAssertEqual(CameraGuideWording.counts(guide), "2 setups · 2 tips")
    }
}
