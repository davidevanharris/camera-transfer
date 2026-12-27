import XCTest
@testable import CameraTransfer

/// Phone landscape: controls in a rail beside the photo (`CompactHeightLayout`).
final class CompactHeightLayoutTests: XCTestCase {
    private let large = 3   // the default text size
    private let ax3 = 9

    // An iPhone 17 Pro on its side: 874 × 402 pt; under a 32 pt bar and the home indicator, about 874 × 350.
    private let phoneWidth = 874.0
    private let phoneHeight = 350.0

    func testRailOnlyWithCompactHeightAndAWideScreen() {
        XCTAssertTrue(CompactHeightLayout.usesSideRail(compactHeight: true, width: phoneWidth, height: phoneHeight))
        // Portrait phone and iPad are never compact in height.
        XCTAssertFalse(CompactHeightLayout.usesSideRail(compactHeight: false, width: 402, height: 874))
        XCTAssertFalse(CompactHeightLayout.usesSideRail(compactHeight: false, width: 1180, height: 820))
        // Not before the size is known.
        XCTAssertFalse(CompactHeightLayout.usesSideRail(compactHeight: true, width: 0, height: 0))
        XCTAssertFalse(CompactHeightLayout.usesSideRail(compactHeight: true, width: 300, height: 400))
    }

    func testRailWidthStaysWithinItsLimits() {
        XCTAssertEqual(CompactHeightLayout.railWidth(containerWidth: phoneWidth, sizeIndex: large), 297)
        // The smallest phone on its side (667 pt) still gets the minimum.
        XCTAssertEqual(CompactHeightLayout.railWidth(containerWidth: 667, sizeIndex: large), 260)
        // The largest phone (956 pt) is capped.
        XCTAssertEqual(CompactHeightLayout.railWidth(containerWidth: 956, sizeIndex: large), 325)
        XCTAssertEqual(CompactHeightLayout.railWidth(containerWidth: 1200, sizeIndex: large), 340)
    }

    func testRailIsWiderAtAccessibilitySizesButNeverHalfTheScreen() {
        let ax = CompactHeightLayout.railWidth(containerWidth: phoneWidth, sizeIndex: ax3)
        XCTAssertGreaterThan(ax, CompactHeightLayout.railWidth(containerWidth: phoneWidth, sizeIndex: large))
        XCTAssertLessThanOrEqual(ax, phoneWidth / 2)
        XCTAssertLessThanOrEqual(CompactHeightLayout.railWidth(containerWidth: 500, sizeIndex: ax3), 250)
    }

    func testRailGivesA3x2PhotoMoreRoomThanControlsUnderIt() {
        // Before: about 190 pt of filmstrip and decisions under the photo (Burst Review's band).
        let stacked = CompactHeightLayout.photoAreaShareStacked(width: phoneWidth, height: phoneHeight, aspect: 1.5,
                                                                 controlsHeight: 190)
        let rail = CompactHeightLayout.photoAreaShareWithRail(width: phoneWidth, height: phoneHeight, aspect: 1.5,
                                                              sizeIndex: large)
        XCTAssertGreaterThan(rail, stacked * 2.5)
        XCTAssertGreaterThan(rail, 0.5)
    }

    func testA4x3PhotoLosesAlmostNothingToTheRail() {
        // Fitted to the full 874 pt width the photo is limited by the height anyway.
        let full = CompactHeightLayout.fitted(boxWidth: phoneWidth, boxHeight: phoneHeight, aspect: 4.0 / 3.0)
        let box = phoneWidth - CompactHeightLayout.railWidth(containerWidth: phoneWidth, sizeIndex: large)
        let withRail = CompactHeightLayout.fitted(boxWidth: box, boxHeight: phoneHeight, aspect: 4.0 / 3.0)
        XCTAssertEqual(withRail.height, full.height, accuracy: 0.5)
    }

    func testFittedHandlesEmptyBoxes() {
        let empty = CompactHeightLayout.fitted(boxWidth: 0, boxHeight: 100, aspect: 1.5)
        XCTAssertEqual(empty.width, 0)
        XCTAssertEqual(empty.height, 0)
        let tall = CompactHeightLayout.fitted(boxWidth: 300, boxHeight: 1000, aspect: 1.5)
        XCTAssertEqual(tall.width, 300)
        XCTAssertEqual(tall.height, 200)
    }

    func testBottomActionsShareOneRowOnlyInLandscape() {
        XCTAssertTrue(CompactHeightLayout.bottomActionsInOneRow(compactHeight: true))
        XCTAssertFalse(CompactHeightLayout.bottomActionsInOneRow(compactHeight: false))
    }

    func testActivityIsARingFloatingInTheCornerInLandscape() {
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: true, compactHeight: true), .ring)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: false, hasActivity: true, compactHeight: false), .pill)
        // Undo still leads, and an immersive screen still has nothing.
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: false, hasUndo: true, hasActivity: true, compactHeight: true), .undoWithRing)
        XCTAssertEqual(ShellAccessoryPolicy.mode(immersive: true, hasUndo: true, hasActivity: true, compactHeight: true), .hidden)
        XCTAssertTrue(ShellAccessoryPolicy.floats(compactHeight: true))
        XCTAssertFalse(ShellAccessoryPolicy.floats(compactHeight: false))
    }
}
