import XCTest
import Vision
@testable import CameraTransfer

/// Subject kinds: the decision, the gating of head / eye evidence, kind-specific ranking and the words
/// used. Synthetic inputs only.
final class SubjectKindTests: XCTestCase {
    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: "F|\(name)") }

    private func labels(_ pairs: [(String, Double)]) -> [SubjectLabel] {
        pairs.map { SubjectLabel(identifier: $0.0, confidence: $0.1) }
    }

    /// Lowercased words of a text, letters only.
    private func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
    }

    private func assertNoAnatomy(_ text: String, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let forbidden: Set<String> = ["head", "heads", "neck", "necks", "eye", "eyes", "wing", "wings", "face", "faces",
                                      "limb", "limbs", "tail", "tails"]
        let found = words(text).intersection(forbidden)
        XCTAssertTrue(found.isEmpty, "\(context): \(found.sorted()) in \"\(text)\"", file: file, line: line)
    }

    // MARK: Decision

    func testDecisionFromDetections() {
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(faceAreas: [0.01])).kind, .person)
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(faceAreas: [0.0001], labels: labels([("mountain", 0.8)]))).kind,
                       .landscape, "a tiny face in a landscape does not make it a portrait")
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(bodies: [(area: 0.2, confidence: 0.9)])).kind, .person)
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(animalDetector: 0.8)).kind, .animal)

        let flower = SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("flower", 0.85), ("plant", 0.8), ("outdoor", 0.6)])))
        XCTAssertEqual(flower.kind, .plant)
        XCTAssertEqual(flower.noun, "flower")
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("plant", 0.7), ("foliage", 0.6)]))).noun, "plant")
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("mountain", 0.8), ("sky", 0.9)]))).kind, .landscape)
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("structure", 0.8), ("building", 0.85)]))).kind, .architecture)
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("food", 0.7)]))).kind, .object)
        let bird = SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("tree", 0.9), ("animal", 0.7), ("bird", 0.68)])))
        XCTAssertEqual(bird.kind, .animal, "a bird in a tree is a bird")
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("flower", 0.1)]))).kind, .unknown, "weak evidence")
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: [], classifierRan: false)).kind, .unknown)
        XCTAssertEqual(SubjectKindClassifier.decide(SubjectKindInputs(labels: labels([("food", 0.5), ("building", 0.49)]))).kind,
                       .unknown, "two kinds equally likely")
    }

    func testBurstKindIsTheConfidenceWeightedMajority() {
        let plant = SubjectKindEvidence(kind: .plant, confidence: 0.8, source: .classifier, noun: "flower")
        let animal = SubjectKindEvidence(kind: .animal, confidence: 0.4, source: .classifier)
        let burst = SubjectKindClassifier.burstKind([plant, plant, animal])
        XCTAssertEqual(burst?.kind, .plant)
        XCTAssertEqual(burst?.noun, "flower")
        XCTAssertNil(SubjectKindClassifier.burstKind([]))
    }

    // MARK: Gating

    private func blobEye() -> EyeObservation {
        let blob = EyeBlob(centre: NormPoint(x: 0.5, y: 0.5), inSubject: NormPoint(x: 0.5, y: 0.5), radius: 0.03,
                           contrast: 0.7, roundness: 0.9, highlight: 0.5)
        return EyeObservation(source: .blob, location: blob.centre, blobs: [blob])
    }

    private func analysis(_ sharpness: Double, kind: SubjectKindEvidence?, head: Double? = nil, eye: Bool = true,
                          scene: SceneMeasures? = nil, separation: Double = 2, grid: [Double]? = nil) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        a.subjectArea = 0.16
        a.subjectSharpness = sharpness
        a.subjectMeanSharpness = sharpness
        a.frameSharpness = sharpness
        a.subjectAtFrameScale = sharpness * separation
        a.backgroundSharpness = sharpness
        a.meanLuma = 0.5
        a.kind = kind
        a.focusGrid = grid
        if eye {
            a.eye = blobEye()
            a.regions = CullRegionSharpness(headBox: NormRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1), headSource: .eyeSpot,
                                            head: head ?? sharpness, rest: (head ?? sharpness) * 0.5, headAnisotropy: 0.1,
                                            restAnisotropy: 0.5, backgroundAnisotropy: 0.1)
        }
        a.areaRegions = CullRegionSharpness(headBox: NormRect(x: 0.3, y: 0.3, width: 0.13, height: 0.13), headSource: .sharpestPatch,
                                            head: sharpness, rest: sharpness * 0.9, headAnisotropy: 0.1, restAnisotropy: 0.1,
                                            backgroundAnisotropy: 0.1)
        a.scene = scene
        return a
    }

    func testGatingRemovesBlobEyeForPlantsButKeepsItForAnimals() {
        let plantKind = SubjectKindEvidence(kind: .plant, confidence: 0.8, source: .classifier, noun: "flower")
        let gated = analysis(0.1, kind: plantKind).gated(for: plantKind, config: SubjectKindConfig())
        XCTAssertNil(gated.eye, "a dark round berry or drop is not an eye")
        XCTAssertEqual(gated.regions?.headSource, .sharpestPatch)

        let animalKind = SubjectKindEvidence(kind: .animal, confidence: 0.8, source: .classifier)
        let kept = analysis(0.1, kind: animalKind).gated(for: animalKind, config: SubjectKindConfig())
        XCTAssertEqual(kept.eye?.source, .blob)
        XCTAssertEqual(kept.regions?.headSource, .eyeSpot)

        let weakAnimal = SubjectKindEvidence(kind: .animal, confidence: 0.35, source: .classifier)
        XCTAssertNil(analysis(0.1, kind: weakAnimal).gated(for: weakAnimal, config: SubjectKindConfig()).eye,
                     "head logic needs adequate confidence")
        let unknown = SubjectKindEvidence(kind: .unknown, confidence: 0.1, source: .classifier)
        XCTAssertNil(analysis(0.1, kind: unknown).gated(for: unknown, config: SubjectKindConfig()).eye)
    }

    // MARK: Wording per kind

    private func captions(_ ranks: [CullContentID: FrameRank]) -> [String] {
        ranks.values.compactMap { rank in
            CullExplainer.caption(why: rank.why, suggestion: rank.suggestion, decision: .undecided)
        } + ranks.values.map { $0.reasons.joined(separator: " ") } + ranks.values.compactMap { $0.why.blur?.label }
    }

    func testNonAnimalKindsNeverMentionAnatomy() {
        let kinds: [SubjectKindEvidence] = [
            SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "flower"),
            SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "plant"),
            SubjectKindEvidence(kind: .landscape, confidence: 0.9, source: .classifier),
            SubjectKindEvidence(kind: .architecture, confidence: 0.9, source: .classifier),
            SubjectKindEvidence(kind: .object, confidence: 0.9, source: .classifier),
            SubjectKindEvidence(kind: .unknown, confidence: 0.2, source: .classifier),
            SubjectKindEvidence(kind: .unknown, confidence: 0, source: .none)
        ]
        for kind in kinds {
            for size in [1, 2, 5, 9] {
                var analyses: [CullContentID: FrameAnalysis] = [:]
                var ids: [CullContentID] = []
                for index in 0..<size {
                    let frame = id("k\(index)")
                    ids.append(frame)
                    // Varying sharpness, separation, focus position and blur so every sentence path is reached.
                    let sharp = 0.02 + 0.01 * Double(index % 4)
                    var a = analysis(sharp, kind: kind, head: sharp * (index == 1 ? 0.4 : 1.2),
                                     scene: SceneMeasures(horizonTilt: Double(index) - 1, horizonSource: "edges",
                                                          verticalTilt: Double(index) * 0.7, verticalConvergence: Double(index),
                                                          skyClipped: index == 2 ? 0.1 : 0, contrastRange: 0.5 + 0.01 * Double(index),
                                                          frameDetail: sharp, cornerToCentre: 0.8),
                                     separation: 1.5 + 0.3 * Double(index),
                                     grid: index == 3 ? [9, 1, 1, 1, 1, 1, 1, 1, 1] : [1, 1, 1, 1, 9, 1, 1, 1, 1])
                    a.motionAnisotropy = index == 2 ? 0.6 : 0.1
                    a.clippedHighlights = index == 4 ? 0.2 : 0
                    analyses[frame] = a
                }
                for strict in [false, true] {
                    var config = CullConfig()
                    config.blur.strictSharpness = strict
                    let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses,
                                                shots: [ids[0]: CullShotInfo(exposureTime: 0.5)],
                                                intentionalBlur: size > 2 ? [ids[2]] : [], config: config)
                    for text in captions(ranks) {
                        assertNoAnatomy(text, "\(kind.kind) \(kind.noun ?? "") × \(size) strict \(strict)")
                    }
                    for rank in ranks.values {
                        XCTAssertNil(rank.eye, "no eye state for \(kind.kind)")
                    }
                }
            }
        }
    }

    func testBlurSentencesWithoutAnatomy() {
        for kind in [SubjectKind.plant, .landscape, .architecture, .object, .unknown] {
            for blur in [CullBlurKind.partMotion, .headSoft, .panning, .longExposure, .markedByYou] {
                for source in [CullHeadSource.sharpestPatch, .eyeSpot, .face, .animalPose] {
                    for certain in [true, false] {
                        let verdict = CullBlurVerdict(kind: blur, certain: certain, headSource: source, exposureTime: 1, subjectKind: kind)
                        assertNoAnatomy((verdict.sentence ?? "") + " " + (verdict.label ?? ""), "\(kind) \(blur) \(source)")
                    }
                }
            }
        }
    }

    func testAnimalWordingStillMentionsTheEye() {
        let kind = SubjectKindEvidence(kind: .animal, confidence: 0.9, source: .classifier)
        let ids = [id("a"), id("b")]
        let analyses = [ids[0]: analysis(0.05, kind: kind), ids[1]: analysis(0.03, kind: kind)]
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        let best = ranks[ids[0]]!
        XCTAssertEqual(best.eye, .open)
        let text = CullExplainer.caption(why: best.why, suggestion: best.suggestion, decision: .undecided) ?? ""
        XCTAssertTrue(words(text).contains("eye"), text)
    }

    func testTreatAsChangesTheWords() {
        let plant = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "flower")
        let ids = [id("a"), id("b")]
        let analyses = [ids[0]: analysis(0.05, kind: plant), ids[1]: analysis(0.03, kind: plant)]
        let asPlant = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        let plantText = CullExplainer.caption(why: asPlant[ids[0]]!.why, suggestion: asPlant[ids[0]]!.suggestion, decision: .undecided) ?? ""
        XCTAssertTrue(plantText.contains("on the flower"), plantText)
        assertNoAnatomy(plantText, "plant")

        let asAnimal = CullRanker.rank(frameIDs: ids, analyses: analyses, kindOverride: .animal, config: CullConfig())
        XCTAssertEqual(asAnimal[ids[0]]?.eye, .open, "Treat as animal brings the eye evidence back")
        XCTAssertEqual(asAnimal[ids[0]]?.why.kind?.source, .you)
    }

    // MARK: Kind-specific measures

    func testPlantPickMentionsCleanestBackgroundBlur() {
        let plant = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "flower")
        let ids = (0..<9).map { id("p\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frame) in ids.enumerated() {
            analyses[frame] = analysis(index == 0 ? 0.05 : 0.03, kind: plant, eye: false, separation: index == 0 ? 3 : 1.5)
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        let best = ranks[ids[0]]!
        XCTAssertEqual(best.suggestion, .best)
        let text = CullExplainer.caption(why: best.why, suggestion: best.suggestion, decision: .undecided) ?? ""
        XCTAssertTrue(text.hasPrefix("Sharpest on the flower of the 9 frames in this burst, with the cleanest background blur."), text)
    }

    func testLevelLandscapeBeatsTiltedOneOfEqualSharpness() {
        let landscape = SubjectKindEvidence(kind: .landscape, confidence: 0.9, source: .classifier)
        let ids = [id("level"), id("tilt1"), id("tilt2")]
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frame) in ids.enumerated() {
            analyses[frame] = analysis(0.05, kind: landscape, eye: false,
                                       scene: SceneMeasures(horizonTilt: index == 0 ? 0.1 : 3, horizonSource: "vision",
                                                            skyClipped: 0, contrastRange: 0.6, frameDetail: 0.05, cornerToCentre: 0.9))
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        XCTAssertGreaterThan(ranks[ids[0]]!.score, ranks[ids[1]]!.score)
        let text = CullExplainer.caption(why: ranks[ids[0]]!.why, suggestion: ranks[ids[0]]!.suggestion, decision: .undecided) ?? ""
        XCTAssertTrue(text.contains("Level horizon and no clipped sky; the others tilt slightly."), text)
        XCTAssertTrue(text.contains("across the frame"), text)
        XCTAssertTrue(ranks[ids[1]]!.why.penalties.contains(.tilted))
    }

    // MARK: Scene geometry

    /// Two-tone image with an anti-aliased horizon tilted by `tilt` degrees (+ = right side higher).
    private func horizon(tilt: Double, width: Int = 320, height: Int = 240) -> LumaImage {
        var image = LumaImage(width: width, height: height)
        let a = tilt * .pi / 180
        for y in 0..<height {
            for x in 0..<width {
                let d = (Double(y) - Double(height) / 2) * cos(a) + (Double(x) - Double(width) / 2) * sin(a)
                image[x, y] = Float(0.3 + 0.5 / (1 + exp(d)))
            }
        }
        return image
    }

    func testHorizonTiltFromEdges() {
        let level = SceneGeometry.lineAngles(horizon(tilt: 0)).horizontal
        let tilted = SceneGeometry.lineAngles(horizon(tilt: 4)).horizontal
        let other = SceneGeometry.lineAngles(horizon(tilt: -6)).horizontal
        XCTAssertEqual(level ?? 99, 0, accuracy: 0.3)
        XCTAssertEqual(tilted ?? 99, 4, accuracy: 0.6)
        XCTAssertEqual(other ?? 99, -6, accuracy: 0.6)
        XCTAssertNil(SceneGeometry.lineAngles(LumaImage(width: 64, height: 64, fill: 0.5)).horizontal, "flat: no horizon")
    }

    func testClippedSkyAndContrast() {
        var image = LumaImage(width: 90, height: 90, fill: 0.4)
        for y in 0..<15 { for x in 0..<90 { image[x, y] = 1 } }
        XCTAssertEqual(SceneGeometry.skyClipped(image), 0.5, accuracy: 0.01)
        XCTAssertGreaterThan(SceneGeometry.contrastRange(image), 0.5)
        XCTAssertEqual(SceneGeometry.contrastRange(LumaImage(width: 32, height: 32, fill: 0.5)), 0, accuracy: 0.01)
    }

    // MARK: Vision's taxonomy (log only)

    /// Prints which of the mapped words occur in Vision's classifier taxonomy on this machine, so the
    /// mapping can be checked against the labels Vision actually returns. Never fails.
    func testKnownLabels() throws {
        let request = VNClassifyImageRequest()
        guard let identifiers = try? request.supportedIdentifiers() else {
            print("SUBJECT-KIND: classifier taxonomy unavailable here")
            return
        }
        let all = Set(identifiers.flatMap { $0.lowercased().split(separator: "_").map(String.init) })
        for (kind, table) in SubjectKindClassifier.words.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let missing = table.keys.filter { !all.contains($0) }.sorted()
            print("SUBJECT-KIND: \(kind.rawValue): \(table.count - missing.count) of \(table.count) words found; missing: \(missing.joined(separator: " "))")
        }
        print("SUBJECT-KIND: \(identifiers.count) identifiers; sample: \(identifiers.sorted().prefix(400).joined(separator: " "))")
    }
}
