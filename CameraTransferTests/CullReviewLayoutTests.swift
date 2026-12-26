import XCTest
@testable import CameraTransfer

/// Burst Review's split between the photo and the controls, and what the open Close-ups row shows.
final class CullReviewLayoutTests: XCTestCase {
    private let large = 3   // the default text size
    private let ax3 = 9

    func testIPadLandscapeWithSidebarGivesThePhotoMostOfTheColumn() {
        // About 890 × 620 pt: an 11-inch iPad in landscape with the burst list open, under the bar.
        let photo = CullReviewLayout.photoHeight(columnWidth: 890, columnHeight: 620, sizeIndex: large, closeUpsExpanded: false)
        XCTAssertGreaterThanOrEqual(photo / 620, 0.55)
        XCTAssertTrue(CullReviewLayout.compactBottom(columnWidth: 890, columnHeight: 620, sizeIndex: large))
    }

    func testPortraitAndHiddenSidebarGrow() {
        let landscape = CullReviewLayout.photoHeight(columnWidth: 890, columnHeight: 620, sizeIndex: large, closeUpsExpanded: false)
        let fullWidth = CullReviewLayout.photoHeight(columnWidth: 1194, columnHeight: 760, sizeIndex: large, closeUpsExpanded: false)
        let portrait = CullReviewLayout.photoHeight(columnWidth: 480, columnHeight: 1080, sizeIndex: large, closeUpsExpanded: false)
        XCTAssertGreaterThan(fullWidth, landscape)
        XCTAssertGreaterThan(portrait, fullWidth)
        XCTAssertGreaterThanOrEqual(portrait / 1080, 0.55)
    }

    func testOpenCloseUpsTakeTheirRowFromTheText() {
        let closed = CullReviewLayout.detailsMaxHeight(columnHeight: 620, sizeIndex: large, closeUpsExpanded: false)
        let open = CullReviewLayout.detailsMaxHeight(columnHeight: 620, sizeIndex: large, closeUpsExpanded: true)
        XCTAssertEqual(open - closed, CullReviewLayout.closeUpsStrip, accuracy: 0.5)
        let photoOpen = CullReviewLayout.photoHeight(columnWidth: 890, columnHeight: 620, sizeIndex: large, closeUpsExpanded: true)
        XCTAssertGreaterThanOrEqual(photoOpen, 620 * ControlLayout.minimumImageShare(sizeIndex: large))
    }

    func testLargestTextKeepsThePhotoAndScrollsTheText() {
        for height in [620.0, 760, 1080] {
            let photo = CullReviewLayout.photoHeight(columnWidth: 890, columnHeight: height, sizeIndex: 11, closeUpsExpanded: true)
            XCTAssertGreaterThanOrEqual(photo, height * ControlLayout.minimumImageShare(sizeIndex: 11) - 0.5)
        }
        XCTAssertFalse(CullReviewLayout.compactBottom(columnWidth: 890, columnHeight: 620, sizeIndex: ax3), "stacked rows at accessibility sizes")
        XCTAssertGreaterThan(CullReviewLayout.detailsMaxHeight(columnHeight: 620, sizeIndex: ax3, closeUpsExpanded: false),
                             CullReviewLayout.detailsMaxHeight(columnHeight: 620, sizeIndex: large, closeUpsExpanded: false))
    }

    func testPhoneIsNotWorse() {
        // An iPhone review area (about 390 × 700): the photo keeps at least the old minimum share; nothing goes side by side.
        let photo = CullReviewLayout.photoHeight(columnWidth: 390, columnHeight: 700, sizeIndex: large, closeUpsExpanded: false)
        XCTAssertGreaterThanOrEqual(photo / 700, ControlLayout.minimumImageShare(sizeIndex: large))
        XCTAssertFalse(CullReviewLayout.compactBottom(columnWidth: 390, columnHeight: 700, sizeIndex: large))
    }
}
