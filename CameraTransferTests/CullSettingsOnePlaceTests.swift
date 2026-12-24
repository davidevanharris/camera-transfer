import XCTest
@testable import CameraTransfer

/// Settings › Cull Settings and Cull's "Cull Options…" sheet are one page (`CullTuningView`): tuning first,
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

    func testPresentationTitles() {
        XCTAssertEqual(CullSettingsPresentation.sheet.title, "Cull Options")
        XCTAssertEqual(CullSettingsPresentation.page.title, "Cull Settings")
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
}
