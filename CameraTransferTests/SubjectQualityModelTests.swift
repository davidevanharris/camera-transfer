import XCTest
import CoreGraphics
@testable import CameraTransfer

/// The subject quality model seam: preprocessing against numbers from the training code, the Core ML wrapper
/// on a random-weights shape fixture (no data, not a real model), the switch, and the fusion rules.
final class SubjectQualityModelTests: XCTestCase {
    private var testBundle: Bundle { Bundle(for: Self.self) }

    // MARK: Synthetic image (same formula as the golden generator, no photos)

    /// R = x gradient, G = y gradient, B = diagonal gradient, rounded to bytes.
    private func gradientImage(width: Int, height: Int) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4
                bytes[index] = UInt8((255 * Double(x) / Double(width - 1)).rounded())
                bytes[index + 1] = UInt8((255 * Double(y) / Double(height - 1)).rounded())
                bytes[index + 2] = UInt8((255 * Double(x + y) / Double(width + height - 2)).rounded())
            }
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                     bytesPerRow: width * 4, space: space,
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    private struct Golden: Decodable {
        struct Sample: Decodable {
            let x: Int
            let y: Int
            let inframe: Double
            let values: [Double]
        }
        struct Case: Decodable {
            let name: String
            let box: [Double]
            let cropX: Double
            let cropY: Double
            let cropSide: Double
            let maskSum: Double
            let samples: [Sample]
        }
        let width: Int
        let height: Int
        let cases: [Case]
    }

    private func golden() throws -> Golden {
        let url = try XCTUnwrap(testBundle.url(forResource: "subject_quality_golden", withExtension: "json"),
                                "subject_quality_golden.json in the test bundle")
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    // MARK: Scores

    func testScoresNeedTenFiniteValuesInTrainingOrder() throws {
        let values = (0..<10).map { Double($0) / 10 }
        let scores = try XCTUnwrap(SubjectQualityScores(values: values))
        XCTAssertEqual(scores.inFocus, 0)
        XCTAssertEqual(scores.backgroundSharper, 0.1)
        XCTAssertEqual(scores.scopeFrame, 0.5)
        XCTAssertEqual(scores.occlusion, 0.6)
        XCTAssertEqual(scores.truncated, 0.8)
        XCTAssertEqual(scores.defocusPixels, 0.9)
        XCTAssertEqual(scores.values, values)
        XCTAssertEqual(SubjectQualityScores.outputNames.count, 10)
        XCTAssertNil(SubjectQualityScores(values: Array(values.prefix(9))))
        XCTAssertNil(SubjectQualityScores(values: values + [1]))
        var broken = values
        broken[3] = .nan
        XCTAssertNil(SubjectQualityScores(values: broken))
    }

    // MARK: Preprocessing

    func testShapeAndValueRanges() throws {
        let image = try gradientImage(width: 600, height: 400)
        let input = try XCTUnwrap(SubjectQualityInput.prepare(image: image, box: NormRect(x: 0, y: 0, width: 0.2, height: 0.225)))
        XCTAssertEqual(input.rgb.count, 224 * 224 * 3)
        XCTAssertEqual(input.mask.count, 224 * 224)
        XCTAssertTrue(input.mask.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertEqual(input.mask.max(), 1)
        XCTAssertEqual(input.mask.min(), 0)
        // The window starts above and left of the photo: the top-left pixel is padding grey.
        XCTAssertEqual(Array(input.rgb[0..<3]), [128, 128, 128])
        let tensor = input.normalisedTensor
        XCTAssertEqual(tensor.count, 4 * 224 * 224)
        XCTAssertTrue(tensor.allSatisfy(\.isFinite))
        // ImageNet normalisation of 0...255 stays within about -2.2...2.7.
        XCTAssertTrue(tensor[0..<(3 * 224 * 224)].allSatisfy { $0 > -2.2 && $0 < 2.7 })
        let buffer = try XCTUnwrap(input.pixelBuffer())
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 224)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 224)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
    }

    func testEmptyBoxGivesNoInput() throws {
        let image = try gradientImage(width: 64, height: 48)
        XCTAssertNil(SubjectQualityInput.prepare(image: image, box: NormRect(x: 0.5, y: 0.5, width: 0, height: 0.2)))
        XCTAssertNil(SubjectQualityInput.prepare(image: image, box: NormRect(x: 1.2, y: 0.5, width: 0.2, height: 0.2)))
    }

    /// The crop window, sampled pixels and mask match `prepare_real` in scripts/eval_quality.py on the same
    /// synthetic image (golden written by the training venv; see the report for the generator).
    func testMatchesTrainingPreprocessingGolden() throws {
        let golden = try golden()
        let image = try gradientImage(width: golden.width, height: golden.height)
        let width = Double(golden.width), height = Double(golden.height)
        XCTAssertEqual(golden.cases.count, 3)
        for item in golden.cases {
            let b = item.box
            let box = NormRect(x: b[0] / width, y: b[1] / height, width: (b[2] - b[0]) / width, height: (b[3] - b[1]) / height)
            let input = try XCTUnwrap(SubjectQualityInput.prepare(image: image, box: box), item.name)
            XCTAssertEqual(input.cropX, item.cropX, accuracy: 1e-6, item.name)
            XCTAssertEqual(input.cropY, item.cropY, accuracy: 1e-6, item.name)
            XCTAssertEqual(input.cropSide, item.cropSide, accuracy: 1e-6, item.name)
            let tensor = input.normalisedTensor
            var compared = 0
            for sample in item.samples {
                let index = sample.y * 224 + sample.x
                // Mask: analytic in both, so it must agree closely everywhere.
                XCTAssertEqual(Double(tensor[3 * 224 * 224 + index]), sample.values[3], accuracy: 0.002,
                               "\(item.name) mask at \(sample.x),\(sample.y)")
                // Pixels on the photo's edge blend with the grey differently in OpenCV and Core Graphics.
                guard sample.inframe < 0.01 || sample.inframe > 0.99 else { continue }
                compared += 1
                for channel in 0..<3 {
                    // 0.05 in normalised units is about 3 levels of 255.
                    XCTAssertEqual(Double(tensor[channel * 224 * 224 + index]), sample.values[channel], accuracy: 0.05,
                                   "\(item.name) channel \(channel) at \(sample.x),\(sample.y)")
                }
            }
            XCTAssertGreaterThan(compared, 48, item.name)
            let maskSum = input.mask.reduce(0) { $0 + Double($1) }
            XCTAssertEqual(maskSum, item.maskSum, accuracy: item.maskSum * 0.002, item.name)
        }
    }

    func testRealMaskIsZeroOutsideThePhoto() throws {
        let image = try gradientImage(width: 600, height: 400)
        let full = SubjectMask(width: 8, height: 8, values: [Float](repeating: 1, count: 64))
        let input = try XCTUnwrap(SubjectQualityInput.prepare(image: image, box: NormRect(x: 0, y: 0, width: 0.2, height: 0.225), mask: full))
        // Window: x -18...138, y -33...123 photo pixels; scale 224 / 156.
        XCTAssertEqual(input.mask[0], 0)                       // above and left of the photo
        XCTAssertEqual(input.mask[200 * 224 + 200], 1)        // well inside
        XCTAssertEqual(input.mask[10 * 224 + 200], 0)         // above the photo
        XCTAssertEqual(input.mask[200 * 224 + 10], 0)         // left of the photo
    }

    // MARK: Core ML wrapper

    func testShapeFixtureRunsEndToEnd() async throws {
        let scorer = await CoreMLSubjectQualityScorer.load(resource: "SubjectQualityShapeFixture", bundle: testBundle)
        let model = try XCTUnwrap(scorer, "the shape fixture loads and matches the contract")
        let image = try gradientImage(width: 600, height: 400)
        let input = try XCTUnwrap(SubjectQualityInput.prepare(image: image, box: NormRect(x: 0.3, y: 0.25, width: 0.3, height: 0.4)))
        let scores = try XCTUnwrap(model.score(input), "the fixture returns ten finite outputs")
        XCTAssertEqual(scores.values.count, 10)
        XCTAssertTrue(scores.values.allSatisfy(\.isFinite))
        for value in [scores.inFocus, scores.backgroundSharper, scores.motionBlur, scores.occlusion, scores.headOccluded, scores.truncated] {
            XCTAssertTrue((0...1).contains(value), "probability \(value)")
        }
        XCTAssertEqual(scores.scopeNone + scores.scopeSubject + scores.scopeFrame, 1, accuracy: 0.01, "scope is a softmax")
        XCTAssertGreaterThanOrEqual(scores.defocusPixels, 0)
        // Same input, same answer.
        let again = try XCTUnwrap(model.score(input))
        for (first, second) in zip(scores.values, again.values) {
            XCTAssertEqual(first, second, accuracy: 1e-3)
        }
    }

    func testAbsentModelGivesNil() async throws {
        XCTAssertFalse(CoreMLSubjectQualityScorer.isBundled(resource: "NoSuchSubjectModel", bundle: testBundle))
        let scorer = await CoreMLSubjectQualityScorer.load(resource: "NoSuchSubjectModel", bundle: testBundle)
        XCTAssertNil(scorer)
        let store = SubjectQualityModelStore(resource: "NoSuchSubjectModel", bundle: testBundle)
        let fromStore = await Task.detached { store.scorer() }.value
        XCTAssertNil(fromStore)
    }

    func testModelWithOtherInputsIsRefused() async throws {
        // A bundled model of another kind (the NIMA aesthetic model, in the app) does not match the contract.
        guard let url = CoreMLSubjectQualityScorer.compiledURL(resource: "NIMAAesthetic", bundle: .main)
                ?? CoreMLSubjectQualityScorer.compiledURL(resource: "NIMAAesthetic", bundle: Bundle(for: AssessmentModel.self)) else {
            throw XCTSkip("NIMAAesthetic is not in this build")
        }
        let loaded = await Task.detached { CoreMLSubjectQualityScorer.loadNow(url: url) }.value
        XCTAssertNil(loaded)
    }

    // MARK: Switch

    func testSwitchIsOffByDefaultAndNeedsAModelAndDiagnostics() throws {
        let suite = "SubjectQualityModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(SubjectQualitySetting.isOn(defaults, modelBundled: true), "off by default")
        defaults.set(true, forKey: SubjectQualitySetting.key)
        XCTAssertFalse(SubjectQualitySetting.isOn(defaults, modelBundled: true), "needs Diagnostics")
        defaults.set(true, forKey: DiagnosticsSetting.key)
        XCTAssertTrue(SubjectQualitySetting.isOn(defaults, modelBundled: true))
        XCTAssertFalse(SubjectQualitySetting.isOn(defaults, modelBundled: false), "never without a model")
        XCTAssertFalse(SubjectQualitySetting.isShown(modelBundled: false))
        XCTAssertTrue(SubjectQualitySetting.isShown(modelBundled: true))
    }

    private struct FixedScorer: SubjectQualityScoring {
        let values: [Double]
        func score(_ input: SubjectQualityInput) -> SubjectQualityScores? { SubjectQualityScores(values: values) }
    }

    private func encoded(_ analysis: FrameAnalysis) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(analysis)
    }

    /// With the switch off (or no model), a real analysis is byte-for-byte what it was.
    func testSwitchOffLeavesAnalysisByteForByte() throws {
        let image = try gradientImage(width: 600, height: 400)
        let analysed = try VisionFrameAnalyzer().analyze(CullLoadedImage(image: image), config: CullConfig())
        var subject = analysed
        subject.subjectMethod = .saliency
        subject.subjectBox = NormRect(x: 0.3, y: 0.25, width: 0.3, height: 0.4)
        let scorer = FixedScorer(values: (0..<10).map { Double($0) / 10 })
        for original in [analysed, subject] {
            let before = try encoded(original)
            var off = original
            SubjectQualityStage.apply(to: &off, image: image, subjectMask: nil, scorer: scorer, enabled: false)
            XCTAssertEqual(try encoded(off), before, "switch off")
            var noModel = original
            SubjectQualityStage.apply(to: &noModel, image: image, subjectMask: nil, scorer: nil, enabled: true)
            XCTAssertEqual(try encoded(noModel), before, "no model bundled")
        }
        // A frame with no subject is never scored, even with the switch on.
        var centre = analysed
        centre.subjectMethod = .centre
        let centreBefore = try encoded(centre)
        SubjectQualityStage.apply(to: &centre, image: image, subjectMask: nil, scorer: scorer, enabled: true)
        XCTAssertEqual(try encoded(centre), centreBefore)
        XCTAssertNil(SubjectQualityStage.scores(in: analysed))
    }

    func testSwitchOnKeepsScoresWithTheAnalysis() throws {
        let image = try gradientImage(width: 600, height: 400)
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .saliency
        analysis.subjectBox = NormRect(x: 0.3, y: 0.25, width: 0.3, height: 0.4)
        analysis.modelScores = ["learnedAesthetic": 5.5]
        let values = (0..<10).map { Double($0) / 10 }
        SubjectQualityStage.apply(to: &analysis, image: image, subjectMask: nil, scorer: FixedScorer(values: values), enabled: true)
        XCTAssertEqual(analysis.modelScores?["learnedAesthetic"], 5.5, "other model scores are kept")
        XCTAssertEqual(analysis.modelScores?["subjectQuality.in_focus"], 0)
        XCTAssertEqual(analysis.modelScores?["subjectQuality.defocus_px"], 0.9)
        XCTAssertEqual(SubjectQualityStage.scores(in: analysis)?.values, values)
        // Survives the cache's encoding.
        let decoded = try JSONDecoder().decode(FrameAnalysis.self, from: try encoded(analysis))
        XCTAssertEqual(SubjectQualityStage.scores(in: decoded)?.values, values)
    }

    // MARK: Fusion

    private func scores(inFocus: Double = 0.5, backgroundSharper: Double = 0, motionBlur: Double = 0,
                        scope: (Double, Double, Double) = (1, 0, 0), occlusion: Double = 0, truncated: Double = 0) -> SubjectQualityScores {
        SubjectQualityScores(values: [inFocus, backgroundSharper, motionBlur, scope.0, scope.1, scope.2, occlusion, 0, truncated, 0])!
    }

    private var allHeuristicFlags: [SubjectQualityFlags] {
        let verdicts: [CullBlurVerdict] = [.none, CullBlurVerdict(kind: .panning, certain: false), CullBlurVerdict(kind: .panning, certain: true),
                                           CullBlurVerdict(kind: .partMotion, certain: false), CullBlurVerdict(kind: .markedByYou, certain: true),
                                           CullBlurVerdict(kind: .longExposure, certain: false), CullBlurVerdict(kind: .headSoft, certain: true)]
        var all: [SubjectQualityFlags] = []
        for missed in [false, true] {
            for truncated in [false, true] {
                for verdict in verdicts {
                    all.append(SubjectQualityFlags(missedFocus: missed, truncated: truncated, blur: verdict))
                }
            }
        }
        return all
    }

    func testFusionOffOrWithoutScoresChangesNothing() {
        let extreme = [scores(inFocus: 1, backgroundSharper: 1, motionBlur: 1, scope: (0, 0, 1), occlusion: 1, truncated: 1),
                       scores(inFocus: 0, backgroundSharper: 0, motionBlur: 0, scope: (1, 0, 0), occlusion: 0, truncated: 0)]
        for flags in allHeuristicFlags {
            XCTAssertEqual(SubjectQualityFusion.fuse(flags, scores: nil, enabled: true), flags)
            for model in extreme {
                XCTAssertEqual(SubjectQualityFusion.fuse(flags, scores: model, enabled: false), flags)
            }
        }
    }

    func testFusionMissedFocus() {
        let missed = SubjectQualityFlags(missedFocus: true, truncated: false, blur: .none)
        let fine = SubjectQualityFlags(missedFocus: false, truncated: false, blur: .none)
        XCTAssertFalse(SubjectQualityFusion.fuse(missed, scores: scores(inFocus: 0.95), enabled: true).missedFocus, "confident sharp withdraws it")
        XCTAssertTrue(SubjectQualityFusion.fuse(missed, scores: scores(inFocus: 0.6), enabled: true).missedFocus, "unsure keeps it")
        XCTAssertTrue(SubjectQualityFusion.fuse(fine, scores: scores(inFocus: 0.05, backgroundSharper: 0.9), enabled: true).missedFocus,
                      "confident background-sharper adds it")
        XCTAssertFalse(SubjectQualityFusion.fuse(fine, scores: scores(inFocus: 0.3, backgroundSharper: 0.9), enabled: true).missedFocus)
        XCTAssertFalse(SubjectQualityFusion.fuse(fine, scores: scores(inFocus: 0.05, backgroundSharper: 0.6), enabled: true).missedFocus)
    }

    func testFusionTruncatedNeedsTheEdge() {
        let touching = SubjectQualityFlags(missedFocus: false, truncated: true, blur: .none)
        let clear = SubjectQualityFlags(missedFocus: false, truncated: false, blur: .none)
        XCTAssertTrue(SubjectQualityFusion.fuse(touching, scores: scores(truncated: 0.3), enabled: true).truncated)
        XCTAssertFalse(SubjectQualityFusion.fuse(touching, scores: scores(truncated: 0.02), enabled: true).truncated, "touching but whole")
        XCTAssertFalse(SubjectQualityFusion.fuse(clear, scores: scores(truncated: 0.9), enabled: true).truncated, "never away from the edge")
    }

    func testFusionOccludedOnlyFromTheModel() {
        let flags = SubjectQualityFlags(missedFocus: false, truncated: false, blur: .none)
        XCTAssertFalse(flags.occluded)
        XCTAssertTrue(SubjectQualityFusion.fuse(flags, scores: scores(occlusion: 0.4), enabled: true).occluded)
        XCTAssertFalse(SubjectQualityFusion.fuse(flags, scores: scores(occlusion: 0.1), enabled: true).occluded)
    }

    func testFusionBlurWithdrawsOnlyUncertainExcusesOnShake() {
        let shake = scores(motionBlur: 0.9, scope: (0.05, 0.1, 0.85))
        let subjectMotion = scores(motionBlur: 0.9, scope: (0.05, 0.85, 0.1))
        let uncertainPan = SubjectQualityFlags(missedFocus: false, truncated: false,
                                               blur: CullBlurVerdict(kind: .panning, certain: false, subjectKind: .animal))
        let fused = SubjectQualityFusion.fuse(uncertainPan, scores: shake, enabled: true)
        XCTAssertEqual(fused.blur.kind, CullBlurKind.none)
        XCTAssertEqual(fused.blur.subjectKind, .animal, "keeps the subject kind for wording")
        XCTAssertEqual(SubjectQualityFusion.fuse(uncertainPan, scores: subjectMotion, enabled: true).blur, uncertainPan.blur)
        for kept in [CullBlurVerdict(kind: .panning, certain: true), CullBlurVerdict(kind: .markedByYou, certain: true),
                     CullBlurVerdict(kind: .longExposure, certain: false), CullBlurVerdict(kind: .headSoft, certain: true)] {
            let flags = SubjectQualityFlags(missedFocus: false, truncated: false, blur: kept)
            XCTAssertEqual(SubjectQualityFusion.fuse(flags, scores: shake, enabled: true).blur, kept)
        }
    }
}
