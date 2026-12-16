import XCTest
import CoreGraphics
@testable import CameraTransfer

final class CullImageSizingTests: XCTestCase {
    func testOnlyTheCurrentFrameIsFullSize() {
        XCTAssertEqual(CullImageSizing.longEdge(for: .current), 5000)
        XCTAssertEqual(CullImageSizing.longEdge(for: .neighbour), 2048)
        XCTAssertEqual(CullImageSizing.longEdge(for: .afterDecision), 2048)
        XCTAssertEqual(CullImageSizing.longEdge(for: .thumbnail), 320)
        XCTAssertTrue(CullImageSizing.isFullSize(.current))
        XCTAssertFalse(CullImageSizing.isFullSize(.neighbour))
        XCTAssertFalse(CullImageSizing.isFullSize(.afterDecision))
    }

    func testSizesDoNotDependOnZoomAndNeverUpscale() {
        for role in [CullImageRole.current, .neighbour, .afterDecision, .thumbnail] {
            XCTAssertEqual(CullImageSizing.longEdge(for: role, zoomed: true), CullImageSizing.longEdge(for: role, zoomed: false))
        }
        XCTAssertEqual(CullImageSizing.longEdge(for: .current, available: 4000), 4000)
        XCTAssertEqual(CullImageSizing.longEdge(for: .neighbour, available: 1200), 1200)
        XCTAssertEqual(CullImageSizing.longEdge(for: .neighbour, available: 0), 1)
    }

    func testAtMostThreeFullImagesAreBudgeted() {
        XCTAssertEqual(CullImageSizing.fullImageBudget(comparing: false), 2)
        XCTAssertEqual(CullImageSizing.fullImageBudget(comparing: true), 3)
        let full = CullImageCost.bytes(pixelWidth: 5000, pixelHeight: 3750)
        XCTAssertGreaterThanOrEqual(CullImageCost.largeLimit, 3 * full)
        XCTAssertLessThan(CullImageCost.largeLimit, 4 * full)
        XCTAssertEqual(CullImageCost.largeCount, 3)
    }

    func testAReducedNeighbourCostsAFractionOfAFullImage() {
        let size = CullImageSizing.reducedSize(width: 5000, height: 3750, maxLongEdge: CullImageSizing.neighbourLongEdge)
        XCTAssertEqual(size.width, 2048)
        XCTAssertEqual(size.height, 1536)
        let reduced = CullImageSizing.bytes(width: size.width, height: size.height)
        XCTAssertLessThan(reduced * 5, CullImageSizing.bytes(width: 5000, height: 3750))
        // Three neighbours (previous, next, after a decision) fit the reduced limit with room to spare.
        XCTAssertLessThanOrEqual(3 * reduced, CullImageCost.reducedLimit)
    }

    func testReducedSizeKeepsTheAspectAndNeverUpscales() {
        let portrait = CullImageSizing.reducedSize(width: 3000, height: 5000, maxLongEdge: 2048)
        XCTAssertEqual(portrait.height, 2048)
        XCTAssertEqual(portrait.width, 1229)
        let small = CullImageSizing.reducedSize(width: 320, height: 240, maxLongEdge: 2048)
        XCTAssertEqual(small.width, 320)
        XCTAssertEqual(small.height, 240)
        XCTAssertEqual(CullImageSizing.reducedSize(width: 0, height: 0, maxLongEdge: 2048).width, 0)
        XCTAssertEqual(CullImageSizing.reducedSize(width: 10_000, height: 1, maxLongEdge: 2048).height, 1)
    }

    func testPeakingFollowsTheViewportAtFitAndIsFullMaskWhenZoomed() {
        // A phone's image area (about 1,200 px) is raised to the floor so the peaking looks as it did.
        XCTAssertEqual(CullImageSizing.peakingEdge(zoomed: false, viewportLongEdgePixels: 1200), 1536)
        XCTAssertEqual(CullImageSizing.peakingEdge(zoomed: false, viewportLongEdgePixels: 1800), 1800)
        XCTAssertEqual(CullImageSizing.peakingEdge(zoomed: false, viewportLongEdgePixels: 2732), 2048)
        XCTAssertEqual(CullImageSizing.peakingEdge(zoomed: true, viewportLongEdgePixels: 1200), 2048)
        XCTAssertEqual(CullImageSizing.peakingEdge(zoomed: true, viewportLongEdgePixels: 0), FocusPeaking.overlaySize)
    }

    // MARK: Bitmaps

    private func gradient(width: Int, height: Int) throws -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // Left half red, right half blue.
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> (UInt8, UInt8, UInt8) {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (bytes[0], bytes[1], bytes[2])
    }

    func testDownsampleProducesTheReducedSizeAndKeepsTheContent() throws {
        let source = try gradient(width: 4000, height: 3000)
        let reduced = try XCTUnwrap(CullImageResize.downsample(source, maxLongEdge: 2000))
        XCTAssertEqual(reduced.width, 2000)
        XCTAssertEqual(reduced.height, 1500)
        let left = try pixel(reduced, x: 100, y: 700)
        let right = try pixel(reduced, x: 1900, y: 700)
        XCTAssertGreaterThan(left.0, 240)
        XCTAssertLessThan(left.2, 15)
        XCTAssertGreaterThan(right.2, 240)
        XCTAssertLessThan(right.0, 15)
    }

    func testDownsampleLeavesASmallImageAlone() throws {
        let source = try gradient(width: 800, height: 600)
        let same = try XCTUnwrap(CullImageResize.downsample(source, maxLongEdge: 2048))
        XCTAssertTrue(same === source)
    }

    func testCopyCropIsItsOwnBitmapOfTheRequestedPart() throws {
        let source = try gradient(width: 1000, height: 800)
        let crop = try XCTUnwrap(CullImageResize.copyCrop(source, rect: CGRect(x: 600, y: 100, width: 200, height: 120)))
        XCTAssertEqual(crop.width, 200)
        XCTAssertEqual(crop.height, 120)
        let colour = try pixel(crop, x: 50, y: 50)
        XCTAssertGreaterThan(colour.2, 240, "the right half of the photo is blue")
        let straddling = try XCTUnwrap(CullImageResize.copyCrop(source, rect: CGRect(x: 450, y: 0, width: 100, height: 50)))
        let redSide = try pixel(straddling, x: 10, y: 10)
        let blueSide = try pixel(straddling, x: 90, y: 10)
        XCTAssertLessThan(redSide.2, 15, "left of the middle is red")
        XCTAssertGreaterThan(blueSide.2, 240)
    }

    func testCopyCropClipsToTheImageAndRejectsEmptyAreas() throws {
        let source = try gradient(width: 1000, height: 800)
        let clipped = try XCTUnwrap(CullImageResize.copyCrop(source, rect: CGRect(x: 950, y: 750, width: 200, height: 200)))
        XCTAssertEqual(clipped.width, 50)
        XCTAssertEqual(clipped.height, 50)
        XCTAssertNil(CullImageResize.copyCrop(source, rect: CGRect(x: 2000, y: 2000, width: 10, height: 10)))
    }
}
