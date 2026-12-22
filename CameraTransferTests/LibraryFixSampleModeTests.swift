import XCTest
@testable import CameraTransfer

/// Audit (sample mode): `-SampleScreen` does nothing outside the simulator.
final class SampleModeDeviceTests: XCTestCase {
    func testSampleScreenIsReadOnlyWhereAllowed() {
        let arguments = ["app", "-SampleScreen", "library"]
        XCTAssertEqual(SampleMode.requestedScreen(in: arguments, allowed: true), .library)
        XCTAssertNil(SampleMode.requestedScreen(in: arguments, allowed: false),
                     "On a device the launch argument must do nothing")
    }

    func testNoArgumentOrUnknownNameIsNil() {
        XCTAssertNil(SampleMode.requestedScreen(in: ["app"], allowed: true))
        XCTAssertNil(SampleMode.requestedScreen(in: ["app", "-SampleScreen"], allowed: true))
        XCTAssertNil(SampleMode.requestedScreen(in: ["app", "-SampleScreen", "no-such-screen"], allowed: true))
    }

    func testSimulatorBuildAllowsSampleMode() {
        #if targetEnvironment(simulator)
        XCTAssertTrue(SampleMode.isAllowed)
        #else
        XCTAssertFalse(SampleMode.isAllowed)
        #endif
    }
}
