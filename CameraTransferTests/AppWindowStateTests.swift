import XCTest
@testable import CameraTransfer

/// iPad windows side by side: each has its own tab, sheets, navigation and selection; the importer, the
/// FTP server and the cameras are the app's one set.
@MainActor
final class AppWindowStateTests: XCTestCase {
    func testEachWindowHasItsOwnPresentationState() {
        let services = AppServices(makeCameras: false)
        let first = AppModel(services: services)
        let second = AppModel(services: services)

        first.showSettings = true
        first.settingsPath = [.privacy]
        first.selectedTab = .cull
        first.importRoute = .trips
        first.showHistory = true
        first.libraryModel.isSelecting = true
        first.libraryModel.selection = ["a"]

        XCTAssertFalse(second.showSettings, "Settings opened in one window only")
        XCTAssertTrue(second.settingsPath.isEmpty)
        XCTAssertEqual(second.selectedTab, .home)
        XCTAssertNil(second.importRoute)
        XCTAssertFalse(second.showHistory)
        XCTAssertFalse(second.libraryModel.isSelecting)
        XCTAssertTrue(second.libraryModel.selection.isEmpty)
        XCTAssertFalse(first.libraryModel === second.libraryModel)
    }

    func testWindowsShareTheWork() {
        let services = AppServices(makeCameras: false)
        let first = AppModel(services: services)
        let second = AppModel(services: services)
        XCTAssertTrue(first.importer === second.importer)
        XCTAssertTrue(first.ftpController === second.ftpController)
        XCTAssertTrue(first.rawPairingModel === second.rawPairingModel)
        XCTAssertTrue(first.services === second.services)
        XCTAssertEqual(Set(first.browsers.keys), Set(second.browsers.keys))
    }

    func testImportIsOnScreenWhenAnyWindowShowsIt() {
        let services = AppServices(makeCameras: false)
        let first = AppModel(services: services)
        let second = AppModel(services: services)
        XCTAssertFalse(services.anyWindowShowsImport)
        second.selectedTab = .importer
        XCTAssertTrue(services.anyWindowShowsImport, "the other window shows Import")
        second.showSettings = true
        XCTAssertFalse(services.anyWindowShowsImport, "Settings covers it")
        first.selectedTab = .importer
        XCTAssertTrue(services.anyWindowShowsImport)
    }

    func testAClosedWindowDropsOut() {
        let services = AppServices(makeCameras: false)
        let kept = AppModel(services: services)
        do {
            let closed = AppModel(services: services)
            closed.selectedTab = .importer
            XCTAssertEqual(services.openWindows.count, 2)
        }
        XCTAssertEqual(services.openWindows.count, 1)
        XCTAssertFalse(services.anyWindowShowsImport)
        _ = kept
    }

    func testStartUpRunsOncePerAppNotPerWindow() async {
        let services = AppServices(makeCameras: false)
        services.startedUp = true
        let window = AppModel(services: services)
        await window.startUp()
        XCTAssertNil(window.notice, "a second window does not run the start-up again")
    }
}
