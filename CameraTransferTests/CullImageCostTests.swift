import XCTest
@testable import CameraTransfer

final class CullImageCostTests: XCTestCase {
    func testAFullReviewImageCostsAboutSeventyFiveMegabytes() {
        let cost = CullImageCost.bytes(pixelWidth: 5000, pixelHeight: 3750)
        XCTAssertEqual(cost, 75_000_000)
        XCTAssertGreaterThanOrEqual(CullImageCost.largeLimit, 3 * cost, "two compare panes and one being loaded fit")
        XCTAssertLessThan(CullImageCost.largeLimit, 4 * cost, "a fourth full image is evicted")
        XCTAssertEqual(CullImageCost.largeCount, 3)
    }

    func testCostsAreNeverNegative() {
        XCTAssertEqual(CullImageCost.bytes(pixelWidth: -1, pixelHeight: 100), 0)
    }

    func testTheCachesTogetherStayUnderSixHundredMegabytes() {
        XCTAssertLessThanOrEqual(CullImageCost.largeLimit + CullImageCost.reducedLimit + CullImageCost.peakingLimit + CullImageCost.thumbnailLimit, 600 * 1024 * 1024)
    }
}
