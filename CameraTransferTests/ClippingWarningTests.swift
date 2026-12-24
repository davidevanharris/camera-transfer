import XCTest
import CoreGraphics
@testable import CameraTransfer

final class ClippingWarningTests: XCTestCase {
    /// Tightly packed RGBA8 pixels filled with one grey level.
    private func buffer(width: Int, height: Int, grey: UInt8) -> [UInt8] {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = grey; pixels[i * 4 + 1] = grey; pixels[i * 4 + 2] = grey
        }
        return pixels
    }

    private func set(_ pixels: inout [UInt8], width: Int, x: Int, y: Int, rgb: (UInt8, UInt8, UInt8)) {
        let i = (y * width + x) * 4
        pixels[i] = rgb.0; pixels[i + 1] = rgb.1; pixels[i + 2] = rgb.2
    }

    /// Fills a rectangle of cells (in pixels) with a colour.
    private func fill(_ pixels: inout [UInt8], width: Int, xs: Range<Int>, ys: Range<Int>, rgb: (UInt8, UInt8, UInt8)) {
        for y in ys { for x in xs { set(&pixels, width: width, x: x, y: y, rgb: rgb) } }
    }

    // MARK: Mask

    func testMidGreyIsClear() {
        let mask = ClippingWarning.mask(rgba: buffer(width: 8, height: 6, grey: 128), width: 8, height: 6)
        XCTAssertEqual(mask.width, 8)
        XCTAssertEqual(mask.height, 6)
        XCTAssertTrue(mask.isClear)
        XCTAssertEqual(mask.highlightShare, 0)
        XCTAssertEqual(mask.shadowShare, 0)
    }

    func testThresholdsMarkHighlightsAndShadows() {
        var pixels = buffer(width: 4, height: 1, grey: 128)
        set(&pixels, width: 4, x: 0, y: 0, rgb: (250, 250, 250))  // at the highlight threshold
        set(&pixels, width: 4, x: 1, y: 0, rgb: (249, 249, 249))  // just below it
        set(&pixels, width: 4, x: 2, y: 0, rgb: (4, 4, 4))        // at the shadow threshold
        set(&pixels, width: 4, x: 3, y: 0, rgb: (5, 5, 5))        // just above it
        let mask = ClippingWarning.mask(rgba: pixels, width: 4, height: 1)
        XCTAssertEqual(mask.cells, [ClippingWarning.Mask.highlight, ClippingWarning.Mask.clear,
                                    ClippingWarning.Mask.shadow, ClippingWarning.Mask.clear])
        XCTAssertEqual(mask.highlightShare, 0.25, accuracy: 1e-9)
        XCTAssertEqual(mask.shadowShare, 0.25, accuracy: 1e-9)
    }

    func testOneClippedChannelCountsAsHighlightLikeTheEditor() {
        var pixels = buffer(width: 2, height: 1, grey: 128)
        set(&pixels, width: 2, x: 0, y: 0, rgb: (255, 60, 30))   // saturated red: red channel clipped
        set(&pixels, width: 2, x: 1, y: 0, rgb: (0, 0, 90))      // dark blue: not blocked, blue has detail
        let mask = ClippingWarning.mask(rgba: pixels, width: 2, height: 1)
        XCTAssertEqual(mask.cells, [ClippingWarning.Mask.highlight, ClippingWarning.Mask.clear])
    }

    func testCustomThresholds() {
        let pixels = buffer(width: 2, height: 2, grey: 240)
        let strict = ClippingWarning.mask(rgba: pixels, width: 2, height: 2)
        XCTAssertTrue(strict.isClear)
        let loose = ClippingWarning.mask(rgba: pixels, width: 2, height: 2,
                                         thresholds: .init(highlight: 235, shadow: 4))
        XCTAssertEqual(loose.highlightCount, 4)
    }

    func testRowPaddingIsSkipped() {
        // 2 x 2 pixels with 4 bytes of padding per row; the padding is white and must not count.
        let bytesPerRow = 12
        var bytes = [UInt8](repeating: 255, count: bytesPerRow * 2)
        for y in 0..<2 { for x in 0..<2 { for c in 0..<3 { bytes[y * bytesPerRow + x * 4 + c] = 100 } } }
        let mask = bytes.withUnsafeBytes {
            ClippingWarning.mask(rgba: $0, width: 2, height: 2, bytesPerRow: bytesPerRow)
        }
        XCTAssertTrue(mask.isClear)
    }

    func testBadSizesGiveAnEmptyMask() {
        XCTAssertEqual(ClippingWarning.mask(rgba: [], width: 0, height: 0), .empty)
        XCTAssertEqual(ClippingWarning.mask(rgba: [1, 2, 3], width: 4, height: 4), .empty)
    }

    // MARK: Overlap

    func testOverlapCountsOnlyCellsInsideTheBox() {
        // 10 x 10, right half clipped white.
        var pixels = buffer(width: 10, height: 10, grey: 100)
        fill(&pixels, width: 10, xs: 5..<10, ys: 0..<10, rgb: (255, 255, 255))
        let mask = ClippingWarning.mask(rgba: pixels, width: 10, height: 10)

        let right = ClippingWarning.overlap(mask, box: NormRect(x: 0.5, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(right.cellsInBox, 50)
        XCTAssertEqual(right.clippedInBox, 50)
        XCTAssertEqual(right.fraction, 1, accuracy: 1e-9)

        let left = ClippingWarning.overlap(mask, box: NormRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(left.cellsInBox, 50)
        XCTAssertEqual(left.clippedInBox, 0)

        let middle = ClippingWarning.overlap(mask, box: NormRect(x: 0.3, y: 0.2, width: 0.4, height: 0.5))
        XCTAssertEqual(middle.cellsInBox, 4 * 5)
        XCTAssertEqual(middle.clippedInBox, 2 * 5)
        XCTAssertEqual(middle.fraction, 0.5, accuracy: 1e-9)
    }

    func testOverlapUsesTopLeftOrigin() {
        // Top row clipped: a box at the top sees it, one at the bottom does not.
        var pixels = buffer(width: 4, height: 4, grey: 100)
        fill(&pixels, width: 4, xs: 0..<4, ys: 0..<1, rgb: (255, 255, 255))
        let mask = ClippingWarning.mask(rgba: pixels, width: 4, height: 4)
        XCTAssertEqual(ClippingWarning.overlap(mask, box: NormRect(x: 0, y: 0, width: 1, height: 0.25)).clippedInBox, 4)
        XCTAssertEqual(ClippingWarning.overlap(mask, box: NormRect(x: 0, y: 0.75, width: 1, height: 0.25)).clippedInBox, 0)
    }

    func testShadowsDoNotCountAsClippedHighlights() {
        let mask = ClippingWarning.mask(rgba: buffer(width: 4, height: 4, grey: 0), width: 4, height: 4)
        let overlap = ClippingWarning.overlap(mask, box: NormRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(overlap.cellsInBox, 16)
        XCTAssertEqual(overlap.clippedInBox, 0)
    }

    func testBoxOutsideOrDegenerateIsClampedSafely() {
        let mask = ClippingWarning.mask(rgba: buffer(width: 4, height: 4, grey: 255), width: 4, height: 4)
        let outside = ClippingWarning.overlap(mask, box: NormRect(x: 1.2, y: 1.2, width: 0.5, height: 0.5))
        XCTAssertEqual(outside.cellsInBox, 0)
        XCTAssertEqual(outside.fraction, 0)
        let zero = ClippingWarning.overlap(mask, box: NormRect(x: 0.5, y: 0.5, width: 0, height: 0))
        XCTAssertEqual(zero.cellsInBox, 0)
        let notFinite = ClippingWarning.overlap(mask, box: NormRect(x: .nan, y: 0, width: 1, height: 1))
        XCTAssertEqual(notFinite.cellsInBox, 0)
        let overhanging = ClippingWarning.overlap(mask, box: NormRect(x: -0.5, y: -0.5, width: 2, height: 2))
        XCTAssertEqual(overhanging.cellsInBox, 16)
        // Smaller than a cell: still covers the cell under it.
        let tiny = ClippingWarning.overlap(mask, box: NormRect(x: 0.6, y: 0.6, width: 0.01, height: 0.01))
        XCTAssertEqual(tiny.cellsInBox, 1)
        XCTAssertEqual(tiny.clippedInBox, 1)
        XCTAssertEqual(ClippingWarning.overlap(.empty, box: NormRect(x: 0, y: 0, width: 1, height: 1)).cellsInBox, 0)
    }

    // MARK: Badge rule

    func testBadgeNeedsShareAndCount() {
        typealias O = ClippingWarning.BoxOverlap
        XCTAssertFalse(ClippingWarning.showsSubjectBadge(O(cellsInBox: 0, clippedInBox: 0)))
        // Plenty of cells, but under 3 % of the box.
        XCTAssertFalse(ClippingWarning.showsSubjectBadge(O(cellsInBox: 10_000, clippedInBox: 290)))
        XCTAssertTrue(ClippingWarning.showsSubjectBadge(O(cellsInBox: 10_000, clippedInBox: 300)))
        // A tiny box: half of it white, but only a few cells.
        XCTAssertFalse(ClippingWarning.showsSubjectBadge(O(cellsInBox: 10, clippedInBox: 5)))
        XCTAssertTrue(ClippingWarning.showsSubjectBadge(O(cellsInBox: 20, clippedInBox: 8)))
    }

    func testSubjectBoxOnlyWhenASubjectWasFound() {
        XCTAssertNil(ClippingWarning.subjectBox(from: nil))
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .centre
        XCTAssertNil(ClippingWarning.subjectBox(from: analysis))
        analysis.subjectMethod = .saliency
        analysis.subjectBox = NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
        XCTAssertEqual(ClippingWarning.subjectBox(from: analysis), NormRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        analysis.subjectBox = NormRect(x: 0.1, y: 0.2, width: 0, height: 0.4)
        XCTAssertNil(ClippingWarning.subjectBox(from: analysis))
    }

    // MARK: Image

    func testOverlayImageMatchesMaskAndIsNilWhenClear() {
        XCTAssertNil(ClippingWarning.overlayImage(ClippingWarning.mask(rgba: buffer(width: 3, height: 2, grey: 128), width: 3, height: 2)))
        var pixels = buffer(width: 3, height: 2, grey: 128)
        set(&pixels, width: 3, x: 0, y: 0, rgb: (255, 255, 255))
        let overlay = ClippingWarning.overlayImage(ClippingWarning.mask(rgba: pixels, width: 3, height: 2))
        XCTAssertEqual(overlay?.width, 3)
        XCTAssertEqual(overlay?.height, 2)
    }

    func testWorkingSizeDownsamplesButNeverUpscales() {
        XCTAssertEqual(ClippingWarning.workingSize(width: 6000, height: 4000, maxLongEdge: 600).map { [$0.width, $0.height] }, [600, 400])
        XCTAssertEqual(ClippingWarning.workingSize(width: 3000, height: 4000, maxLongEdge: 400).map { [$0.width, $0.height] }, [300, 400])
        XCTAssertEqual(ClippingWarning.workingSize(width: 200, height: 100, maxLongEdge: 640).map { [$0.width, $0.height] }, [200, 100])
        XCTAssertNil(ClippingWarning.workingSize(width: 0, height: 100))
    }

    /// A synthetic image: grey with a white square where the subject is.
    private func image(width: Int, height: Int, white: CGRect) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(colorSpace: space, components: [0.5, 0.5, 0.5, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(colorSpace: space, components: [1, 1, 1, 1])!)
        // Core Graphics draws bottom-up: flip so `white` is in top-left image coordinates.
        context.fill(CGRect(x: white.minX, y: CGFloat(height) - white.maxY, width: white.width, height: white.height))
        return context.makeImage()
    }

    func testAnalyseFlagsAClippedSubjectOnly() throws {
        // 1200 x 800, white square in the top-left quarter.
        let source = try XCTUnwrap(image(width: 1200, height: 800, white: CGRect(x: 0, y: 0, width: 600, height: 400)))
        let onSubject = try XCTUnwrap(ClippingWarning.analyse(source, subjectBox: NormRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3),
                                                               maxLongEdge: 120))
        XCTAssertEqual(onSubject.mask.width, 120)
        XCTAssertEqual(onSubject.mask.height, 80)
        XCTAssertEqual(onSubject.mask.highlightShare, 0.25, accuracy: 0.03)
        XCTAssertNotNil(onSubject.overlay)
        XCTAssertTrue(onSubject.subjectClipped)

        let elsewhere = try XCTUnwrap(ClippingWarning.analyse(source, subjectBox: NormRect(x: 0.6, y: 0.6, width: 0.3, height: 0.3),
                                                               maxLongEdge: 120))
        XCTAssertFalse(elsewhere.subjectClipped)
        let noSubject = try XCTUnwrap(ClippingWarning.analyse(source, subjectBox: nil, maxLongEdge: 120))
        XCTAssertFalse(noSubject.subjectClipped)
    }

    func testAnalyseOfAWellExposedImageHasNoOverlay() throws {
        let source = try XCTUnwrap(image(width: 300, height: 200, white: .zero))
        let result = try XCTUnwrap(ClippingWarning.analyse(source, subjectBox: NormRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)))
        XCTAssertTrue(result.mask.isClear)
        XCTAssertNil(result.overlay)
        XCTAssertFalse(result.subjectClipped)
    }
}
