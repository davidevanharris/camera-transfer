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
        XCTAssertGreaterThanOrEqual(photoOpen, 620 * CullReviewLayout.minimumPhotoShare)
    }

    func testLargestTextKeepsThePhotoAndScrollsTheText() {
        for height in [620.0, 760, 1080] {
            let photo = CullReviewLayout.photoHeight(columnWidth: 890, columnHeight: height, sizeIndex: 11, closeUpsExpanded: true)
            XCTAssertGreaterThanOrEqual(photo, height * CullReviewLayout.minimumPhotoShare - 0.5)
        }
        XCTAssertFalse(CullReviewLayout.compactBottom(columnWidth: 890, columnHeight: 620, sizeIndex: ax3), "stacked rows at accessibility sizes")
        XCTAssertGreaterThan(CullReviewLayout.detailsMaxHeight(columnHeight: 620, sizeIndex: ax3, closeUpsExpanded: false),
                             CullReviewLayout.detailsMaxHeight(columnHeight: 620, sizeIndex: large, closeUpsExpanded: false))
    }

    func testPhoneIsNotWorse() {
        // An iPhone review area (about 390 × 700): the photo keeps at least the old minimum share; nothing goes side by side.
        let photo = CullReviewLayout.photoHeight(columnWidth: 390, columnHeight: 700, sizeIndex: large, closeUpsExpanded: false)
        XCTAssertGreaterThanOrEqual(photo / 700, CullReviewLayout.minimumPhotoShare)
        XCTAssertFalse(CullReviewLayout.compactBottom(columnWidth: 390, columnHeight: 700, sizeIndex: large))
    }

    // MARK: Photo first: the carousel and the band

    private let fourThree = 4.0 / 3
    private let threeTwo = 1.5

    func testIPadLandscapeSidebarHiddenUsesTheBandAndShowsTheNeighbours() {
        // The owner's screen: an iPad in landscape with the burst list hidden, about 1000 x 690.
        for aspect in [fourThree, threeTwo] {
            let plan = CullReviewLayout.plan(columnWidth: 1000, columnHeight: 690, sizeIndex: large, aspect: aspect)
            XCTAssertEqual(plan.arrangement, .band)
            XCTAssertEqual(plan.filmstripThumb, 56)
            XCTAssertGreaterThanOrEqual(plan.carousel.photoHeight, 440, "aspect \(aspect)")
            XCTAssertGreaterThanOrEqual(plan.heightShare(columnHeight: 690), 0.64, "aspect \(aspect)")
            XCTAssertGreaterThanOrEqual(plan.areaShare(columnWidth: 1000, columnHeight: 690), 0.45, "aspect \(aspect)")
            XCTAssertTrue(plan.carousel.peeks)
            XCTAssertGreaterThanOrEqual(plan.carousel.previousVisible, CullReviewLayout.minimumPeek)
            XCTAssertGreaterThanOrEqual(plan.carousel.nextVisible, CullReviewLayout.minimumPeek)
            // The photo, the gaps and the neighbours fill the width exactly.
            XCTAssertEqual(plan.carousel.previousVisible + plan.carousel.nextVisible + 2 * CullReviewLayout.neighbourGap
                           + plan.carousel.photoWidth, 1000, accuracy: 0.5)
            XCTAssertEqual(plan.carousel.paneWidth, plan.carousel.photoWidth, accuracy: 0.01)
        }
    }

    func testIPadLandscapeWithTheListOpenKeepsTheBand() {
        // The burst list open: about 700 x 690. A 4:3 photo nearly fills the width, so nothing peeks (never a
        // sliver), and the photo is never made smaller to make room.
        let plan = CullReviewLayout.plan(columnWidth: 700, columnHeight: 690, sizeIndex: large, aspect: fourThree)
        XCTAssertEqual(plan.arrangement, .band)
        XCTAssertGreaterThanOrEqual(plan.heightShare(columnHeight: 690), 0.64)
        XCTAssertGreaterThanOrEqual(plan.areaShare(columnWidth: 700, columnHeight: 690), 0.6)
        XCTAssertFalse(plan.carousel.peeks)
        XCTAssertEqual(plan.carousel.paneWidth, 700)
        // 3:2 is width-bound there: the full width.
        let wide = CullReviewLayout.plan(columnWidth: 700, columnHeight: 690, sizeIndex: large, aspect: threeTwo)
        XCTAssertEqual(wide.carousel.photoWidth, 700, accuracy: 0.01)
    }

    func testIPadPortraitStacksWithThePhotoFirst() {
        let plan = CullReviewLayout.plan(columnWidth: 834, columnHeight: 1100, sizeIndex: large, aspect: fourThree)
        XCTAssertEqual(plan.arrangement, .stacked)
        XCTAssertGreaterThanOrEqual(plan.photoBoxHeight / 1100, 0.6)
        // A 4:3 photo is width-bound in a tall column: the full width, nothing peeks.
        XCTAssertEqual(plan.carousel.photoWidth, 834, accuracy: 0.01)
        XCTAssertFalse(plan.carousel.peeks)
    }

    func testPhonesStackAndNothingPeeksBesideALandscapePhoto() {
        let portrait = CullReviewLayout.plan(columnWidth: 393, columnHeight: 700, sizeIndex: large, aspect: threeTwo)
        XCTAssertEqual(portrait.arrangement, .stacked)
        XCTAssertGreaterThanOrEqual(portrait.photoBoxHeight / 700, CullReviewLayout.minimumPhotoShare)
        XCTAssertEqual(portrait.carousel.photoWidth, 393, accuracy: 0.01)
        XCTAssertFalse(portrait.carousel.peeks)
        // A phone on its side: short and narrower than 700, so stacked; the photo still keeps its share.
        let landscape = CullReviewLayout.plan(columnWidth: 650, columnHeight: 330, sizeIndex: large, aspect: threeTwo)
        XCTAssertEqual(landscape.arrangement, .stacked)
        XCTAssertGreaterThanOrEqual(landscape.photoBoxHeight / 330, CullReviewLayout.minimumPhotoShare - 0.001)
    }

    func testAccessibilitySizesStackAndThePhotoKeepsItsShare() {
        for size in [ax3, 11] {
            for (width, height) in [(1000.0, 690.0), (700, 690), (834, 1100), (393, 700)] {
                let plan = CullReviewLayout.plan(columnWidth: width, columnHeight: height, sizeIndex: size,
                                                 closeUpsExpanded: true, aspect: fourThree)
                XCTAssertEqual(plan.arrangement, .stacked, "\(width) x \(height) at \(size)")
                XCTAssertGreaterThanOrEqual(plan.photoBoxHeight / height, 0.45 - 0.001, "\(width) x \(height) at \(size)")
            }
        }
    }

    func testNeighboursAtTheEndsZoomAndCompare() {
        let first = CullReviewLayout.carousel(boxWidth: 1000, boxHeight: 470, aspect: fourThree, hasPrevious: false, hasNext: true)
        XCTAssertEqual(first.previousVisible, 0)
        XCTAssertGreaterThan(first.nextVisible, 0)
        XCTAssertTrue(first.peeks, "the photo stays where it is; that side is simply empty")
        let zoomed = CullReviewLayout.carousel(boxWidth: 1000, boxHeight: 470, aspect: fourThree, hasPrevious: true, hasNext: true,
                                               zoomed: true)
        XCTAssertFalse(zoomed.peeks)
        XCTAssertEqual(zoomed.paneWidth, 1000)
        let compare = CullReviewLayout.carousel(boxWidth: 1000, boxHeight: 470, aspect: fourThree, hasPrevious: true, hasNext: true,
                                                comparing: true)
        XCTAssertFalse(compare.peeks)
        let unknown = CullReviewLayout.carousel(boxWidth: 1000, boxHeight: 470, aspect: nil, hasPrevious: true, hasNext: true)
        XCTAssertFalse(unknown.peeks)
        XCTAssertEqual(unknown.paneWidth, 1000)
        // A portrait photo in a landscape box: wide neighbours either side, the photo at the box's full height.
        let tall = CullReviewLayout.carousel(boxWidth: 1000, boxHeight: 470, aspect: 2.0 / 3, hasPrevious: true, hasNext: true)
        XCTAssertEqual(tall.photoHeight, 470, accuracy: 0.01)
        XCTAssertGreaterThan(tall.previousVisible, 300)
    }
}
