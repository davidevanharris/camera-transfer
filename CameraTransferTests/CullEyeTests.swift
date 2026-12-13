import XCTest
@testable import CameraTransfer

/// Open-eye tie-breaker: the blob heuristic on synthetic heads, the classifier and the ranking rules.
final class CullEyeTests: XCTestCase {
    private let config = CullConfig()

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "e\(n)") }

    enum EyeKind { case open, openNoCatchlight, closed, none }

    /// A 120 px "head": low-contrast feather texture, an eye of radius 6 at (60, 50), optionally a dark
    /// horizontal line (a branch or beak shadow) as a distractor.
    private func head(_ kind: EyeKind, line: Bool = false) -> LumaImage {
        let texture = CullTestSupport.discs(size: 120, count: 80, seed: 5)
        var image = LumaImage(width: 120, height: 120, pixels: texture.pixels.map { 0.5 + 0.15 * ($0 - 0.5) })
        for y in 0..<120 {
            for x in 0..<120 {
                let d = (x - 60) * (x - 60) + (y - 50) * (y - 50)
                switch kind {
                case .open:
                    if d < 36 { image[x, y] = 0.08 }
                    if (x - 58) * (x - 58) + (y - 48) * (y - 48) <= 2 { image[x, y] = 0.95 }
                case .openNoCatchlight:
                    if d < 36 { image[x, y] = 0.12 }
                case .closed:
                    if d < 36 { image[x, y] = 0.42 }
                case .none:
                    break
                }
                if line && (85..<88).contains(y) && (20..<100).contains(x) { image[x, y] = 0.05 }
            }
        }
        return image
    }

    private func blobs(_ image: LumaImage) -> [EyeBlob] {
        let full = NormRect(x: 0, y: 0, width: 1, height: 1)
        return EyeBlobDetector.search(image, minRadius: 2, maxRadius: 12).map {
            EyeBlobDetector.normalised($0, cropWidth: image.width, cropHeight: image.height, region: full, subjectBox: full)
        }
    }

    private func blobEye(_ kind: EyeKind, line: Bool = false) -> EyeObservation {
        let found = blobs(head(kind, line: line))
        return EyeObservation(source: .blob, location: found.first?.centre, blobs: found)
    }

    // MARK: Detector

    func testDetectorFindsAnOpenEyeWithCatchlight() throws {
        let found = EyeBlobDetector.search(head(.open), minRadius: 2, maxRadius: 12)
        let best = try XCTUnwrap(found.first)
        XCTAssertEqual(Double(best.x), 60, accuracy: 1)
        XCTAssertEqual(Double(best.y), 50, accuracy: 1)
        XCTAssertEqual(Double(best.radius), 6, accuracy: 1)
        XCTAssertGreaterThan(best.contrast, 0.45)
        XCTAssertGreaterThan(best.roundness, 0.75)
        XCTAssertGreaterThan(best.highlight, 0.5, "the catchlight is measured")
    }

    func testOpenEyeStates() {
        XCTAssertEqual(EyeClassifier.frameState(blobEye(.open), config: config), .open)
        XCTAssertEqual(EyeClassifier.frameState(blobEye(.open, line: true), config: config), .open)
        XCTAssertEqual(EyeClassifier.frameState(blobEye(.openNoCatchlight), config: config), .open, "very dark and round")
    }

    func testNoEyeOrClosedEyeIsUncertainOnItsOwn() {
        // A single frame can never prove a closed eye with the blob heuristic.
        XCTAssertEqual(EyeClassifier.frameState(blobEye(.closed), config: config), .uncertain)
        XCTAssertEqual(EyeClassifier.frameState(blobEye(.none), config: config), .uncertain)
        // A dark line is not round: never an open eye.
        XCTAssertEqual(EyeClassifier.frameState(blobEye(.closed, line: true), config: config), .uncertain)
        XCTAssertFalse(blobs(head(.none, line: true)).contains { EyeClassifier.looksOpen($0, config: config) })
    }

    // MARK: Burst-relative closed

    private func frame(_ n: Int, _ eye: EyeObservation?, print: [Float] = [1, 0.1, 0], sharpness: Double = 1) -> EyeFrame {
        EyeFrame(id: id(n), eye: eye, featurePrint: FeaturePrintMath.quantize(print), sharpness: sharpness)
    }

    func testClosedOnlyWhenTheSamePoseShowsAnOpenEyeElsewhere() {
        let states = EyeClassifier.burstStates([frame(0, blobEye(.open)), frame(1, blobEye(.closed))], config: config)
        XCTAssertEqual(states[id(0)], .open)
        XCTAssertEqual(states[id(1)], .closed)
    }

    func testDifferentPoseOrMuchSofterStaysUncertain() {
        let turned = EyeClassifier.burstStates([frame(0, blobEye(.open), print: [1, 0, 0]),
                                                frame(1, blobEye(.closed), print: [0, 0, 1])], config: config)
        XCTAssertEqual(turned[id(1)], .uncertain, "head may be turned: not called closed")
        let soft = EyeClassifier.burstStates([frame(0, blobEye(.open)), frame(1, blobEye(.closed), sharpness: 0.3)], config: config)
        XCTAssertEqual(soft[id(1)], .uncertain, "blur hides eyes: not called closed")
        let noPrint = EyeClassifier.burstStates([frame(0, blobEye(.open)),
                                                 EyeFrame(id: id(1), eye: blobEye(.closed), featurePrint: nil, sharpness: 1)], config: config)
        XCTAssertEqual(noPrint[id(1)], .uncertain)
        let allUnclear = EyeClassifier.burstStates([frame(0, blobEye(.closed)), frame(1, blobEye(.none))], config: config)
        XCTAssertEqual(allUnclear[id(0)], .uncertain)
        XCTAssertEqual(allUnclear[id(1)], .uncertain)
        XCTAssertNil(EyeClassifier.burstStates([frame(0, nil)], config: config)[id(0)], "no evidence, no state")
    }

    // MARK: People and cats/dogs

    func testFaceStates() {
        func face(_ aspect: Double?, blink: Bool? = nil) -> EyeState {
            EyeClassifier.frameState(EyeObservation(source: .face, aspectRatio: aspect, blinkBothClosed: blink), config: config)
        }
        XCTAssertEqual(face(0.3), .open)
        XCTAssertEqual(face(0.05), .closed)
        XCTAssertEqual(face(0.15), .uncertain)
        XCTAssertEqual(face(nil), .uncertain)
        XCTAssertEqual(face(0.15, blink: true), .closed)
        XCTAssertEqual(face(0.3, blink: true), .uncertain, "the two detectors disagree")
    }

    func testPoseStates() {
        func blob(contrast: Double, roundness: Double, highlight: Double) -> EyeBlob {
            EyeBlob(centre: NormPoint(x: 0.5, y: 0.3), inSubject: NormPoint(x: 0.5, y: 0.2), radius: 0.02,
                    contrast: contrast, roundness: roundness, highlight: highlight)
        }
        func pose(_ b: EyeBlob?, confidence: Double) -> EyeState {
            EyeClassifier.frameState(EyeObservation(source: .animalPose, location: NormPoint(x: 0.5, y: 0.3),
                                                    jointConfidence: confidence, blobs: b.map { [$0] } ?? []), config: config)
        }
        XCTAssertEqual(pose(blob(contrast: 0.5, roundness: 0.8, highlight: 0.4), confidence: 0.9), .open)
        XCTAssertEqual(pose(blob(contrast: 0.05, roundness: 0.2, highlight: 0.0), confidence: 0.9), .closed)
        XCTAssertEqual(pose(blob(contrast: 0.05, roundness: 0.2, highlight: 0.0), confidence: 0.2), .uncertain, "joint not confident")
        XCTAssertEqual(pose(blob(contrast: 0.2, roundness: 0.5, highlight: 0.1), confidence: 0.9), .uncertain)
        XCTAssertEqual(pose(nil, confidence: 0.9), .uncertain)
    }

    func testAnchorOnlyWhenReliable() {
        let open = blobEye(.open)
        XCTAssertNotNil(EyeClassifier.anchor(open, state: .open, config: config))
        XCTAssertNil(EyeClassifier.anchor(open, state: .uncertain, config: config), "uncertain: keep the same position")
        XCTAssertNil(EyeClassifier.anchor(nil, state: nil, config: config))
        let face = EyeObservation(source: .face, location: NormPoint(x: 0.4, y: 0.3))
        XCTAssertEqual(EyeClassifier.anchor(face, state: .closed, config: config), NormPoint(x: 0.4, y: 0.3))
        let weakPose = EyeObservation(source: .animalPose, location: NormPoint(x: 0.4, y: 0.3), jointConfidence: 0.1)
        XCTAssertNil(EyeClassifier.anchor(weakPose, state: .open, config: config))
    }

    // MARK: Ranking

    private func analysis(_ sharpness: Double, eye: EyeObservation?, print: [Float] = [1, 0.1, 0]) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectSharpness = sharpness
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
        a.subjectArea = 0.1
        a.motionAnisotropy = 0.1
        a.meanLuma = 0.45
        a.eye = eye
        a.featurePrint = FeaturePrintMath.quantize(print)
        return a
    }

    private func rank(_ values: [FrameAnalysis]) -> [CullContentID: FrameRank] {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, value) in values.enumerated() { analyses[id(index)] = value }
        return CullRanker.rank(frameIDs: values.indices.map(id), analyses: analyses, config: config)
    }

    func testOpenEyeWinsBetweenNearlyEqualFrames() {
        // The closed-eye frame is 5% sharper; the open one is picked.
        let ranks = rank([analysis(1.05, eye: blobEye(.closed)), analysis(1.0, eye: blobEye(.open))])
        XCTAssertEqual(ranks[id(0)]?.eye, .closed)
        XCTAssertEqual(ranks[id(1)]?.eye, .open)
        XCTAssertGreaterThan(ranks[id(1)]?.score ?? 0, ranks[id(0)]?.score ?? 1)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .best)
        XCTAssertTrue(ranks[id(0)]?.reasons.contains("Eye closed") ?? false)
    }

    func testClosedEyeDoesNotBeatAMuchSharperFrame() {
        // The open-eye frame is at 50% sharpness: sharpness wins.
        let ranks = rank([analysis(1.0, eye: blobEye(.closed)), analysis(0.5, eye: blobEye(.open))])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
    }

    func testUncertainEyeNeverOverridesSharpness() {
        let plain = rank([analysis(1.0, eye: nil), analysis(0.97, eye: nil)])
        let uncertain = rank([analysis(1.0, eye: blobEye(.none)), analysis(0.97, eye: blobEye(.none))])
        XCTAssertEqual(uncertain[id(0)]?.eye, .uncertain)
        for index in 0..<2 {
            XCTAssertEqual(uncertain[id(index)]?.score ?? 0, plain[id(index)]?.score ?? 1, accuracy: 1e-12)
            XCTAssertEqual(uncertain[id(index)]?.suggestion, plain[id(index)]?.suggestion)
        }
        XCTAssertEqual(uncertain[id(0)]?.suggestion, .best)
    }

    func testNoSubjectPenaltyToggle() {
        var none = analysis(1.0, eye: nil)
        none.subjectMethod = .centre
        let values = [none, analysis(0.95, eye: nil)]
        let penalised = rank(values)
        XCTAssertEqual(penalised[id(1)]?.suggestion, .best)
        XCTAssertTrue(penalised[id(0)]?.reasons.contains("No subject found") ?? false)
        var off = config
        off.noSubjectPenaltyEnabled = false
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, value) in values.enumerated() { analyses[id(index)] = value }
        let plain = CullRanker.rank(frameIDs: [id(0), id(1)], analyses: analyses, config: off)
        XCTAssertEqual(plain[id(0)]?.suggestion, .best)
        // A burst where no frame has a subject is not penalised.
        var other = analysis(0.95, eye: nil)
        other.subjectMethod = .centre
        let noneAnywhere = rank([none, other])
        XCTAssertEqual(noneAnywhere[id(0)]?.suggestion, .best)
    }
}
