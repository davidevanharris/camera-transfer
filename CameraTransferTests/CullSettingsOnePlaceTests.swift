import XCTest
@testable import CameraTransfer

/// Settings › Cull Settings and Cull's "Cull Settings…" sheet are one page (`CullTuningView`): tuning first,
/// then iCloud, ratings, the cache and overnight analysis. Search finds it by its tuning words.
final class CullSettingsOnePlaceTests: XCTestCase {
    private func appSource(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer").appendingPathComponent(path), encoding: .utf8)
    }

    func testSearchFindsTheTuningWords() {
        for query in ["strictness", "burst gap", "Strictness", "best picks", "motion blur", "similar shots",
                      "focus stacks", "single photos", "overnight", "cache"] {
            XCTAssertEqual(SettingsCatalog.search(query).first?.id, "culling", query)
        }
        // Words other pages share still list it.
        for query in ["cull options", "icloud", "ratings"] {
            XCTAssertTrue(SettingsCatalog.search(query).contains { $0.id == "culling" }, query)
        }
    }

    func testTheEntryOpensTheCullPage() throws {
        let entry = try XCTUnwrap(SettingsCatalog.entry("culling"))
        XCTAssertEqual(entry.place, .page(.culling))
        XCTAssertEqual(SettingsRoute(.culling), .culling)
        XCTAssertLessThanOrEqual(entry.explanation.count, 90)
        XCTAssertTrue(entry.explanation.hasPrefix("Strictness"), "tuning is named first, as on the page")
    }

    func testOtherSearchesAreUnchanged() {
        XCTAssertEqual(SettingsCatalog.search("keep a copy").first?.id, SettingsCatalog.keepCopy)
        XCTAssertEqual(SettingsCatalog.search("import defaults").first?.id, SettingsCatalog.importDefaults)
        XCTAssertEqual(SettingsCatalog.search("Logs").first?.id, "diagnostics")
        XCTAssertEqual(SettingsCatalog.search("raw pairing").first?.id, "rawPairing")
    }

    func testOneTitleEverywhere() throws {
        XCTAssertEqual(CullSettingsPresentation.sheet.title, "Cull Settings")
        XCTAssertEqual(CullSettingsPresentation.page.title, "Cull Settings")
        XCTAssertEqual(SettingsCatalog.entry("culling")?.title, CullSettingsPresentation.title)
        XCTAssertTrue(CullScreenWording.singlesFooter(count: 2).hasSuffix("turn them on in Cull Settings."))
        XCTAssertTrue(DiagnosticsSetting.footer.contains("Cull Settings"))
        // The old name is gone from the screens that showed it.
        for path in ["UI/Culling/CullRootView.swift", "UI/Culling/CullTuningView.swift", "UI/Culling/CullSettingsPage.swift",
                     "UI/Culling/CullSessionModel.swift", "Core/Culling/CullScreenWording.swift",
                     "Core/Shell/DiagnosticsSetting.swift", "UI/SettingsView.swift"] {
            XCTAssertFalse(try appSource(path).contains("Cull Options"), path)
        }
        XCTAssertTrue(try appSource("UI/Culling/CullRootView.swift").contains("Label(\"Cull Settings\\u{2026}\""))
    }

    func testBothEntryPointsShowTheSamePage() throws {
        let settings = try appSource("UI/SettingsView.swift")
        XCTAssertTrue(settings.contains("CullTuningView(model: nil, presentation: .page)"))
        XCTAssertFalse(settings.contains("CullSettingsSection()"), "the old separate page is gone")
        XCTAssertTrue(try appSource("UI/Culling/CullRootView.swift").contains("CullTuningView(model: model)"))
    }

    func testTuningComesFirstThenICloudRatingsCacheAndOvernight() throws {
        let page = try appSource("UI/Culling/CullTuningView.swift")
        let strictness = try XCTUnwrap(page.range(of: "Slider(value: $strictness"))
        let gap = try XCTUnwrap(page.range(of: "Slider(value: $gapSensitivity"))
        let reset = try XCTUnwrap(page.range(of: "Button(\"Reset to defaults\")"))
        let cull = try XCTUnwrap(page.range(of: "                CullSettingsSection()"))
        let night = try XCTUnwrap(page.range(of: "NightAnalysisSettingsSection()"))
        XCTAssertLessThan(strictness.lowerBound, gap.lowerBound)
        XCTAssertLessThan(gap.lowerBound, reset.lowerBound)
        XCTAssertLessThan(reset.lowerBound, cull.lowerBound)
        XCTAssertLessThan(cull.lowerBound, night.lowerBound)
        // iCloud, then ratings, then the cache, inside the Cull section.
        let iCloud = try XCTUnwrap(page.range(of: "Let Photos Download iCloud Originals"))
        let ratings = try XCTUnwrap(page.range(of: "Set Favorites and Star Ratings When Applying"))
        let cache = try XCTUnwrap(page.range(of: "Clear analysis cache"))
        XCTAssertLessThan(iCloud.lowerBound, ratings.lowerBound)
        XCTAssertLessThan(ratings.lowerBound, cache.lowerBound)
    }

