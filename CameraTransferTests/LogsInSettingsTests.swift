import XCTest
@testable import CameraTransfer

/// The Cull Log and the Import Log live in Settings › Logs and Troubleshooting: search finds them there.
final class LogsInSettingsTests: XCTestCase {
    func testSearchingForTheCullLogFindsLogsAndTroubleshooting() {
        XCTAssertTrue(SettingsCatalog.search("cull log").contains { $0.id == "diagnostics" })
    }

    func testSearchingForTheImportLogFindsLogsAndTroubleshooting() {
        XCTAssertTrue(SettingsCatalog.search("import log").contains { $0.id == "diagnostics" })
    }

    func testLogsStillLeadsWithLogsAndTroubleshooting() {
        XCTAssertEqual(SettingsCatalog.search("Logs").first?.id, "diagnostics")
    }
}
