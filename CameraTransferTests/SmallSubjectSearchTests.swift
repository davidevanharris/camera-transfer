import XCTest
@testable import CameraTransfer

/// The second look for small moving subjects (SmallSubjectSearch.swift), the honest fallback, the second-look
/// wording and the panning rule. Synthetic frames only, generated here.
final class SmallSubjectSearchTests: XCTestCase {
    // MARK: Synthetic frames

    /// A static textured background (trees and a building: smooth bands plus fine texture), 160 × 120.
    private func background(width: Int = 160, height: Int = 120, offsetX: Int = 0, offsetY: Int = 0) -> [Float] {
        var pixels = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let sx = Double(x + offsetX), sy = Double(y + offsetY)
                var v = 0.5 + 0.2 * sin(sx * 0.21) * cos(sy * 0.17) + 0.1 * sin(sx * 0.9 + sy * 0.3)
                if Int(sx) % 40 < 3 { v += 0.15 }  // building edges
                pixels[y * width + x] = Float(min(1, max(0, v)))
            }
        }
        return pixels
    }

    private func frame(_ pixels: [Float], width: Int = 160, height: Int = 120) -> LumaImage {
        LumaImage(width: width, height: height, pixels: pixels)
    }

    /// Draws a dark blob (a small bird: ~7% × 5% of the frame) with its top-left at (x, y).
    private func withBlob(_ pixels: [Float], x: Int, y: Int, w: Int = 11, h: Int = 6, width: Int = 160) -> [Float] {
        var copy = pixels
        for dy in 0..<h {
            for dx in 0..<w {
                let px = x + dx, py = y + dy
                guard px >= 0, py >= 0, px < width, py < copy.count / width else { continue }
                copy[py * width + px] = 0.05
            }
        }
        return copy
    }

    /// A burst: static background, a dark blob crossing it 6 px per frame.
    private func movingBlobBurst(frames: Int = 8) -> (frames: [LumaImage], boxes: [NormRect]) {
        let base = background()
        var images: [LumaImage] = []
        var boxes: [NormRect] = []
        for index in 0..<frames {
            let x = 20 + index * 6, y = 40 + index
            images.append(frame(withBlob(base, x: x, y: y)))
            boxes.append(NormRect(x: Double(x) / 160, y: Double(y) / 120, width: 11.0 / 160, height: 6.0 / 120))
        }
        return (images, boxes)
    }

    // MARK: Motion

    func testMotionFindsSmallBlobMovingOverStaticBackground() {
        let burst = movingBlobBurst()
        let motion = MotionSubjectFinder.burst(burst.frames)
        XCTAssertTrue(motion.found)
        XCTAssertNil(motion.boxes.first ?? nil, "the first frame has one neighbour: carried over later")
        XCTAssertNil(motion.boxes.last ?? nil)
        var matched = 0
        for index in 1..<(burst.frames.count - 1) {
            guard let box = motion.boxes[index] else { continue }
            XCTAssertLessThan(box.centreDistance(to: burst.boxes[index]), 0.05, "frame \(index): box on the blob")
            XCTAssertLessThan(box.area, 0.02)
            matched += 1
        }
        XCTAssertGreaterThanOrEqual(matched, 5)
    }

    func testRealPanStaysQuiet() {
        // The camera follows: everything shifts by 3 px a frame, nothing moves on its own.
        let images = (0..<8).map { frame(background(offsetX: $0 * 3)) }
        let motion = MotionSubjectFinder.burst(images)
        XCTAssertFalse(motion.found)
        XCTAssertFalse(motion.movement)
    }

    func testFoliageFlickerAndNoiseStayQuiet() {
        // Wind in the leaves: a fifth of the frame changes from frame to frame.
        var seed: UInt64 = 42
        func random() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / Float(1 << 24)
        }
        let base = background()
        let images: [LumaImage] = (0..<8).map { _ in
            frame(base.map { value in random() < 0.2 ? min(1, max(0, value + (random() - 0.5) * 0.6)) : value })
        }
        XCTAssertFalse(MotionSubjectFinder.burst(images).found)
    }

    func testLeafFlickeringInOnePlaceIsNotATrack() {
        let base = background()
        let images = (0..<8).map { index in frame(index % 2 == 0 ? withBlob(base, x: 80, y: 60) : base) }
        XCTAssertFalse(MotionSubjectFinder.burst(images).found, "no travel: not a subject")
    }

    func testShiftFindsCameraMovement() {
        let a = frame(background())
        let b = frame(background(offsetX: 4, offsetY: -2))
        let found = MotionSubjectFinder.shift(a, b, maxShift: 8)
        XCTAssertEqual(found.dx, -4)
        XCTAssertEqual(found.dy, 2)
        XCTAssertLessThan(found.residual, 0.01)
    }

    func testTrackDropsOutliers() {
        let step = { (i: Int) in NormRect(x: 0.1 + Double(i) * 0.05, y: 0.4, width: 0.05, height: 0.04) }
        var boxes: [NormRect?] = (0..<7).map { step($0) }
        boxes[3] = NormRect(x: 0.9, y: 0.9, width: 0.05, height: 0.04)  // a flicker elsewhere
        let track = MotionSubjectFinder.track(boxes)
        XCTAssertNil(track[3] ?? nil)
        XCTAssertEqual(track.compactMap { $0 }.count, 6)
    }

    // MARK: Carry-over

    func testCarryOverInterpolatesBetweenNeighbours() {
        let a = NormRect(x: 0.1, y: 0.4, width: 0.06, height: 0.04)
        let b = NormRect(x: 0.3, y: 0.4, width: 0.06, height: 0.04)
        let filled = SubjectCarryOver.fill([.init(box: a, source: .tiles), nil, nil, nil, .init(box: b, source: .motion)])
        XCTAssertEqual(filled[0]?.source, .tiles)
        XCTAssertEqual(filled[4]?.source, .motion)
        XCTAssertEqual(filled[2]?.source, .carried)
        XCTAssertEqual(filled[2]?.box.x ?? 0, 0.2, accuracy: 1e-9)
    }

    func testCarryOverExtrapolatesAFewFramesOnly() {
        let boxes: [SubjectCarryOver.Box?] = [nil, nil, nil, .init(box: NormRect(x: 0.3, y: 0.4, width: 0.05, height: 0.04), source: .motion),
                                               .init(box: NormRect(x: 0.35, y: 0.4, width: 0.05, height: 0.04), source: .motion)]
        let filled = SubjectCarryOver.fill(boxes)
        XCTAssertNil(filled[0], "three frames before the first box: too far")
        XCTAssertEqual(filled[1]?.source, .carried)
        XCTAssertEqual(filled[2]?.source, .carried)
        // Moved back along its motion (0.05 per frame).
        XCTAssertLessThan(filled[2]!.box.midX, 0.325 + 1e-9)
    }

    func testCarryOverRefusesImplausibleJumps() {
        let a = NormRect(x: 0.0, y: 0.0, width: 0.05, height: 0.05)
        let b = NormRect(x: 0.9, y: 0.9, width: 0.05, height: 0.05)
        let filled = SubjectCarryOver.fill([.init(box: a, source: .tiles), nil, .init(box: b, source: .tiles)])
        XCTAssertNotEqual(filled[1]?.box.midX ?? 0, 0.475, "no box halfway across the frame in one frame")
    }

    // MARK: Tiles

    func testGridCoversTheFrameWithOverlap() {
        let tiles = SmallSubjectTiles.grid(columns: 3, rows: 2, overlap: 0.2)
        XCTAssertEqual(tiles.count, 6)
        for tile in tiles {
            XCTAssertGreaterThanOrEqual(tile.x, -1e-9)
            XCTAssertLessThanOrEqual(tile.x + tile.width, 1 + 1e-9)
            XCTAssertLessThanOrEqual(tile.y + tile.height, 1 + 1e-9)
        }
        // Every point of the frame is in some tile.
        for gx in stride(from: 0.0, through: 1.0, by: 0.05) {
            for gy in stride(from: 0.0, through: 1.0, by: 0.05) {
                XCTAssertTrue(tiles.contains { gx >= $0.x - 1e-9 && gx <= $0.x + $0.width + 1e-9 && gy >= $0.y - 1e-9 && gy <= $0.y + $0.height + 1e-9 })
            }
        }
        XCTAssertGreaterThan(tiles[0].x + tiles[0].width, tiles[1].x, "neighbours overlap")
    }

    func testFocusRegionHoldsTheBoxAndStaysInside() {
        let box = NormRect(x: 0.95, y: 0.02, width: 0.04, height: 0.03)
        let region = SmallSubjectTiles.focusRegion(around: box, imageWidth: 2048, imageHeight: 1536)
        XCTAssertLessThanOrEqual(region.x + region.width, 1 + 1e-9)
        XCTAssertGreaterThanOrEqual(region.y, 0)
        XCTAssertLessThanOrEqual(region.x, box.x)
        XCTAssertGreaterThanOrEqual(region.x + region.width, box.x + box.width - 1e-9)
        // Square in pixels, much smaller than the frame (the bird is several times larger in the model's input).
        XCTAssertEqual(region.width * 2048, region.height * 1536, accuracy: 1)
        XCTAssertLessThan(region.width, 0.3)
    }

    func testMergeKeepsSureDetectionsOnceAndDropsWeakOnes() {
        let box = NormRect(x: 0.40, y: 0.40, width: 0.06, height: 0.04)
        let shifted = NormRect(x: 0.405, y: 0.40, width: 0.06, height: 0.04)
        let sure = SubjectDetection(box: box, kind: .animal, score: 0.6, source: .animalModel, label: "bird")
        let again = SubjectDetection(box: shifted, kind: .animal, score: 0.5, source: .animalModel, label: "bird")
        let weak = SubjectDetection(box: NormRect(x: 0.1, y: 0.1, width: 0.05, height: 0.05), kind: .animal, score: 0.3, source: .animalModel, label: "bird")
        let merged = SmallSubjectTiles.merge([[sure, weak], [again]], minimumScore: SmallSubjectTiles.gridMinimumScore)
        XCTAssertEqual(merged, [sure])
    }

    // MARK: Combining and qualifying

    func testCombineNamesTheSubjectForEveryFrameAndCarriesOver() {
        let bird = SubjectDetection(box: NormRect(x: 0.4, y: 0.4, width: 0.06, height: 0.04), kind: .animal, score: 0.5,
                                    source: .animalModel, label: "bird")
        let motion: [NormRect?] = [nil, NormRect(x: 0.3, y: 0.4, width: 0.06, height: 0.04), nil, nil, nil]
        let hints = SmallSubjectSearch.combine(count: 5, detections: [2: bird], motion: motion)
        XCTAssertEqual(hints[2]?.source, .tiles)
        XCTAssertEqual(hints[1]?.source, .motion)
        XCTAssertEqual(hints[0]?.source, .carried)
        XCTAssertEqual(hints[3]?.source, .carried)
        XCTAssertEqual(hints[1]?.creature?.noun, "bird")
    }

    func testQualifiesOnlyBurstsWithNothingLivingFound() {
        var scene = FrameAnalysis()
        scene.subjectMethod = .saliency
        scene.kind = SubjectKindEvidence(kind: .architecture, confidence: 0.7, source: .classifier)
        XCTAssertTrue(SmallSubjectSearch.qualifies([scene, scene, scene]))
        XCTAssertFalse(SmallSubjectSearch.qualifies([scene, scene]), "too short")
        var bird = scene
        bird.subjectMethod = .detector
        bird.kind = SubjectKindEvidence(kind: .animal, confidence: 0.8, source: .region, noun: "bird")
        XCTAssertTrue(SmallSubjectSearch.qualifies([scene, bird, scene]), "frames without the subject are filled in from it")
        XCTAssertFalse(SmallSubjectSearch.qualifies([bird, bird, bird]), "every frame found its subject: unchanged")
        XCTAssertTrue(SmallSubjectSearch.hasOwnSubject(bird))
        XCTAssertEqual(SmallSubjectSearch.anchor(bird)?.label, "bird")
        XCTAssertNil(SmallSubjectSearch.anchor(scene))
        var animal = scene
        animal.kind = SubjectKindEvidence(kind: .animal, confidence: 0.8, source: .classifier)
        XCTAssertFalse(SmallSubjectSearch.qualifies([animal, animal, animal]), "an animal region in every frame")
        var face = scene
        face.faceCount = 1
        XCTAssertFalse(SmallSubjectSearch.qualifies([scene, face, scene]))
        let searched = SmallSubjectSearch.mark(scene, source: nil, burstFound: false, movement: false)
        XCTAssertFalse(SmallSubjectSearch.qualifies([searched, searched, searched]), "searched once per version")
    }

    /// A frame whose own detector box is at `box` with `score`.
    private func detected(_ box: NormRect, score: Double) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectMethod = .detector
        a.subjectBox = box
        a.kind = SubjectKindEvidence(kind: .animal, confidence: score, source: .region, noun: "bird")
        var focus = SubjectFocusMeasure()
        focus.creature = SubjectCreature(kind: .animal, confidence: score, noun: "bird")
        a.subjectFocus = focus
        return a
    }

    private func flight(_ i: Int) -> NormRect { NormRect(x: 0.1 + 0.06 * Double(i), y: 0.3, width: 0.06, height: 0.04) }
    private let leaves = NormRect(x: 0.7, y: 0.75, width: 0.08, height: 0.06)

    func testWeakDetectionsEverywhereAreLookedAtAgain() {
        let weak = (0..<6).map { _ in detected(leaves, score: 0.3) }
        XCTAssertTrue(SmallSubjectSearch.qualifies(weak), "weak finds on the same leaves in every frame")
        let sure = (0..<6).map { detected(flight($0), score: 0.9) }
        XCTAssertFalse(SmallSubjectSearch.qualifies(sure), "sure and consistent: unchanged")
    }

    func testAnchorPlanReplacesWeakBoxesOffTheMovingSubject() {
        // Frames 0–2 found the bird; 3–5 found leaves (weakly); motion follows the bird in 1–4.
        let frames = (0..<6).map { $0 < 3 ? detected(flight($0), score: 0.6) : detected(leaves, score: 0.3) }
        let motion: [NormRect?] = (0..<6).map { (1...4).contains($0) ? flight($0) : nil }
        let plan = SmallSubjectSearch.anchorPlan(frames, motion: motion)
        XCTAssertEqual(Set(plan.anchors.keys), [0, 1, 2])
        XCTAssertEqual(plan.replace, [3, 4, 5], "frame 5 has no motion box: compared with the carried track")
    }

    func testAnchorPlanKeepsSureBoxesElsewhere() {
        // A perched bird found surely in every frame while another bird flies across: the perched one stays.
        let frames = (0..<6).map { _ in detected(leaves, score: 0.9) }
        let motion: [NormRect?] = (0..<6).map { (1...4).contains($0) ? flight($0) : nil }
        let plan = SmallSubjectSearch.anchorPlan(frames, motion: motion)
        XCTAssertTrue(plan.replace.isEmpty)
        XCTAssertTrue(plan.anchors.isEmpty, "not on the moving subject: not carried to other frames either")
    }

    func testAgreesNeedsSimilarSize() {
        let bird = NormRect(x: 0.40, y: 0.40, width: 0.05, height: 0.04)
        XCTAssertTrue(SmallSubjectSearch.agrees(bird, NormRect(x: 0.42, y: 0.41, width: 0.05, height: 0.04)))
        XCTAssertFalse(SmallSubjectSearch.agrees(bird, NormRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6)), "a whole tree around the bird")
    }

    func testCloserLookHoldsBackWhenHotOrShortOfMemory() {
        XCTAssertTrue(SmallSubjectRefresher.allowsCloserLook(thermal: .nominal, availableMB: nil, secondsSinceWarning: nil))
        XCTAssertFalse(SmallSubjectRefresher.allowsCloserLook(thermal: .serious, availableMB: nil, secondsSinceWarning: nil))
        XCTAssertFalse(SmallSubjectRefresher.allowsCloserLook(thermal: .nominal, availableMB: 500, secondsSinceWarning: nil))
        XCTAssertFalse(SmallSubjectRefresher.allowsCloserLook(thermal: .nominal, availableMB: 3000, secondsSinceWarning: 2))
    }

    // MARK: Ranking and words

    private let config = CullConfig()
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(n)") }

    /// A frame of a static scene where nothing was found.
    private func sceneFrame(_ detail: Double, method: SubjectMethod = .saliency, searched: SecondLook? = nil) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectMethod = method
        a.subjectBox = NormRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        a.subjectArea = 0.25
        a.subjectSharpness = detail
        a.meanLuma = 0.45
        a.kind = SubjectKindEvidence(kind: .architecture, confidence: 0.6, source: .classifier)
        var scene = SceneMeasures()
        scene.frameDetail = detail
        a.scene = scene
        a.secondLook = searched
        return a
    }

    private func rank(_ frames: [FrameAnalysis]) -> [CullContentID: FrameRank] {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, value) in frames.enumerated() { analyses[id(index)] = value }
        return CullRanker.rank(frameIDs: frames.indices.map(id), analyses: analyses, config: config)
    }

    func testNothingFoundAfterSearchIsNotAConfidentBestPick() {
        let searched = SecondLook(source: nil, burstFound: false, movement: true)
        let ranks = rank([sceneFrame(1.0, searched: searched), sceneFrame(0.8, searched: searched), sceneFrame(0.7, searched: searched)])
        XCTAssertFalse(ranks.values.contains { $0.suggestion == .best }, "no Best pick when nothing could be judged")
        let top = ranks[id(0)]!
        XCTAssertEqual(top.suggestion, .keep)
        XCTAssertTrue(top.why.noSubjectSearched)
        let text = CullExplainer.pickExplanation(top.why, suggestion: top.suggestion)
        XCTAssertTrue(text.hasPrefix("No subject was found in this burst, so the frames were compared across the whole frame"), text)
        XCTAssertFalse(text.contains("Best"))
        XCTAssertFalse(text.lowercased().contains("panning"))
    }

    func testStillLandscapeKeepsItsSceneJudgement() {
        // Searched, nothing moved: a real scene burst stays as it was.
        let searched = SecondLook(source: nil, burstFound: false, movement: false)
        let ranks = rank([sceneFrame(1.0, searched: searched), sceneFrame(0.8, searched: searched), sceneFrame(0.7, searched: searched)])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertFalse(ranks[id(0)]!.why.noSubjectSearched)
    }

    func testStillSceneWithNoSubjectAnywhereKeepsItsBestPick() {
        let searched = SecondLook(source: nil, burstFound: false, movement: false)
        let frames = [1.0, 0.8, 0.7].map { sceneFrame($0, method: .centre, searched: searched) }
        XCTAssertEqual(rank(frames)[id(0)]?.suggestion, .best, "a flat landscape with no subject is still a landscape")
    }

    func testNoSubjectAnywhereInANonSceneBurstFallsBack() {
        let searched = SecondLook(source: nil, burstFound: false, movement: false)
        let frames: [FrameAnalysis] = [1.0, 0.8, 0.7].map {
            var a = sceneFrame($0, method: .centre, searched: searched)
            a.kind = SubjectKindEvidence(kind: .unknown, confidence: 0, source: .none)
            return a
        }
        let ranks = rank(frames)
        XCTAssertEqual(ranks[id(0)]?.suggestion, .keep)
        XCTAssertTrue(ranks[id(0)]!.why.noSubjectSearched)
    }

    func testNotSearchedYetIsUnchanged() {
        let ranks = rank([sceneFrame(1.0), sceneFrame(0.8), sceneFrame(0.7)])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
    }

    func testTrackedSubjectIsJudgedOnTheSubjectNotTheScene() {
        // Frame 2 has the sharpest scene; frame 1 the sharpest tracked subject.
        func tracked(_ subject: Double, scene: Double, source: SecondLook.Source) -> FrameAnalysis {
            var a = sceneFrame(scene, method: .burstTrack, searched: SecondLook(source: source, burstFound: true, movement: true))
            a.subjectSharpness = subject
            a.subjectBox = NormRect(x: 0.4, y: 0.4, width: 0.07, height: 0.05)
            a.subjectArea = 0.0035
            return a
        }
        let ranks = rank([tracked(0.5, scene: 0.9, source: .carried), tracked(1.0, scene: 0.8, source: .motion), tracked(0.6, scene: 1.0, source: .tiles)])
        XCTAssertEqual(ranks[id(1)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(1)]?.sharpnessRank, 1)
        let why = ranks[id(1)]!.why
        XCTAssertEqual(why.secondLook, .motion)
        let text = CullExplainer.pickExplanation(why, suggestion: .best)
        XCTAssertFalse(text.contains("across the frame"), text)
        XCTAssertTrue(text.contains("found by its movement"), text)
    }

    func testSecondLookWording() {
        XCTAssertEqual(CullExplainer.secondLookSentence(.tiles, noun: "bird"), "The bird is small in the frame and was found on a closer look.")
        XCTAssertTrue(CullExplainer.secondLookSentence(.carried, noun: "bird").contains("less certain"))
    }

    // MARK: Panning

    private func regions(background streak: Double) -> CullRegionSharpness {
        CullRegionSharpness(headBox: NormRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1), headSource: .sharpestPatch, head: 0.3,
                            rest: 0.3, headAnisotropy: 0.1, restAnisotropy: 0.1, backgroundAnisotropy: streak)
    }

    func testPanningNeedsAMovingSubject() {
        // A sharp building (directional lines) chosen as the "subject" of a scene: not a pan.
        let building = CullBlurInputs(regions: regions(background: 0.6), subjectSharpness: 0.3, subjectAtFrameScale: 0.4,
                                      backgroundSharpness: 0.1, movingSubject: false)
        XCTAssertEqual(CullBlurJudge.classify(building, config: CullBlurConfig()).kind, .none)
    }

    func testPanningNeedsASubject() {
        let none = CullBlurInputs(regions: regions(background: 0.6), subjectSharpness: 0.3, subjectAtFrameScale: 0.4,
                                  backgroundSharpness: 0.1, subjectFound: false)
        XCTAssertEqual(CullBlurJudge.classify(none, config: CullBlurConfig()).kind, .none)
    }

    func testPanningNeedsTheBackgroundMoreStreakedThanTheSubject() {
        let blurredSubject = CullBlurInputs(regions: regions(background: 0.5), subjectSharpness: 0.3, subjectAtFrameScale: 0.4,
                                            backgroundSharpness: 0.1, subjectAnisotropy: 0.45)
        XCTAssertEqual(CullBlurJudge.classify(blurredSubject, config: CullBlurConfig()).kind, .none)
        let realPan = CullBlurInputs(regions: regions(background: 0.6), subjectSharpness: 0.3, subjectAtFrameScale: 0.4,
                                     backgroundSharpness: 0.1, subjectAnisotropy: 0.15)
        XCTAssertEqual(CullBlurJudge.classify(realPan, config: CullBlurConfig()).kind, .panning)
    }
}
