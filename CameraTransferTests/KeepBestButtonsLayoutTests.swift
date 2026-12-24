import XCTest
@testable import CameraTransfer

/// Keep Best 1 and Keep Best 2 share one row under the photo, and stack only at accessibility text sizes.
final class KeepBestButtonsLayoutTests: XCTestCase {
    func testTwoButtonsShareOneRowAtOrdinaryTextSizes() {
        XCTAssertEqual(KeepBestButtons.layout(buttonCount: 2, isAccessibilitySize: false), .row)
    }

    func testTwoButtonsStackAtAccessibilityTextSizes() {
        XCTAssertEqual(KeepBestButtons.layout(buttonCount: 2, isAccessibilitySize: true), .stacked)
    }

    func testOneButtonIsAlwaysOneRow() {
        XCTAssertEqual(KeepBestButtons.layout(buttonCount: 1, isAccessibilitySize: false), .row)
        XCTAssertEqual(KeepBestButtons.layout(buttonCount: 1, isAccessibilitySize: true), .row)
    }
}
