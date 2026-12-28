import XCTest

/// Screenshot tooling only: turns the simulator itself to landscape (or back) so the iPad, whose apps cannot ask
/// to rotate, can be captured on its side. Skipped unless run with `TEST_RUNNER_CT_ROTATE=landscape` or
/// `TEST_RUNNER_CT_ROTATE=portrait` (xcodebuild passes TEST_RUNNER_ variables to the runner without the prefix).
final class RotateDeviceForScreenshots: XCTestCase {
    func testRotateDevice() throws {
        let wanted = ProcessInfo.processInfo.environment["CT_ROTATE"]
        try XCTSkipIf(wanted == nil, "Only for screenshot runs")
        XCUIDevice.shared.orientation = wanted == "portrait" ? .portrait : .landscapeLeft
        sleep(2)
        XCTAssertEqual(XCUIDevice.shared.orientation, wanted == "portrait" ? .portrait : .landscapeLeft)
    }
}
