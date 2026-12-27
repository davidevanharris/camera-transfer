import XCTest
@testable import CameraTransfer

final class CullPeopleTests: XCTestCase {
    private let config = CullConfig()
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "g\(n)") }

    private func face(_ x: Double, smile: Bool, closed: Bool = false, quality: Double = 0.6, sharpness: Double = 1) -> CullFace {
        CullFace(box: NormRect(x: x, y: 0.3, width: 0.1, height: 0.12), quality: quality, smiling: smile,
                 eyeClosed: closed, eyeAspect: closed ? 0.05 : 0.3, sharpness: sharpness)
    }

    func testEyesOpenRules() {
        XCTAssertEqual(CullPeopleScoring.eyesOpen(CullFace(box: .centre, eyeClosed: true, eyeAspect: 0.3), config: config), false, "blink flag wins")
        XCTAssertEqual(CullPeopleScoring.eyesOpen(CullFace(box: .centre, eyeAspect: 0.3), config: config), true)
        XCTAssertEqual(CullPeopleScoring.eyesOpen(CullFace(box: .centre, eyeAspect: 0.05), config: config), false)
        XCTAssertNil(CullPeopleScoring.eyesOpen(CullFace(box: .centre, eyeAspect: 0.15), config: config))
        XCTAssertNil(CullPeopleScoring.eyesOpen(CullFace(box: .centre), config: config))
    }

    func testFlatteringIsTheDocumentedMix() {
        let best = CullPeopleScoring.flattering(face(0.1, smile: true, quality: 1), relativeSharpness: 1, config: config)
        XCTAssertEqual(best, 1, accuracy: 1e-9)
        let closed = CullPeopleScoring.flattering(face(0.1, smile: true, closed: true, quality: 1), relativeSharpness: 1, config: config)
        XCTAssertEqual(closed, 0.7, accuracy: 1e-9, "eyes weigh 0.3")
        let noSmile = CullPeopleScoring.flattering(face(0.1, smile: false, quality: 1), relativeSharpness: 1, config: config)
        XCTAssertEqual(noSmile, 0.8, accuracy: 1e-9, "smile weighs 0.2")
    }

    func testGroupFrameWithMostSmilingOpenEyesWins() {
        // Same sharpness; frame 1 has 4 of 5 smiling with eyes open, frame 0 only 2.
        var analyses: [CullContentID: FrameAnalysis] = [:]
        let groups: [[CullFace]] = [
            [face(0.1, smile: true), face(0.3, smile: true), face(0.5, smile: false), face(0.7, smile: true, closed: true), face(0.9, smile: false)],
            [face(0.1, smile: true), face(0.3, smile: true), face(0.5, smile: true), face(0.7, smile: true), face(0.9, smile: false)]
        ]
        for (index, faces) in groups.enumerated() {
            var a = FrameAnalysis()
            a.subjectSharpness = index == 0 ? 1.0 : 0.95
            a.subjectMethod = .foregroundMask
            a.meanLuma = 0.45
            a.faces = faces
            a.faceCount = faces.count
            analyses[id(index)] = a
        }
        let ranks = CullRanker.rank(frameIDs: [id(0), id(1)], analyses: analyses, config: config)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .best)
        let people = ranks[id(1)]?.why.people
        XCTAssertEqual(people?.faces, 5)
        XCTAssertEqual(people?.smilingEyesOpen, 4)
        XCTAssertEqual(people?.bestInBurst, 4)
        // Five people: judged as a group (GroupPeople.swift). Head pose was not measured on these synthetic
        // faces (like an older analysis), so they are judged on smiles and eyes and the words do not claim
        // looking at the camera.
        XCTAssertEqual(people?.group?.reference, 5)
        XCTAssertEqual(people?.group?.allGood, 4)
        XCTAssertEqual(people?.group?.lookingKnown, false)
        let caption = CullExplainer.caption(why: ranks[id(1)]!.why, suggestion: .best, decision: .undecided) ?? ""
        XCTAssertTrue(caption.hasSuffix("4 of 5 smiling with eyes open."), caption)
        XCTAssertTrue((1...2).contains(CullExplainer.sentenceCount(caption)), caption)
        let reason = CullExplainer.caption(why: ranks[id(0)]!.why, suggestion: .soft, decision: .undecided)
        XCTAssertEqual(reason, "1 person blinking; another frame has fewer.")
    }

    func testNoFacesNoEffect() {
        XCTAssertTrue(CullPeopleScoring.bonuses([id(0): [], id(1): []], frameCount: 2, config: config).isEmpty)
        // Faces in only one frame of four (a passer-by in a wildlife burst): ignored.
        XCTAssertTrue(CullPeopleScoring.bonuses([id(0): [face(0.1, smile: true)], id(1): [], id(2): [], id(3): []],
                                                frameCount: 4, config: config).isEmpty)
    }

    func testSentences() {
        XCTAssertEqual(CullPeopleScoring.sentence(CullPeopleWhy(faces: 5, smilingEyesOpen: 3, bestInBurst: 4, mostFlattering: false)),
                       "3 of 5 people smiling with eyes open.")
        XCTAssertNil(CullPeopleScoring.sentence(CullPeopleWhy(faces: 5, smilingEyesOpen: 0, bestInBurst: 0, mostFlattering: false)))
        XCTAssertEqual(CullPeopleScoring.sentence(CullPeopleWhy(faces: 1, smilingEyesOpen: 1, bestInBurst: 1, mostFlattering: true)),
                       "Most flattering face in this burst (by face quality, open eyes, smile and sharpness).")
    }

    // MARK: Composite planning (experimental)

    func testCompositePlanTakesEachPersonFromTheirBestFrame() throws {
        let base = [face(0.1, smile: true), face(0.5, smile: false), face(0.8, smile: true, closed: true)]
        let other = [face(0.105, smile: true), face(0.505, smile: true), face(0.805, smile: true, closed: true)]
        let third = [face(0.1, smile: false), face(0.5, smile: false), face(0.8, smile: true)]
        let result = GroupComposite.plan(base: id(0), faces: [id(0): base, id(1): other, id(2): third],
                                         offsets: [id(1): (-0.005, 0), id(2): (0, 0)], config: config)
        let plan = try result.get()
        XCTAssertEqual(plan.replacements.map(\.baseFace), [1, 2])
        XCTAssertEqual(plan.replacements.map(\.sourceFrame), [id(1), id(2)])
        XCTAssertEqual(plan.frameCount, 3)
        XCTAssertEqual(GroupComposite.filename(base: "P1", frames: plan.frameCount), "P1 Composite of 3 frames.jpg")
    }

    func testCompositeRefusals() {
        let base = [face(0.1, smile: true), face(0.5, smile: false)]
        func plan(_ other: [CullFace], offset: (Double, Double)) -> GroupComposite.Refusal? {
            if case .failure(let refusal) = GroupComposite.plan(base: id(0), faces: [id(0): base, id(1): other],
                                                                 offsets: [id(1): (offset.0, offset.1)], config: config) {
                return refusal
            }
            return nil
        }
        XCTAssertEqual(plan([face(0.1, smile: true), face(0.5, smile: true)], offset: (0.1, 0)), .unstableFraming(id(1)))
        XCTAssertEqual(plan([face(0.1, smile: true)], offset: (0, 0)), .facesDoNotMatch(id(1)))
        XCTAssertEqual(plan([face(0.1, smile: true), face(0.5, smile: false)], offset: (0, 0)), .nothingToImprove)
        XCTAssertEqual(GroupComposite.plan(base: id(0), faces: [id(0): base], offsets: [:], config: config).failureValue, .notEnoughFrames)
    }

    func testMaskGeometry() {
        let region = GroupComposite.blendRegion(NormRect(x: 0.4, y: 0.4, width: 0.1, height: 0.1))
        XCTAssertEqual(region.x, 0.375, accuracy: 1e-9)
        XCTAssertEqual(region.height, 0.17, accuracy: 1e-9)
        XCTAssertEqual(GroupComposite.maskAlpha(x: region.midX, y: region.midY, region: region), 1)
        XCTAssertEqual(GroupComposite.maskAlpha(x: region.x, y: region.midY, region: region), 0)
        XCTAssertEqual(GroupComposite.maskAlpha(x: region.x + 0.015, y: region.midY, region: region), 0.5, accuracy: 1e-9)
        XCTAssertEqual(GroupComposite.maskAlpha(x: 0, y: 0, region: region), 0)
        XCTAssertEqual(GroupComposite.blendRegion(NormRect(x: 0, y: 0, width: 0.1, height: 0.1)).x, 0, "clamped")
    }
}

private extension Result {
    var failureValue: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
