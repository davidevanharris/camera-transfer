import XCTest
@testable import CameraTransfer

final class FocusMeasureTests: XCTestCase {
    typealias S = CullTestSupport

    func testSharpCheckerboardBeatsBlurredCopy() {
        let sharp = S.checkerboard()
        let blurred = S.boxBlur(sharp, radius: 2)
        let slightly = S.boxBlur(sharp, radius: 1)
        let a = FocusMeasure.measure(sharp).sharpness
        let b = FocusMeasure.measure(slightly).sharpness
        let c = FocusMeasure.measure(blurred).sharpness
        XCTAssertGreaterThan(a, b)
        XCTAssertGreaterThan(b, c)
        XCTAssertGreaterThan(a, 2 * c)
    }

    func testNoiseDoesNotBeatRealDetail() {
        let sharp = S.checkerboard()
        let blurredNoisy = S.addNoise(S.boxBlur(sharp, radius: 2), sigma: 0.1)
        let flatNoisy = S.addNoise(LumaImage(width: 128, height: 128, fill: 0.5), sigma: 0.1)
        let sharpValue = FocusMeasure.measure(sharp).sharpness
        XCTAssertGreaterThan(sharpValue, 2 * FocusMeasure.measure(blurredNoisy).sharpness)
        XCTAssertLessThan(FocusMeasure.measure(flatNoisy).sharpness, sharpValue * 0.02)
        // Noise on a sharp image keeps it sharp.
        let sharpNoisy = S.addNoise(sharp, sigma: 0.05)
        XCTAssertGreaterThan(FocusMeasure.measure(sharpNoisy).sharpness, 0.7 * sharpValue)
    }

    func testNaturalTextureOrderingWithNoise() {
        let sharp = S.discs()
        let soft = S.boxBlur(sharp, radius: 2)
        let softNoisy = S.addNoise(soft, sigma: 0.08, seed: 3)
        XCTAssertGreaterThan(FocusMeasure.measure(sharp).sharpness, FocusMeasure.measure(softNoisy).sharpness)
        XCTAssertGreaterThan(FocusMeasure.measure(sharp).sharpness, FocusMeasure.measure(soft).sharpness)
    }

    func testExposureNormalisation() {
        let sharp = S.checkerboard()
        let darker = S.scaled(sharp, by: 0.5)
        let ratio = FocusMeasure.measure(darker).sharpness / FocusMeasure.measure(sharp).sharpness
        XCTAssertEqual(ratio, 1, accuracy: 0.3)
    }

    func testSubjectMaskWeighting() {
        let sharp = S.checkerboard()
        let blurred = S.boxBlur(sharp, radius: 2)
        var half = sharp
        for y in 0..<half.height {
            for x in (half.width / 2)..<half.width {
                half[x, y] = blurred[x, y]
            }
        }
        let leftMask = SubjectMask.box(NormRect(x: 0, y: 0, width: 0.5, height: 1))
        let rightMask = SubjectMask.box(NormRect(x: 0.5, y: 0, width: 0.5, height: 1))
        let left = FocusMeasure.measure(half, weights: leftMask.weights(width: half.width, height: half.height))
        let right = FocusMeasure.measure(half, weights: rightMask.weights(width: half.width, height: half.height))
        XCTAssertGreaterThan(left.sharpness, 2 * right.sharpness)
        // Inverted weights pick the background.
        let inverted = FocusMeasure.measure(half, weights: leftMask.weights(width: half.width, height: half.height, inverted: true))
        XCTAssertEqual(inverted.sharpness, right.sharpness, accuracy: right.sharpness * 0.2)
    }

    func testMotionBlurRaisesAnisotropy() {
        let sharp = S.discs()
        let motion = S.boxBlur(sharp, radius: 4, horizontal: true, vertical: false)
        let a = FocusMeasure.measure(sharp).anisotropy
        let b = FocusMeasure.measure(motion).anisotropy
        XCTAssertGreaterThan(b, a + 0.1)
    }

    func testNoiseEstimateAndClipping() {
        let noisy = S.addNoise(LumaImage(width: 128, height: 128, fill: 0.5), sigma: 0.05)
        XCTAssertEqual(FocusMeasure.measure(noisy).noiseSigma, 0.05, accuracy: 0.01)
        // Immerkær's estimator ignores straight edges.
        XCTAssertLessThan(FocusMeasure.measure(S.checkerboard(square: 16)).noiseSigma, 0.02)

        var clipped = LumaImage(width: 100, height: 100, fill: 0.5)
        for index in 0..<3000 { clipped.pixels[index] = 1 }
        for index in 3000..<4000 { clipped.pixels[index] = 0 }
        let measures = FocusMeasure.measure(clipped)
        XCTAssertEqual(measures.clippedHighlights, 0.3, accuracy: 0.001)
        XCTAssertEqual(measures.clippedShadows, 0.1, accuracy: 0.001)
    }

    func testTinyOrEmptyRegions() {
        XCTAssertEqual(FocusMeasure.measure(LumaImage(width: 4, height: 4)).sharpness, 0)
        let image = S.checkerboard(size: 32)
        let zero = [Float](repeating: 0, count: 32 * 32)
        XCTAssertEqual(FocusMeasure.measure(image, weights: zero).sharpness, 0)
    }

    func testSubjectMaskGeometry() {
        let mask = SubjectMask.box(NormRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), resolution: 16)
        let box = mask.boundingBox!
        XCTAssertEqual(box.x, 0.25, accuracy: 0.07)
        XCTAssertEqual(box.y, 0.5, accuracy: 0.07)
        XCTAssertEqual(box.width, 0.5, accuracy: 0.07)
        XCTAssertEqual(mask.areaFraction, 0.125, accuracy: 0.03)
        XCTAssertFalse(box.touchesEdge())
        XCTAssertTrue(NormRect(x: 0, y: 0.3, width: 0.2, height: 0.2).touchesEdge())
        let padded = NormRect(x: 0.9, y: 0.1, width: 0.1, height: 0.1).padded(by: 0.5)
        XCTAssertEqual(padded.x + padded.width, 1, accuracy: 1e-9)
        XCTAssertEqual(SubjectMask.centreWeighted().value(atX: 0.5, y: 0.5), 1, accuracy: 0.01)
    }

    func testFeaturePrintDistance() {
        let a = FeaturePrintMath.quantize([1, 0, 0, 0])
        let b = FeaturePrintMath.quantize([2, 0, 0, 0])
        let c = FeaturePrintMath.quantize([0, 1, 0, 0])
        XCTAssertEqual(FeaturePrintMath.distance(a, b)!, 0, accuracy: 1e-6)
        XCTAssertEqual(FeaturePrintMath.distance(a, c)!, 2.0.squareRoot(), accuracy: 1e-3)
        XCTAssertNil(FeaturePrintMath.distance(a, Data([1, 2])))
    }
}
