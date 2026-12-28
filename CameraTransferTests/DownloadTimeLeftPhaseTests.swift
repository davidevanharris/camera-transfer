import XCTest
import UIKit
@testable import CameraTransfer

/// The Wi-Fi download's time-left figure: Control Center (inactive, the download still running) is not
/// background time.
final class DownloadTimeLeftPhaseTests: XCTestCase {
    func testOnlyTheBackgroundStopsTheClock() {
        XCTAssertTrue(CameraBrowserViewModel.countsTowardSpeed(.active))
        XCTAssertTrue(CameraBrowserViewModel.countsTowardSpeed(.inactive), "Control Center pulled down: still on screen")
        XCTAssertFalse(CameraBrowserViewModel.countsTowardSpeed(.background))
    }

    /// The bar is not the only screen a download runs under: the model hears the app leave and return.
    func testTheBarNoLongerDecidesForTheModel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let view = try String(contentsOf: root.appendingPathComponent("CameraTransfer/UI/CameraBrowserView.swift"), encoding: .utf8)
        XCTAssertFalse(view.contains("setDownloadInForeground(phase == .active)"))
        let model = try String(contentsOf: root.appendingPathComponent("CameraTransfer/UI/CameraBrowserViewModel.swift"), encoding: .utf8)
        XCTAssertTrue(model.contains("UIApplication.didEnterBackgroundNotification"))
    }
}