    func testNoSettingKeyIsLost() throws {
        let page = try appSource("UI/Culling/CullTuningView.swift")
        for key in ["SettingsKey.cullStrictness", "SettingsKey.cullKeepersPerBurst", "SettingsKey.cullGapSensitivity",
                    "SettingsKey.cullNoSubjectPenalty", "SettingsKey.cullHeadLock", "SettingsKey.cullShowSingles",
                    "SettingsKey.cullStackOption", "SettingsKey.cullExperimentalComposite",
                    "SettingsKey.cullSimilarWindow", "SettingsKey.cullSimilarThreshold", "ResponsivenessSetting.key",
                    "DiagnosticsSetting.key", "SubjectQualitySetting.key",
                    "SettingsKey.cullAllowICloudDownload", "SettingsKey.cullRatePicks"] {
            XCTAssertTrue(page.contains(key), key)
        }
        let night = try appSource("UI/Culling/NightAnalysisSettingsSection.swift")
        XCTAssertTrue(night.contains("NightAnalysisSettings.enabledKey"))
        XCTAssertTrue(night.contains("NightAnalysisSettings.reminderKey"))
    }

    // MARK: One re-rank per change

    @MainActor
    private func tuningLines(_ model: CullSessionModel) -> Int {
        model.log.filter { $0.contains("Tuning:") }.count
    }

    /// Counts `cullTuningChangedInSettings` posts while `body` runs.
    @MainActor
    private func broadcasts(_ body: () -> Void) -> Int {
        let counter = PostCounter()
        let token = NotificationCenter.default.addObserver(forName: .cullTuningChangedInSettings, object: nil, queue: nil) { _ in
            counter.count += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        body()
        return counter.count
    }

    @MainActor
    func testAChangeFromSettingsTellsTheCullTabOnce() {
        CullTuningChange.flush()
        XCTAssertEqual(broadcasts {
            CullTuningChange.apply(to: nil)
            CullTuningChange.flush()
        }, 1)
        XCTAssertEqual(broadcasts { CullTuningChange.flush() }, 0, "nothing pending: no second re-rank")
    }

    @MainActor
    func testResetToDefaultsIsOneReRank() {
        CullTuningChange.flush()
        XCTAssertEqual(broadcasts {
            for _ in 0..<10 { CullTuningChange.apply(to: nil) }
            CullTuningChange.flush()
        }, 1)
    }

    @MainActor
    func testTheSheetReRanksItsOwnSessionOnceAndTellsNoOne() {
        CullTuningChange.flush()
        let session = CullSessionModel()
        let before = tuningLines(session)
        XCTAssertEqual(broadcasts {
            CullTuningChange.apply(to: session)
            CullTuningChange.apply(to: session)
            CullTuningChange.flush()
            CullTuningChange.flush()
        }, 0)
        XCTAssertEqual(tuningLines(session) - before, 1)
    }

    @MainActor
    func testTheJoinedReRankRunsOnItsOwn() async {
        CullTuningChange.flush()
        let counter = PostCounter()
        let token = NotificationCenter.default.addObserver(forName: .cullTuningChangedInSettings, object: nil, queue: nil) { _ in
            counter.count += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        CullTuningChange.apply(to: nil)
        CullTuningChange.apply(to: nil)
        XCTAssertEqual(counter.count, 0, "joined into the next turn of the main loop")
        for _ in 0..<20 where counter.count == 0 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(counter.count, 1)
    }

    func testEveryTuningChangeGoesThroughOnePath() throws {
        let page = try appSource("UI/Culling/CullTuningView.swift")
        XCTAssertFalse(page.contains("model.applyTuning()"), "no second, direct re-rank")
        XCTAssertEqual(page.components(separatedBy: "CullTuningChange.apply(to: model)").count - 1, 10)
        let root = try appSource("UI/Culling/CullRootView.swift")
        XCTAssertEqual(root.components(separatedBy: ".cullTuningChangedInSettings").count - 1, 1, "the Cull tab listens once")
        XCTAssertTrue(root.contains("if model.hasSession { model.applyTuning() }"))
    }
}

/// Notifications are posted on the main thread here; the box only satisfies the observer's Sendable block.
private final class PostCounter: @unchecked Sendable {
    var count = 0
}
