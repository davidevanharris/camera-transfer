import XCTest
import CoreGraphics
@testable import CameraTransfer

private typealias Synthetic = CullCrashFuzzTests.Synthetic

/// Every buffer the analysis of a frame allocates has its size checked first (crash reports of 2026-12-24:
/// allocation failures in `SubjectMask.weights` and `LumaRenderer.render`, and inside Vision's horizon detector).
final class AnalysisAllocationTests: XCTestCase {

    // MARK: Sizes

    func testBudgetRefusesSizesThatAreNotPositiveOverflowOrAreTooLarge() {
        XCTAssertEqual(AnalysisBudget.pixelCount(width: 2048, height: 1536), 2048 * 1536)
        XCTAssertEqual(AnalysisBudget.pixelCount(width: 4096, height: 4096), 4096 * 4096)
        XCTAssertNil(AnalysisBudget.pixelCount(width: 4097, height: 4096))
        XCTAssertNil(AnalysisBudget.pixelCount(width: 0, height: 10))
        XCTAssertNil(AnalysisBudget.pixelCount(width: -3, height: -4))
        XCTAssertNil(AnalysisBudget.pixelCount(width: Int.max, height: 2))
        XCTAssertNil(AnalysisBudget.pixelCount(width: 1 << 32, height: 1 << 32))
        XCTAssertNil(AnalysisBudget.dimension(.nan))
        XCTAssertNil(AnalysisBudget.dimension(.infinity))
        XCTAssertNil(AnalysisBudget.dimension(0.5))
        XCTAssertEqual(AnalysisBudget.dimension(12.7), 12)
    }

    /// Before: a negative size stopped the app ("count < 0"), a size whose product overflows stopped it on the
    /// multiplication, two negative sides gave a map of the wrong size, and a huge one asked for gigabytes.
    func testWeightsRefuseBadSizesWithoutAllocating() {
        let mask = SubjectMask.centreWeighted()
        let bad: [(Int, Int)] = [(0, 0), (0, 64), (64, 0), (-1, 64), (64, -1), (-3, -4), (Int.max, 2), (2, Int.min),
                                 (1 << 32, 1 << 32), (100_000, 100_000), (4097, 4096)]
        for (width, height) in bad {
            XCTAssertTrue(mask.weights(width: width, height: height).isEmpty, "\(width) × \(height)")
            XCTAssertTrue(mask.weights(width: width, height: height, inverted: true).isEmpty, "\(width) × \(height)")
        }
        // Sizes that occur: tiny, extreme aspect ratios, the working size; a mask of another size than the image.
        let instance = SubjectMask(width: 37, height: 211, values: (0..<(37 * 211)).map { Float($0 % 2) })
        for (width, height) in [(1, 1), (8, 8), (2048, 8), (8, 2048), (2048, 1536), (1536, 2048)] {
            for candidate in [mask, instance, SubjectMask.box(NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2))] {
                let weights = candidate.weights(width: width, height: height, region: NormRect(x: -0.5, y: 2, width: 0.01, height: 9))
                XCTAssertEqual(weights.count, width * height)
                XCTAssertTrue(weights.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
            }
        }
        // A mask whose values are fewer than its size says reads as empty, never out of bounds.
        let short = SubjectMask(width: 64, height: 64, values: [1, 1, 1])
        XCTAssertEqual(short.weights(width: 16, height: 16), [Float](repeating: 0, count: 256))
    }

    func testMaskResolutionIsBounded() {
        XCTAssertEqual(SubjectMask.box(.centre, resolution: 0).values.count, 1)
        XCTAssertEqual(SubjectMask.box(.centre, resolution: -5).values.count, 1)
        XCTAssertEqual(SubjectMask.centreWeighted(resolution: 1 << 40).values.count, 1024 * 1024)
        XCTAssertEqual(SubjectMask.centreWeighted().values.count, 64 * 64, "the default is unchanged")
    }

