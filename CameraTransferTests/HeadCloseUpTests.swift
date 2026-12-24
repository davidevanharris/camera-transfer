import XCTest
@testable import CameraTransfer

final class HeadCloseUpTests: XCTestCase {
    private let w = 6000.0, h = 4000.0

    private func assertInside(_ r: NormRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(r.x, -1e-9, file: file, line: line)
        XCTAssertGreaterThanOrEqual(r.y, -1e-9, file: file, line: line)
        XCTAssertLessThanOrEqual(r.x + r.width, 1 + 1e-9, file: file, line: line)
        XCTAssertLessThanOrEqual(r.y + r.height, 1 + 1e-9, file: file, line: line)
    }

    private func assertSquare(_ r: NormRect, width: Double, height: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r.width * width, r.height * height, accuracy: 0.5, file: file, line: line)
    }

    // MARK: Fallbacks

    func testEyeWinsAndIsSizedFromTheHead() {
        let head = NormRect(x: 0.4, y: 0.3, width: 0.1, height: 0.15)  // 600 x 600 px
        let crop = HeadCloseUp.crop(HeadCropInputs(eyePoint: NormPoint(x: 0.45, y: 0.35), headBox: head,
                                                   subjectBox: NormRect(x: 0.2, y: 0.2, width: 0.5, height: 0.6)), width: w, height: h)
        XCTAssertEqual(crop.source, .eye)
        XCTAssertEqual(crop.rect.width * w, 360, accuracy: 0.5)  // 0.6 x 600
        XCTAssertEqual(crop.rect.midX, 0.45, accuracy: 1e-6)
        XCTAssertEqual(crop.rect.midY, 0.35, accuracy: 1e-6)
        assertSquare(crop.rect, width: w, height: h)
    }

    func testEyeWithoutHeadUsesTheMeasuredRadius() {
        let subject = NormRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)  // long side 3000 px
        let crop = HeadCloseUp.crop(HeadCropInputs(eyePoint: NormPoint(x: 0.4, y: 0.4), eyeRadiusInSubject: 0.02,
                                                   subjectBox: subject), width: w, height: h)
        XCTAssertEqual(crop.source, .eye)
        XCTAssertEqual(crop.rect.width * w, 0.02 * 3000 * 8, accuracy: 0.5)
    }

    func testHeadWhenNoEye() {
        let head = NormRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1)  // 600 x 400 px
        let crop = HeadCloseUp.crop(HeadCropInputs(headBox: head, subjectBox: .centre), width: w, height: h)
        XCTAssertEqual(crop.source, .head)
        XCTAssertEqual(crop.rect.width * w, 600 * 1.5, accuracy: 0.5)
        XCTAssertEqual(crop.rect.midX, 0.55, accuracy: 1e-6)
        assertSquare(crop.rect, width: w, height: h)
    }

    func testSubjectWhenNoHead() {
        let crop = HeadCloseUp.crop(HeadCropInputs(subjectBox: NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.3)), width: w, height: h)
        XCTAssertEqual(crop.source, .subject)
        assertSquare(crop.rect, width: w, height: h)
        assertInside(crop.rect)
    }

    func testCentreWhenNothing() {
        let crop = HeadCloseUp.crop(HeadCropInputs(), width: w, height: h)
        XCTAssertEqual(crop.source, .centre)
        XCTAssertEqual(crop.rect.midX, 0.5, accuracy: 1e-6)
        XCTAssertEqual(crop.rect.midY, 0.5, accuracy: 1e-6)
        XCTAssertEqual(crop.rect.height * h, 1600, accuracy: 0.5)
    }

    func testPeopleUseOnlyTheFaceBox() {
        let inputs = HeadCropInputs(isPerson: true, eyePoint: NormPoint(x: 0.9, y: 0.9),
                                    headBox: NormRect(x: 0.8, y: 0.8, width: 0.1, height: 0.1),
                                    faceBox: NormRect(x: 0.3, y: 0.3, width: 0.1, height: 0.1))
        let crop = HeadCloseUp.crop(inputs, width: w, height: h)
        XCTAssertEqual(crop.source, .face)
        XCTAssertEqual(crop.rect.midX, 0.35, accuracy: 1e-6)
        // A person without a face: the subject, never the eye or head guesses.
        var noFace = inputs
        noFace.faceBox = nil
        noFace.subjectBox = NormRect(x: 0.1, y: 0.1, width: 0.3, height: 0.5)
        XCTAssertEqual(HeadCloseUp.crop(noFace, width: w, height: h).source, .subject)
    }

    func testInvalidBoxesAreSkipped() {
        let inputs = HeadCropInputs(eyePoint: NormPoint(x: 1.5, y: 0.5), headBox: NormRect(x: 0.2, y: 0.2, width: 0, height: 0.1),
                                    subjectBox: NormRect(x: .nan, y: 0.1, width: 0.2, height: 0.2))
        XCTAssertEqual(HeadCloseUp.crop(inputs, width: w, height: h).source, .centre)
    }

    // MARK: Clamping and sizes

    func testCropAtTheCornerSlidesInsideWithoutShrinking() {
        let head = NormRect(x: 0.97, y: 0.97, width: 0.03, height: 0.03)
        let crop = HeadCloseUp.crop(HeadCropInputs(headBox: head), width: w, height: h)
        assertInside(crop.rect)
        XCTAssertEqual(crop.rect.width * w, 180 * 1.5, accuracy: 0.5)
        XCTAssertEqual(crop.rect.x + crop.rect.width, 1, accuracy: 1e-9)
        XCTAssertEqual(crop.rect.y + crop.rect.height, 1, accuracy: 1e-9)
    }

    func testTinyBoxGetsTheMinimumSize() {
        let crop = HeadCloseUp.crop(HeadCropInputs(headBox: NormRect(x: 0.5, y: 0.5, width: 0.001, height: 0.001)), width: w, height: h)
        XCTAssertEqual(crop.rect.width * w, w * HeadCloseUp.minimumShareOfLongEdge, accuracy: 0.5)
    }

    func testHugeBoxIsCappedAtTheShortSide() {
        let crop = HeadCloseUp.crop(HeadCropInputs(subjectBox: NormRect(x: 0, y: 0, width: 1, height: 1)), width: w, height: h)
        XCTAssertEqual(crop.rect.height, 1, accuracy: 1e-9)
        XCTAssertEqual(crop.rect.width * w, h, accuracy: 0.5)
        assertInside(crop.rect)
    }

    func testPortraitImage() {
        let crop = HeadCloseUp.crop(HeadCropInputs(headBox: NormRect(x: 0.4, y: 0.1, width: 0.2, height: 0.1)), width: h, height: w)
        assertSquare(crop.rect, width: h, height: w)
        assertInside(crop.rect)
    }

    func testSameRegionAtAnyImageSize() {
        let inputs = HeadCropInputs(headBox: NormRect(x: 0.3, y: 0.4, width: 0.1, height: 0.12))
        let big = HeadCloseUp.crop(inputs, width: 6000, height: 4000).rect
        let small = HeadCloseUp.crop(inputs, width: 300, height: 200).rect
        XCTAssertEqual(big.x, small.x, accuracy: 1e-9)
        XCTAssertEqual(big.width, small.width, accuracy: 1e-9)
    }

    func testZeroSizedImage() {
        let crop = HeadCloseUp.crop(HeadCropInputs(), width: 0, height: 100)
        XCTAssertEqual(crop.rect, NormRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testPixelRectStaysInside() {
        let r = HeadCloseUp.pixelRect(NormRect(x: 0.95, y: 0.95, width: 0.2, height: 0.2), width: 100, height: 50)
        XCTAssertEqual(r.maxX, 100)
        XCTAssertEqual(r.maxY, 50)
        XCTAssertGreaterThanOrEqual(r.width, 1)
        let edge = HeadCloseUp.pixelRect(NormRect(x: 1, y: 1, width: 0, height: 0), width: 100, height: 50)
        XCTAssertEqual(edge, CGRect(x: 99, y: 49, width: 1, height: 1))
        XCTAssertEqual(HeadCloseUp.pixelRect(.centre, width: 0, height: 10), .zero)
    }

    // MARK: Inputs from an analysis

    func testInputsFromAnimalAnalysis() {
        var a = FrameAnalysis()
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
        a.kind = SubjectKindEvidence(kind: .animal, confidence: 0.9, source: .classifier)
        let blob = EyeBlob(centre: NormPoint(x: 0.3, y: 0.3), inSubject: NormPoint(x: 0.25, y: 0.25), radius: 0.03,
                           contrast: 0.7, roundness: 0.9, highlight: 0.5)
        a.eye = EyeObservation(source: .blob, location: blob.centre, blobs: [blob])
        a.regions = CullRegionSharpness(headBox: NormRect(x: 0.25, y: 0.25, width: 0.1, height: 0.1), headSource: .eyeSpot, head: 4.2,
                                        rest: nil, headAnisotropy: 0.1, restAnisotropy: nil, backgroundAnisotropy: nil)
        let inputs = HeadCropInputs(analysis: a, eyeAnchor: CGPoint(x: 0.3, y: 0.3))
        XCTAssertFalse(inputs.isPerson)
        XCTAssertEqual(inputs.eyePoint, NormPoint(x: 0.3, y: 0.3))
        XCTAssertEqual(inputs.eyeRadiusInSubject, 0.03)
        XCTAssertEqual(inputs.headBox, a.regions?.headBox)
        XCTAssertEqual(inputs.subjectBox, a.subjectBox)
        XCTAssertEqual(inputs.sharpness, 4.2)
        // Without a reliable anchor the eye is not used.
        XCTAssertNil(HeadCropInputs(analysis: a, eyeAnchor: nil).eyePoint)
    }

    func testSharpestPatchIsNotAHeadAndCentreIsNotASubject() {
        var a = FrameAnalysis()
        a.regions = CullRegionSharpness(headBox: NormRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1), headSource: .sharpestPatch, head: 3,
                                        rest: nil, headAnisotropy: 0.1, restAnisotropy: nil, backgroundAnisotropy: nil)
        let inputs = HeadCropInputs(analysis: a, eyeAnchor: nil)
        XCTAssertNil(inputs.headBox)
        XCTAssertNil(inputs.sharpness)
        XCTAssertNil(inputs.subjectBox)
        XCTAssertEqual(HeadCloseUp.crop(inputs, width: w, height: h).source, .centre)
    }

    func testInputsFromPersonAnalysisUseTheLargestFace() {
        var a = FrameAnalysis()
        a.kind = SubjectKindEvidence(kind: .person, confidence: 0.9, source: .face)
        a.faces = [CullFace(box: NormRect(x: 0.1, y: 0.1, width: 0.05, height: 0.05), sharpness: 1),
                   CullFace(box: NormRect(x: 0.5, y: 0.2, width: 0.1, height: 0.1), sharpness: 2)]
        let inputs = HeadCropInputs(analysis: a, eyeAnchor: CGPoint(x: 0.9, y: 0.9))
        XCTAssertTrue(inputs.isPerson)
        XCTAssertNil(inputs.eyePoint)
        XCTAssertEqual(inputs.faceBox, NormRect(x: 0.5, y: 0.2, width: 0.1, height: 0.1))
        XCTAssertEqual(inputs.sharpness, 2)
        // The burst's kind wins over the frame's.
        XCTAssertFalse(HeadCropInputs(analysis: a, eyeAnchor: nil, isPerson: false).isPerson)
    }

    func testNoAnalysis() {
        let inputs = HeadCropInputs(analysis: nil, eyeAnchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(HeadCloseUp.crop(inputs, width: w, height: h).source, .centre)
    }

    // MARK: Sharpness wording

    func testRelativeSharpness() {
        let result = HeadCloseUp.relativeSharpness(["a": 4.0, "b": 3.0, "c": nil, "d": Double.nan])
        XCTAssertEqual(result, ["a": 100, "b": 75])
        XCTAssertTrue(HeadCloseUp.relativeSharpness(["a": 0.0, "b": nil]).isEmpty)
    }

    func testCaptionsAndVoiceOver() {
        XCTAssertEqual(HeadCloseUp.sharpnessCaption(percent: 100), "Sharpest")
        XCTAssertEqual(HeadCloseUp.sharpnessCaption(percent: 87), "87%")
        XCTAssertNil(HeadCloseUp.sharpnessCaption(percent: nil))
        XCTAssertEqual(HeadCloseUp.accessibilityLabel(index: 2, count: 12, source: .eye, percent: 87),
                       "Frame 3 of 12, eye close-up, 87% as sharp as the sharpest")
        XCTAssertEqual(HeadCloseUp.accessibilityLabel(index: 0, count: 2, source: .subject, percent: nil),
                       "Frame 1 of 2, subject close-up")
    }

    // MARK: Edge cases (review)

    func testEyeAtTheCornerStaysInside() {
        let crop = HeadCloseUp.crop(HeadCropInputs(eyePoint: NormPoint(x: 0, y: 0),
                                                   headBox: NormRect(x: 0, y: 0, width: 0.1, height: 0.1)), width: w, height: h)
        XCTAssertEqual(crop.source, .eye)
        XCTAssertEqual(crop.rect.x, 0, accuracy: 1e-9)
        XCTAssertEqual(crop.rect.y, 0, accuracy: 1e-9)
        assertInside(crop.rect)
        assertSquare(crop.rect, width: w, height: h)
    }

    func testHugeEyeRadiusIsCappedAtTheShortSide() {
        let crop = HeadCloseUp.crop(HeadCropInputs(eyePoint: NormPoint(x: 0.5, y: 0.5), eyeRadiusInSubject: 5,
                                                   subjectBox: NormRect(x: 0, y: 0, width: 1, height: 1)), width: w, height: h)
        XCTAssertEqual(crop.rect.height, 1, accuracy: 1e-9)
        assertInside(crop.rect)
    }

    func testEyeWithNothingElseUsesAShareOfTheFrame() {
        let crop = HeadCloseUp.crop(HeadCropInputs(eyePoint: NormPoint(x: 0.5, y: 0.5)), width: w, height: h)
        XCTAssertEqual(crop.source, .eye)
        XCTAssertEqual(crop.rect.width * w, w * HeadCloseUp.eyeShareOfFrame, accuracy: 0.5)
    }

    func testTinyImageGivesAValidSquareInside() {
        for (iw, ih) in [(1.0, 1.0), (3.0, 2.0), (2.0, 7.0)] {
            let crop = HeadCloseUp.crop(HeadCropInputs(headBox: NormRect(x: 0.9, y: 0.9, width: 0.1, height: 0.1)), width: iw, height: ih)
            assertInside(crop.rect)
            XCTAssertGreaterThan(crop.rect.width, 0)
            XCTAssertGreaterThan(crop.rect.height, 0)
            let px = HeadCloseUp.pixelRect(crop.rect, width: Int(iw), height: Int(ih))
            XCTAssertGreaterThanOrEqual(px.width, 1)
            XCTAssertLessThanOrEqual(px.maxX, CGFloat(iw))
            XCTAssertLessThanOrEqual(px.maxY, CGFloat(ih))
        }
    }

    func testNonFiniteSizeFallsBackToTheMinimum() {
        let r = HeadCloseUp.square(centreX: 100, centreY: 100, side: .infinity, width: w, height: h)
        XCTAssertEqual(r.width * w, w * HeadCloseUp.minimumShareOfLongEdge, accuracy: 0.5)
        assertInside(r)
    }

    func testRelativeSharpnessIgnoresNegativeAndInfinite() {
        let result = HeadCloseUp.relativeSharpness(["a": 2.0, "b": -1.0, "c": Double.infinity, "d": 1.0])
        XCTAssertEqual(result, ["a": 100, "d": 50])
        XCTAssertTrue(HeadCloseUp.relativeSharpness([String: Double?]()).isEmpty)
    }

    func testPersonFaceWithNoSharpnessGivesNoPercent() {
        var a = FrameAnalysis()
        a.kind = SubjectKindEvidence(kind: .person, confidence: 0.9, source: .face)
        a.faces = []
        let inputs = HeadCropInputs(analysis: a, eyeAnchor: nil)
        XCTAssertNil(inputs.faceBox)
        XCTAssertNil(inputs.sharpness)
    }
}
