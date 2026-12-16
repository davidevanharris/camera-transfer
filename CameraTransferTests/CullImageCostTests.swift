import XCTest
@testable import CameraTransfer

final class CullImageCostTests: XCTestCase {
    func testAFullReviewImageCostsAboutSeventyFiveMegabytes() {
        let cost = CullImageCost.bytes(pixelWidth: 5000, pixelHeight: 3750)
        XCTAssertEqual(cost, 75_000_000)
        XCTAssertGreaterThanOrEqual(CullImageCost.largeLimit, 4 * cost, "four compare panes fit")
        XCTAssertLessThan(CullImageCost.largeLimit, 5 * cost, "a fifth full image is evicted")
    }

    func testCostsAreNeverNegative() {
        XCTAssertEqual(CullImageCost.bytes(pixelWidth: -1, pixelHeight: 100), 0)
    }

    func testTheCachesTogetherStayUnderSixHundredMegabytes() {
        XCTAssertLessThanOrEqual(CullImageCost.largeLimit + CullImageCost.peakingLimit + CullImageCost.thumbnailLimit, 600 * 1024 * 1024)
    }
}