    /// The renderer on every shape of region and image that can occur: the grey copy it allocates is never larger
    /// than the long edge asked for allows, nor than the budget, and odd regions render nothing.
    func testRendererAllocationsStayWithinTheLongEdgeAndTheBudget() {
        let images: [CGImage] = [(16, 16), (2048, 16), (16, 2048), (3000, 2000), (2000, 3000)].compactMap {
            Synthetic.image(width: $0.0, height: $0.1, seed: UInt64($0.0 + $0.1))
        }
        XCTAssertEqual(images.count, 5)
        let regions: [NormRect] = [
            NormRect(x: 0, y: 0, width: 1, height: 1), NormRect(x: 0.4, y: 0.4, width: 0.001, height: 0.001),
            NormRect(x: -1, y: -1, width: 3, height: 3), NormRect(x: 2, y: 2, width: 1, height: 1),
            NormRect(x: 0.9, y: 0.1, width: -0.5, height: 0.5), NormRect(x: 0, y: 0, width: 0, height: 0),
            NormRect(x: .nan, y: 0, width: 1, height: 1), NormRect(x: 0, y: 0, width: .infinity, height: 1),
            NormRect(x: 0, y: 0, width: 1e300, height: 1e300), NormRect(x: -1e300, y: -1e300, width: 1e300, height: 1e300),
            NormRect(x: 0, y: 0, width: .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        ]
        for image in images {
            for region in regions {
                for maxLongEdge in [Int.min, -1, 0, 7, 8, 256, 1024, 2048, Int.max] {
                    guard let luma = LumaRenderer.render(image, region: region, maxLongEdge: maxLongEdge) else { continue }
                    XCTAssertEqual(luma.pixels.count, luma.width * luma.height)
                    XCTAssertLessThanOrEqual(max(luma.width, luma.height), max(maxLongEdge, 8))
                    XCTAssertLessThanOrEqual(luma.width, max(8, image.width))
                    XCTAssertLessThanOrEqual(luma.height, max(8, image.height))
                    XCTAssertLessThanOrEqual(luma.pixels.count, AnalysisBudget.maxPixels)
                }
            }
        }
    }

    /// A grey copy over the budget is refused (nil: not measured) instead of being allocated.
    func testRendererRefusesACopyOverTheBudget() throws {
        let image = try XCTUnwrap(Synthetic.image(width: 4200, height: 4200, format: .gray8, seed: 1))
        XCTAssertNil(LumaRenderer.render(image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 8192))
        let reduced = try XCTUnwrap(LumaRenderer.render(image, region: NormRect(x: 0, y: 0, width: 1, height: 1), maxLongEdge: 2048))
        XCTAssertEqual(max(reduced.width, reduced.height), 2048)
    }

    // MARK: The image handed to the analyser

    /// An oversized decode (a source that ignored the size asked for) is analysed at the working size, so neither
    /// Vision nor the grey copies get the full-resolution image. Before: analysed at 6000 px.
    func testOversizedImageIsAnalysedAtTheWorkingSize() throws {
        let config = CullConfig()
        let big = try XCTUnwrap(Synthetic.image(width: 6000, height: 4000, seed: 9))
        let analysis = try VisionFrameAnalyzer(detectFaces: false, runModels: false).analyze(CullLoadedImage(image: big), config: config)
        XCTAssertLessThanOrEqual(analysis.workingLongEdge, config.workingSize)
        // What sources hand over (up to the working size, a little over after rounding) is analysed as it is.
        let normal = try XCTUnwrap(Synthetic.image(width: 2048, height: 1365, seed: 9))
        XCTAssertTrue(VisionFrameAnalyzer.workingImage(normal, workingSize: 2048) === normal)
        let rounded = try XCTUnwrap(Synthetic.image(width: 2050, height: 1366, seed: 9))
        XCTAssertTrue(VisionFrameAnalyzer.workingImage(rounded, workingSize: 2048) === rounded)
        let reduced = try XCTUnwrap(VisionFrameAnalyzer.workingImage(big, workingSize: 2048))
        XCTAssertEqual(max(reduced.width, reduced.height), 2048)
    }

    // MARK: Vision's horizon detector (mitigation: its own allocations are Apple's)

    func testHorizonInputIsSmallAndValid() throws {
        for (width, height) in [(2048, 1536), (1536, 2048), (2048, 120), (1024, 768), (300, 200)] {
            let image = try XCTUnwrap(Synthetic.image(width: width, height: height, seed: 2))
            let small = try XCTUnwrap(VisionFrameAnalyzer.horizonInput(image, maxLongEdge: 1024), "\(width) × \(height)")
            XCTAssertLessThanOrEqual(max(small.width, small.height), 1024)
            XCTAssertGreaterThanOrEqual(min(small.width, small.height), 16)
        }
        // A sliver that would reduce to under 16 px, or an odd size limit: the detector does not run.
        let sliver = try XCTUnwrap(Synthetic.image(width: 2048, height: 16, seed: 2))
        XCTAssertNil(VisionFrameAnalyzer.horizonInput(sliver, maxLongEdge: 1024))
        XCTAssertNil(VisionFrameAnalyzer.horizonInput(sliver, maxLongEdge: 0))
    }

    func testHorizonIsNotRunWhileMemoryIsShort() {
        XCTAssertTrue(VisionFrameAnalyzer.horizonAllowed(availableMB: nil, secondsSinceWarning: nil))
        XCTAssertTrue(VisionFrameAnalyzer.horizonAllowed(availableMB: 3000, secondsSinceWarning: 120))
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: 200, secondsSinceWarning: nil))
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: .nan, secondsSinceWarning: nil))
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: 3000, secondsSinceWarning: 2))
        XCTAssertFalse(VisionFrameAnalyzer.horizonAllowed(availableMB: 3000, secondsSinceWarning: -5), "a warning dated ahead counts as recent")
    }
}
