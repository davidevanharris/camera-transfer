import XCTest
@testable import CameraTransfer

/// Subject choice (a small creature over a large textured background), missed focus, the reasons for each
/// case, and the keep suggestion when every frame missed focus. Synthetic data only: these tests prove the
/// pure rules and the acuity maths, not how Vision reads real birds.
final class SubjectFocusTests: XCTestCase {
    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: "F|\(name)") }

    // MARK: Subject choice

    private let roots = SubjectCandidate(box: NormRect(x: 0, y: 0.1, width: 1, height: 0.8), area: 0.6, source: .foregroundInstance, instance: 1)
    private func bird(_ confidence: Double, area: Double = 0.03, source: SubjectCandidateSource = .saliency) -> SubjectCandidate {
        let side = area.squareRoot()
        return SubjectCandidate(box: NormRect(x: 0.6, y: 0.5, width: side, height: side), area: area, source: source,
                                creature: SubjectCreature(kind: .animal, confidence: confidence, noun: "bird"))
    }

    func testASmallBirdBeatsALargeTexturedBackground() {
        var plant = roots
        plant.creature = nil
        XCTAssertEqual(SubjectChooser.choose([plant, bird(0.4)], frameCreature: 0)?.source, .saliency)
        // Even a very small one (about 30 × 30 px of a 2048 px image).
        XCTAssertEqual(SubjectChooser.choose([plant, bird(0.4, area: 0.0003)], frameCreature: 0)?.area, 0.0003)
        // A weak reading counts only when the whole frame also mentions a creature.
        XCTAssertEqual(SubjectChooser.choose([plant, bird(0.2)], frameCreature: 0)?.source, .foregroundInstance)
        XCTAssertEqual(SubjectChooser.choose([plant, bird(0.2)], frameCreature: 0.12)?.source, .saliency)
        // Two creatures: the more confident one.
        XCTAssertEqual(SubjectChooser.choose([bird(0.5, area: 0.01), bird(0.8, area: 0.002)], frameCreature: 0)?.area, 0.002)
    }

    func testWithoutACreatureTheOldOrderApplies() {
        let salient = SubjectCandidate(box: NormRect(x: 0.4, y: 0.4, width: 0.3, height: 0.3), area: 0.09, source: .saliency)
        let pose = SubjectCandidate(box: NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), area: 0.04, source: .animalPose)
        let small = SubjectCandidate(box: NormRect(x: 0.1, y: 0.1, width: 0.1, height: 0.1), area: 0.01, source: .foregroundInstance, instance: 2)
        XCTAssertEqual(SubjectChooser.choose([salient, pose, small, roots], frameCreature: 0)?.instance, 1, "largest instance")
        XCTAssertEqual(SubjectChooser.choose([salient, pose], frameCreature: 0)?.source, .animalPose)
        XCTAssertEqual(SubjectChooser.choose([salient], frameCreature: 0)?.source, .saliency)
        XCTAssertNil(SubjectChooser.choose([], frameCreature: 0))
    }

    func testClassificationKeepsSmallCandidatesAndIsBounded() {
        let tiny = SubjectCandidate(box: NormRect(x: 0.7, y: 0.7, width: 0.02, height: 0.02), area: 0.0004, source: .saliency)
        let duplicate = SubjectCandidate(box: NormRect(x: 0.7, y: 0.7, width: 0.021, height: 0.02), area: 0.00042, source: .foregroundInstance, instance: 3)
        let tooSmall = SubjectCandidate(box: NormRect(x: 0.1, y: 0.1, width: 0.01, height: 0.01), area: 0.0001, source: .saliency)
        let order = SubjectChooser.classificationOrder([roots, tiny, duplicate, tooSmall])
        XCTAssertEqual(order.count, 2, "the near-duplicate box and the unmeasurable one are left out")
        XCTAssertEqual(order.first?.source, .saliency, "salient boxes are classified first")
        let many = (0..<8).map { SubjectCandidate(box: NormRect(x: Double($0) * 0.12, y: 0, width: 0.1, height: 0.1), area: 0.01, source: .saliency) }
        XCTAssertEqual(SubjectChooser.classificationOrder(many).count, SubjectFocusConfig.standard.maxClassifiedCandidates)
        XCTAssertTrue(SubjectChooser.worthClassifying([roots, tiny], frameCreature: 0))
        XCTAssertFalse(SubjectChooser.worthClassifying([roots], frameCreature: 0), "one region and no creature: nothing to choose")
        XCTAssertTrue(SubjectChooser.worthClassifying([tiny], frameCreature: 0.2))
    }

    func testCreatureFromLabels() {
        let heron = SubjectCreature.from([SubjectLabel(identifier: "plant", confidence: 0.6), SubjectLabel(identifier: "heron", confidence: 0.4)])
        XCTAssertEqual(heron?.kind, .animal)
        XCTAssertEqual(heron?.noun, "bird")
        XCTAssertEqual(heron?.confidence ?? 0, 0.4, accuracy: 1e-9)
        XCTAssertEqual(SubjectCreature.from([SubjectLabel(identifier: "dog", confidence: 0.7)])?.noun, "animal")
        XCTAssertEqual(SubjectCreature.from([SubjectLabel(identifier: "people", confidence: 0.7)])?.kind, .person)
        XCTAssertNil(SubjectCreature.from([SubjectLabel(identifier: "plant", confidence: 0.9)]))
    }

    func testARegionCreatureDecidesTheKindOverTheScene() {
        var input = SubjectKindInputs()
        input.labels = [SubjectLabel(identifier: "plant", confidence: 0.8), SubjectLabel(identifier: "foliage", confidence: 0.7)]
        XCTAssertEqual(SubjectKindClassifier.decide(input).kind, .plant)
        input.regionCreature = SubjectCreature(kind: .animal, confidence: 0.4, noun: "bird")
        let decided = SubjectKindClassifier.decide(input)
        XCTAssertEqual(decided.kind, .animal)
        XCTAssertEqual(decided.source, .region)
        XCTAssertEqual(decided.noun, "bird")
        let burst = SubjectKindClassifier.burstKind([decided, decided, SubjectKindEvidence(kind: .animal, confidence: 0.6, source: .classifier)])
        XCTAssertEqual(burst?.noun, "bird", "an animal's noun is never turned into \"plant\"")
        XCTAssertEqual(SubjectWords(burst).subject, "the bird")
    }

    // MARK: Edge acuity on synthetic images

    /// Deterministic blocks of random grey (`block` px), values 0.2...0.8: crisp edges, no grain.
    private func blocks(width: Int, height: Int, block: Int, seed: UInt32) -> LumaImage {
        var state = seed
        let columns = width / block + 1, rows = height / block + 1
        var values = [Float](repeating: 0, count: columns * rows)
        for index in values.indices {
            state = state &* 1_664_525 &+ 1_013_904_223
            values[index] = 0.2 + 0.6 * Float(state >> 8) / Float(1 << 24)
        }
        var image = LumaImage(width: width, height: height)
        for y in 0..<height {
            for x in 0..<width { image[x, y] = values[(y / block) * columns + x / block] }
        }
        return image
    }

    /// Three passes of a (2r + 1) box blur, about a Gaussian of σ ≈ r.
    private func blurred(_ image: LumaImage, radius r: Int) -> LumaImage {
        var current = image
        for _ in 0..<3 {
            var horizontal = current
            for y in 0..<current.height {
                for x in 0..<current.width {
                    var sum: Float = 0
                    for dx in -r...r { sum += current[min(current.width - 1, max(0, x + dx)), y] }
                    horizontal[x, y] = sum / Float(2 * r + 1)
                }
            }
            var vertical = horizontal
            for y in 0..<current.height {
                for x in 0..<current.width {
                    var sum: Float = 0
                    for dy in -r...r { sum += horizontal[x, min(current.height - 1, max(0, y + dy))] }
                    vertical[x, y] = sum / Float(2 * r + 1)
                }
            }
            current = vertical
        }
        return current
    }

    private let width = 512, height = 384
    private let blobRadius = 45.0
    private var blobBox: NormRect {
        NormRect(x: 0.5 - blobRadius / Double(width), y: 0.5 - blobRadius / Double(height),
                 width: 2 * blobRadius / Double(width), height: 2 * blobRadius / Double(height))
    }

    /// A small round "subject" (about 3% of the frame) over a background; either may be blurred.
    private func scene(blurBackground: Bool, blurSubject: Bool) -> LumaImage {
        let background = blocks(width: width, height: height, block: 6, seed: 7)
        let subject = blocks(width: width, height: height, block: 9, seed: 99)
        let back = blurBackground ? blurred(background, radius: 4) : background
        let front = blurSubject ? blurred(subject, radius: 4) : subject
        var image = back
        for y in 0..<height {
            for x in 0..<width {
                let dx = Double(x) + 0.5 - Double(width) / 2, dy = Double(y) + 0.5 - Double(height) / 2
                if dx * dx + dy * dy <= blobRadius * blobRadius { image[x, y] = front[x, y] }
            }
        }
        return image
    }

    private func focus(_ image: LumaImage) -> SubjectFocusMeasure {
        let inner = blobRadius - 6  // the analyser also keeps a few pixels in from the outline
        let inside: (Double, Double) -> Bool = { x, y in
            let dx = (x - 0.5) * Double(self.width), dy = (y - 0.5) * Double(self.height)
            return dx * dx + dy * dy <= inner * inner
        }
        return MissedFocus.measure(image, inside: inside, box: blobBox)
    }

    /// A perfectly focused but smooth subject (a white egret's interior, smooth skin: a gentle ramp with no
    /// edges) next to crisp texture in the same focal plane: too little to judge, so never "missed focus".
    func testSmoothSubjectNextToCrispTextureIsNotMissedFocus() {
        var image = blocks(width: width, height: height, block: 6, seed: 7)
        for y in 0..<height {
            for x in 0..<width {
                let dx = Double(x) + 0.5 - Double(width) / 2, dy = Double(y) + 0.5 - Double(height) / 2
                if dx * dx + dy * dy <= blobRadius * blobRadius { image[x, y] = Float(0.75 + 0.1 * dx / blobRadius) }
            }
        }
        let measure = focus(image)
        XCTAssertGreaterThan(measure.elsewhere ?? 0, 0.9, "the texture next to it reads as crisp")
        XCTAssertNil(measure.subject, "no edges to judge: no verdict")
        XCTAssertFalse(MissedFocus.isMissed(measure))
    }

    func testSubjectWithoutStructureGetsNoVerdict() {
        let flat = EdgeAcuity.Result(acuity: 0.5, peak: 0.01, structure: 0.01)
        XCTAssertNil(MissedFocus.subjectAcuity(flat, noiseSigma: 0))
        let blurredButReal = EdgeAcuity.Result(acuity: 0.55, peak: 0.02, structure: 0.2)
        XCTAssertEqual(MissedFocus.subjectAcuity(blurredButReal, noiseSigma: 0), 0.55, "focus blur alone does not hide a subject")
        XCTAssertNil(MissedFocus.subjectAcuity(blurredButReal, noiseSigma: 0.11), "below 2 x the noise")
        XCTAssertNil(MissedFocus.subjectAcuity(EdgeAcuity.Result(acuity: 0.5, peak: 0.02), noiseSigma: 0), "no structure value: the coarse peak decides")
    }

    func testSoftSubjectOverSharpBackgroundIsMissedFocus() throws {
        let measure = focus(scene(blurBackground: false, blurSubject: true))
        let subject = try XCTUnwrap(measure.subject)
        let elsewhere = try XCTUnwrap(measure.elsewhere)
        XCTAssertGreaterThan(elsewhere, 0.9, "crisp blocks read as crisp")
        XCTAssertLessThan(subject, 0.75, "a blurred subject reads as soft")
        XCTAssertTrue(MissedFocus.isMissed(measure))
    }

    func testSharpSubjectOverBlurredBackgroundIsInFocus() throws {
        let measure = focus(scene(blurBackground: true, blurSubject: false))
        XCTAssertGreaterThan(try XCTUnwrap(measure.subject), 0.9)
        XCTAssertFalse(MissedFocus.isMissed(measure))
    }

    func testSharpSubjectOverSharpBackgroundIsInFocus() {
        XCTAssertFalse(MissedFocus.isMissed(focus(scene(blurBackground: false, blurSubject: false))))
    }

    func testAcuityDoesNotDependOnHowMuchTextureThereIs() throws {
        // Sparse crisp edges (one bar) and dense crisp texture both read as crisp.
        var sparse = LumaImage(width: 128, height: 128, fill: 0.3)
        for y in 0..<128 { for x in 60..<68 { sparse[x, y] = 0.7 } }
        let everywhere: (Double, Double) -> Bool = { _, _ in true }
        let bar = try XCTUnwrap(EdgeAcuity.measure(sparse, inside: everywhere, cells: 1).subject)
        let dense = try XCTUnwrap(EdgeAcuity.measure(blocks(width: 128, height: 128, block: 5, seed: 3), inside: everywhere, cells: 1).subject)
        XCTAssertGreaterThan(bar.acuity, 0.9)
        XCTAssertGreaterThan(dense.acuity, 0.9)
        let softBar = try XCTUnwrap(EdgeAcuity.measure(blurred(sparse, radius: 3), inside: everywhere, cells: 1).subject)
        XCTAssertLessThan(softBar.acuity, 0.75)
    }

    // MARK: The missed-focus rule

    func testMissedFocusRule() {
        XCTAssertTrue(MissedFocus.isMissed(SubjectFocusMeasure(subject: 0.6, elsewhere: 0.98)))
        XCTAssertFalse(MissedFocus.isMissed(SubjectFocusMeasure(subject: 0.9, elsewhere: 1)), "about as crisp: fine")
        XCTAssertFalse(MissedFocus.isMissed(SubjectFocusMeasure(subject: 0.55, elsewhere: 0.7)), "nothing is crisp: soft, not missed")
        XCTAssertFalse(MissedFocus.isMissed(SubjectFocusMeasure(subject: nil, elsewhere: 1)), "subject not measurable: no claim")
        XCTAssertFalse(MissedFocus.isMissed(SubjectFocusMeasure(subject: 0.5, elsewhere: nil)))
        XCTAssertFalse(MissedFocus.isMissed(nil))
        var scene = FrameAnalysis()
        scene.subjectMethod = .foregroundMask
        scene.subjectFocus = SubjectFocusMeasure(subject: 0.5, elsewhere: 1)
        XCTAssertTrue(MissedFocus.isMissed(scene, kind: .animal))
        XCTAssertFalse(MissedFocus.isMissed(scene, kind: .landscape), "scenes have no single subject")
        scene.subjectMethod = .centre
        XCTAssertFalse(MissedFocus.isMissed(scene, kind: .animal))
    }

    func testCellsOverlappingTheSubjectAreNotElsewhere() {
        let subject = NormRect(x: 0.3, y: 0.3, width: 0.1, height: 0.1)
        let outside = MissedFocus.cellsOutside(subject, cells: 4)
        XCTAssertFalse(outside.contains(5), "the cell holding the subject")
        XCTAssertEqual(outside.count, 15)
        // Weak edges (grain level) never count as a crisp area elsewhere.
        let cells: [EdgeAcuity.Result?] = (0..<16).map { _ in EdgeAcuity.Result(acuity: 1, peak: 0.01) }
        XCTAssertNil(MissedFocus.crispestElsewhere(cells, subject: subject, noiseSigma: 0))
        var strong = cells
        strong[15] = EdgeAcuity.Result(acuity: 0.95, peak: 0.2)
        XCTAssertEqual(MissedFocus.crispestElsewhere(strong, subject: subject, noiseSigma: 0)?.index, 15)
        XCTAssertNil(MissedFocus.crispestElsewhere(strong, subject: subject, noiseSigma: 0.05), "below 5 × the noise")
    }

    // MARK: Ranking and reasons

    private let birdKind = SubjectKindEvidence(kind: .animal, confidence: 0.6, source: .region, noun: "bird")

    private func frame(_ sharpness: Double, kind: SubjectKindEvidence?, subject: Double?, elsewhere: Double? = 1,
                       frameCreature: Double = 0, separation: Double = 2) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.55, y: 0.5, width: 0.15, height: 0.2)
        a.subjectArea = 0.03
        a.subjectSharpness = sharpness
        a.subjectMeanSharpness = sharpness
        a.frameSharpness = sharpness
        a.subjectAtFrameScale = sharpness * separation
        a.backgroundSharpness = sharpness
        a.meanLuma = 0.5
        a.kind = kind
        a.subjectFocus = SubjectFocusMeasure(subject: subject, elsewhere: elsewhere, frameCreature: frameCreature)
        return a
    }

    private func caption(_ rank: FrameRank?) -> String {
        guard let rank else { return "" }
        return CullExplainer.caption(why: rank.why, suggestion: rank.suggestion, decision: .undecided) ?? ""
    }

    func testEveryFrameMissedFocusKeepsOnlyTheLeastSoftWithAnHonestReason() {
        let ids = (0..<5).map { id("m\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            analyses[frameID] = frame(0.05 - Double(index) * 0.005, kind: birdKind, subject: 0.55)
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        XCTAssertEqual(ranks.values.filter { $0.suggestion == .best }.count, 0, "no Best pick praise")
        XCTAssertEqual(ranks.values.filter { $0.suggestion == .keep }.count, 1, "keep at most one")
        XCTAssertEqual(ranks[ids[0]]?.suggestion, .keep, "the least soft one")
        XCTAssertEqual(ranks.values.filter { $0.suggestion == .unusable }.count, 0, "the burst is not rejected as unusable")
        XCTAssertEqual(caption(ranks[ids[0]]), "The bird is soft in every frame; focus is on the background. This is the least soft of the 5 frames.")
        XCTAssertEqual(ranks[ids[3]]?.suggestion, .soft)
        XCTAssertEqual(caption(ranks[ids[3]]), "Focus is on the background, not the bird.")
        XCTAssertTrue(ranks[ids[3]]?.why.penalties.contains(.backgroundSharper) ?? false)
    }

    func testLargeAllMissedBurstStillKeepsOne() {
        let ids = (0..<38).map { id(String(format: "b%02d", $0)) }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            analyses[frameID] = frame(0.04 + Double(index % 7) * 0.001, kind: birdKind, subject: 0.6)
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        XCTAssertEqual(ranks.values.filter { $0.suggestion.suggestedDecision == .keep }.count, 1)
        XCTAssertEqual(ranks.values.filter { $0.suggestion.suggestedDecision == .reject }.count, 37)
    }

    func testAMissedFrameIsNeverTheBestPickWhenAnotherFrameIsInFocus() {
        let missed = id("missed"), sharp = id("sharp")
        let analyses = [missed: frame(0.06, kind: birdKind, subject: 0.55),  // sharper overall, but on the background
                        sharp: frame(0.04, kind: birdKind, subject: 0.97)]
        let ranks = CullRanker.rank(frameIDs: [missed, sharp], analyses: analyses, config: CullConfig())
        XCTAssertEqual(ranks[sharp]?.suggestion, .best)
        XCTAssertEqual(ranks[missed]?.suggestion, .soft)
        XCTAssertEqual(caption(ranks[missed]), "Focus is on the background, not the bird.")
        XCTAssertTrue(caption(ranks[sharp]).contains("on the bird"), caption(ranks[sharp]))
    }

    func testUnsurePlantIsNotNamedAndNoBackgroundBlurIsClaimed() {
        let unsure = SubjectKindEvidence(kind: .plant, confidence: 0.4, source: .classifier, noun: "plant")
        let ids = (0..<4).map { id("u\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            analyses[frameID] = frame(index == 0 ? 0.05 : 0.03, kind: unsure, subject: 0.95, separation: index == 0 ? 3 : 1.5)
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        let text = caption(ranks[ids[0]])
        XCTAssertTrue(text.hasPrefix("Sharpest overall of the 4 frames in this burst."), text)
        XCTAssertFalse(text.contains("plant"), text)
        XCTAssertFalse(text.contains("cleanest background blur"), text)
    }

    func testConfidentPlantWithABirdInTheFrameIsNotNamed() {
        let plant = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "plant")
        let ids = (0..<3).map { id("c\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            analyses[frameID] = frame(index == 0 ? 0.05 : 0.03, kind: plant, subject: 0.95, frameCreature: 0.3,
                                      separation: index == 0 ? 3 : 1.5)
        }
        let text = caption(CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())[ids[0]])
        XCTAssertTrue(text.hasPrefix("Sharpest overall of the 3 frames in this burst."), text)
    }

    func testConfidentPlantKeepsItsWording() {
        let flower = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "flower")
        let ids = (0..<3).map { id("f\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            analyses[frameID] = frame(index == 0 ? 0.05 : 0.03, kind: flower, subject: 0.95, separation: index == 0 ? 3 : 1.5)
        }
        let text = caption(CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())[ids[0]])
        XCTAssertTrue(text.hasPrefix("Sharpest on the flower of the 3 frames in this burst, with the cleanest background blur."), text)
    }

    func testMissedFrameNeverGetsTheCleanestBackgroundBlur() {
        let flower = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "flower")
        let ids = (0..<3).map { id("s\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            analyses[frameID] = frame(0.05, kind: flower, subject: index == 0 ? 0.5 : 0.95, separation: index == 0 ? 5 : 1.5)
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        XCTAssertFalse(ranks[ids[0]]?.why.kind?.cleanestSeparation ?? true)
    }

    // MARK: Intentional motion blur needs a moving subject and streaks

    private func regions(source: CullHeadSource, restAniso: Double) -> CullRegionSharpness {
        CullRegionSharpness(headBox: NormRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1), headSource: source, head: 0.3,
                            rest: 0.08, headAnisotropy: 0.1, restAnisotropy: restAniso, backgroundAnisotropy: 0.1)
    }

    func testSharpAndSoftMixInsideABackgroundRegionIsNotIntentionalMotion() {
        let config = CullBlurConfig()
        // Roots and water at different distances: a sharp patch and a soft rest, no streaks.
        var mixed = CullBlurInputs(regions: regions(source: .sharpestPatch, restAniso: 0.12), subjectSharpness: 0.1, burstBestHead: 0.3)
        XCTAssertEqual(CullBlurJudge.classify(mixed, config: config).kind, .none)
        // Even with streaks, not on a plant (or an unsure kind).
        let plant = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier)
        mixed.regions = regions(source: .sharpestPatch, restAniso: 0.6)
        mixed.movingSubject = CullBlurJudge.movingSubject(plant, config: SubjectKindConfig())
        XCTAssertEqual(CullBlurJudge.classify(mixed, config: config).kind, .none)
        XCTAssertFalse(CullBlurJudge.movingSubject(SubjectKindEvidence(kind: .unknown, confidence: 0, source: .none), config: SubjectKindConfig()))
        XCTAssertFalse(CullBlurJudge.movingSubject(SubjectKindEvidence(kind: .animal, confidence: 0.3, source: .classifier), config: SubjectKindConfig()),
                       "an unsure animal: stay silent")
        // A confident animal with streaked wings: still intentional.
        let animal = SubjectKindEvidence(kind: .animal, confidence: 0.8, source: .classifier)
        let wings = CullBlurInputs(regions: regions(source: .eyeSpot, restAniso: 0.6), subjectSharpness: 0.1, burstBestHead: 0.3,
                                   movingSubject: CullBlurJudge.movingSubject(animal, config: SubjectKindConfig()))
        XCTAssertEqual(CullBlurJudge.classify(wings, config: config).kind, .partMotion)
        // A soft rest without streaks is not motion, even on an animal.
        var still = wings
        still.regions = regions(source: .eyeSpot, restAniso: 0.12)
        XCTAssertEqual(CullBlurJudge.classify(still, config: config).kind, .none)
        let car = SubjectKindEvidence(kind: .object, confidence: 0.7, source: .classifier, labels: [SubjectLabel(identifier: "car", confidence: 0.7)])
        XCTAssertTrue(CullBlurJudge.movingSubject(car, config: SubjectKindConfig()))
    }

    func testPlantBurstWithMixedSharpnessGetsNoMotionBlurLabel() {
        let plant = SubjectKindEvidence(kind: .plant, confidence: 0.9, source: .classifier, noun: "plant")
        let ids = (0..<6).map { id("r\($0)") }
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, frameID) in ids.enumerated() {
            var a = frame(0.05 - Double(index) * 0.004, kind: plant, subject: 0.95)
            a.areaRegions = regions(source: .sharpestPatch, restAniso: 0.5)
            a.regions = a.areaRegions
            analyses[frameID] = a
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        XCTAssertTrue(ranks.values.allSatisfy { $0.why.blur?.kind != .partMotion })
        XCTAssertFalse(caption(ranks[ids[0]]).contains("motion blur"), caption(ranks[ids[0]]))
    }

    // MARK: Best Photos

    func testBestPhotosDoesNotFavourAMissedFocusFrame() {
        let missed = frame(0.08, kind: birdKind, subject: 0.5)
        let assessed = OnDeviceSignalsAssessor().assess(BestFrameContext(id: id("x"), analysis: missed, eye: nil, blur: nil, kind: birdKind),
                                                        config: CullConfig())
        XCTAssertEqual(assessed.signals[.sharpness], 0)
        XCTAssertEqual(assessed.signals[.subject], 0)
        let fine = frame(0.08, kind: birdKind, subject: 0.97)
        let assessedFine = OnDeviceSignalsAssessor().assess(BestFrameContext(id: id("y"), analysis: fine, eye: nil, blur: nil, kind: birdKind),
                                                            config: CullConfig())
        XCTAssertEqual(assessedFine.signals[.sharpness] ?? 0, 0.08, accuracy: 1e-9)
    }
}
