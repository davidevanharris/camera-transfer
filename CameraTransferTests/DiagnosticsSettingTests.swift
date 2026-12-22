import XCTest
@testable import CameraTransfer

/// Developer and lab tools sit behind one Diagnostics switch in Settings › Advanced, off by default; logs stay
/// reachable without it, and the Simulator-only note stays Simulator-only.
final class DiagnosticsSettingTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "diagnostics-\(UUID().uuidString)")!
    }

    private func appSource(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer").appendingPathComponent(path), encoding: .utf8)
    }

    func testOffByDefault() {
        XCTAssertFalse(DiagnosticsSetting.isOn(freshDefaults()))
    }

    func testALabSwitchWorksOnlyWithDiagnosticsOn() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: ResponsivenessSetting.key)
        XCTAssertFalse(DiagnosticsSetting.allows(ResponsivenessSetting.key, defaults), "its own switch alone is not enough")
        defaults.set(true, forKey: DiagnosticsSetting.key)
        XCTAssertTrue(DiagnosticsSetting.allows(ResponsivenessSetting.key, defaults))
        defaults.set(false, forKey: ResponsivenessSetting.key)
        XCTAssertFalse(DiagnosticsSetting.allows(ResponsivenessSetting.key, defaults))
    }

    func testTheSwitchIsInAdvancedAndLogsDoNotDependOnIt() throws {
        let advanced = try appSource("UI/Shell/SettingsShell.swift")
        XCTAssertTrue(advanced.contains("Toggle(DiagnosticsSetting.title, isOn: $diagnostics)"))
        // The Logs row comes before (outside) the Diagnostics section.
        let logs = try XCTUnwrap(advanced.range(of: "SettingsRoute.diagnostics"))
        let toggle = try XCTUnwrap(advanced.range(of: "Toggle(DiagnosticsSetting.title"))
        XCTAssertLessThan(logs.lowerBound, toggle.lowerBound)
        XCTAssertFalse(try appSource("UI/DiagnosticsViews.swift").contains("DiagnosticsSetting"), "the logs screen is never hidden")
    }

    func testLabToolsAreGated() throws {
        let tuning = try appSource("UI/Culling/CullTuningView.swift")
        let gate = try XCTUnwrap(tuning.range(of: "if diagnostics {"))
        let lab = try XCTUnwrap(tuning.range(of: "AssessmentLabView(model: model)"))
        let responsiveness = try XCTUnwrap(tuning.range(of: "Toggle(ResponsivenessWording.settingTitle"))
        XCTAssertLessThan(gate.lowerBound, responsiveness.lowerBound)
        XCTAssertLessThan(gate.lowerBound, lab.lowerBound)
        let review = try appSource("UI/Culling/BurstReviewView.swift")
        XCTAssertTrue(review.contains("experimentalCompositeSwitch && diagnostics"))
        XCTAssertTrue(review.contains("if diagnostics, let a = model.analyses[id]"), "score numbers in Details")
        XCTAssertTrue(try appSource("UI/Culling/SpeciesSettingsView.swift").contains("if diagnostics {"), "species benchmark")
    }

    func testSimulatorNoteStaysSimulatorOnly() throws {
        let settings = try appSource("UI/SettingsView.swift")
        let note = try XCTUnwrap(settings.range(of: "mock_cameras.py"))
        let guardStart = try XCTUnwrap(settings.range(of: "#if targetEnvironment(simulator)"))
        XCTAssertLessThan(guardStart.lowerBound, note.lowerBound)
    }
}
