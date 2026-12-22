import XCTest
@testable import CameraTransfer

/// Audit 4: the Library Tools thumbnail cache is bounded by decoded bytes and empties on a memory warning.
@MainActor
final class LibraryToolsThumbnailCacheTests: XCTestCase {
    private func image(side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    func testCostIsDecodedBytes() throws {
        // The renderer may store a flat grey fill in fewer than 4 bytes a pixel: the cost is the
        // bytes the decoded bitmap really holds, whatever its pixel format.
        let picture = image(side: 100)
        let cg = try XCTUnwrap(picture.cgImage)
        let cost = LTThumbnailLoader.cost(of: picture)
        XCTAssertEqual(cost, cg.bytesPerRow * cg.height)
        XCTAssertGreaterThanOrEqual(cost, 100 * 100, "at least a byte a pixel")
        XCTAssertLessThan(cost, 100 * 100 * 4 * 2)
        XCTAssertEqual(LTThumbnailLoader.costLimit, 40_000_000)
    }

    func testMemoryWarningEmptiesTheCache() {
        let loader = LTThumbnailLoader()
        loader.store(image(side: 50), for: "a", side: 120)
        XCTAssertNotNil(loader.cachedImage("a", side: 120))
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNil(loader.cachedImage("a", side: 120))
    }
}
