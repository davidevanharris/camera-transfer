import XCTest
@testable import CameraTransfer

/// The card screen's layout rules: iPhone landscape uses its width; portrait iPhone and iPad keep theirs.
final class ImportScreenLayoutTests: XCTestCase {
    private func layout(width: CGFloat = 390, regular: Bool = false, short: Bool = false, ax: Bool = false,
                        status: Bool = true, photos: Bool = true) -> ImportScreenLayout {
        ImportScreenLayout.make(width: width, regularWidth: regular, short: short, accessibilityText: ax,
                                hasStatus: status, hasPhotos: photos)
    }

    // MARK: Portrait iPhone (unchanged)

    func testPortraitPhoneWithStatusPinsItAboveAndTheButtonBelow() {
        let l = layout()
        XCTAssertEqual(l.status, .pinnedTop)
        XCTAssertTrue(l.buttonInBottomSlot)
        XCTAssertFalse(l.showsPreviewPane)
        XCTAssertFalse(l.compactBars)
    }

    func testPortraitPhoneAtAccessibilitySizesScrollsTheStatusAndTheButton() {
        let l = layout(ax: true)
        XCTAssertEqual(l.status, .scrolls)
        XCTAssertFalse(l.buttonInBottomSlot)
    }

    func testPortraitPhoneWithNoStatus() {
        let l = layout(status: false)
        XCTAssertEqual(l.status, .none)
        XCTAssertFalse(l.buttonInBottomSlot)
        XCTAssertFalse(l.showsPreviewPane)
    }

    // MARK: iPhone landscape

    func testLandscapePhoneWithPhotosPutsTheStatusInASideColumn() {
        let l = layout(width: 874, short: true)
        XCTAssertEqual(l.status, .sideColumn)
        XCTAssertFalse(l.buttonInBottomSlot, "the button is at the column's bottom")
        XCTAssertFalse(l.showsPreviewPane)
        XCTAssertTrue(l.compactBars)
    }

    func testLargeLandscapePhoneIsRegularWidthAndStillShort() {
        let l = layout(width: 956, regular: true, short: true)
        XCTAssertEqual(l.status, .sideColumn)
        XCTAssertTrue(l.compactBars)
    }

    func testLandscapePhoneAtAccessibilitySizesStillUsesTheColumn() {
        XCTAssertEqual(layout(width: 874, short: true, ax: true).status, .sideColumn)
    }

    func testLandscapePhoneWithNoPhotosScrollsTheStatusAndKeepsALowButton() {
        let l = layout(width: 874, short: true, photos: false)
        XCTAssertEqual(l.status, .scrolls, "never pinned above: the screen is too short")
        XCTAssertTrue(l.buttonInBottomSlot)
        XCTAssertTrue(l.compactBars)
    }

    func testLandscapePhoneBrowsingNeverShowsThePreviewPane() {
        // 874 points is "wide", but the pane's fixed details list would leave the photo no room.
        let l = layout(width: 874, short: true, status: false)
        XCTAssertEqual(l.status, .none)
        XCTAssertFalse(l.showsPreviewPane)
        XCTAssertTrue(l.compactBars)
    }

    // MARK: iPad (unchanged)

    func testIPadWithStatusAndPhotosUsesTheInspector() {
        let l = layout(width: 1180, regular: true)
        XCTAssertEqual(l.status, .sideColumn)
        XCTAssertFalse(l.compactBars)
        XCTAssertFalse(l.showsPreviewPane)
    }

    func testIPadBrowsingShowsThePreviewPaneWhenWide() {
        XCTAssertTrue(layout(width: 1180, regular: true, status: false).showsPreviewPane)
        XCTAssertFalse(layout(width: 600, regular: true, status: false).showsPreviewPane)
        XCTAssertFalse(layout(width: 1180, regular: true, status: false, photos: false).showsPreviewPane)
    }

    func testIPadWithStatusAndNoPhotosPinsIt() {
        XCTAssertEqual(layout(width: 1180, regular: true, photos: false).status, .pinnedTop)
    }

    // MARK: Column width

    func testSideColumnWidthOnALandscapePhoneLeavesTheGridMoreThanHalf() {
        let width = ImportScreenLayout.sideColumnWidth(screenWidth: 874, short: true)
        XCTAssertGreaterThanOrEqual(width, 300)
        XCTAssertLessThan(width, 874 / 2)
        XCTAssertEqual(ImportScreenLayout.sideColumnWidth(screenWidth: 600, short: true), 300)
        XCTAssertEqual(ImportScreenLayout.sideColumnWidth(screenWidth: 1400, short: true), 400)
    }

    func testSideColumnWidthOnIPadIsUnchanged() {
        XCTAssertEqual(ImportScreenLayout.sideColumnWidth(screenWidth: 1180, short: false), min(460, max(320, 1180 * 0.45)))
        XCTAssertEqual(ImportScreenLayout.sideColumnWidth(screenWidth: 600, short: false), 320)
    }
}
