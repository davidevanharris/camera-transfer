import XCTest
@testable import CameraTransfer

final class CullExplainerTests: XCTestCase {
    private func pick(_ why: CullWhy, _ suggestion: CullSuggestion = .best, decision: CullDecision = .undecided) -> String {
        CullExplainer.caption(why: why, suggestion: suggestion, decision: decision) ?? ""
    }

    private func assertOneOrTwoSentences(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text.hasSuffix("."), "ends as a sentence: \(text)", file: file, line: line)
        XCTAssertTrue((1...2).contains(CullExplainer.sentenceCount(text)), "1-2 sentences: \(text)", file: file, line: line)
        XCTAssertEqual(text.first.map { String($0) }, text.first.map { String($0).uppercased() }, file: file, line: line)
    }

    func testSharpestPickWithOpenEyeAndDuplicates() {
        let text = pick(CullWhy(burstSize: 14, sharpnessRank: 1, relativeSharpness: 1, eye: .open, similarSofter: 2))
        XCTAssertEqual(text, "Sharpest on the subject of the 14 frames in this burst, and the eye is open. 2 similar frames were slightly softer.")
        assertOneOrTwoSentences(text)
    }

    func testOpenEyeChosenOverSharperClosedFrames() {
        let text = pick(CullWhy(burstSize: 8, sharpnessRank: 3, relativeSharpness: 0.91, eye: .open, sharperWithClosedEye: 2))
        XCTAssertTrue(text.hasPrefix("91% as sharp on the subject as the sharpest of the 8 frames in this burst"), text)
        XCTAssertTrue(text.contains("the eye is open while the 2 sharper frames have the eye closed"), text)
        assertOneOrTwoSentences(text)
    }

    func testUncertainEyeIsNeverDescribed() {
        for eye in [EyeState.uncertain, nil] {
            let text = pick(CullWhy(burstSize: 5, sharpnessRank: 1, relativeSharpness: 1, eye: eye))
            XCTAssertFalse(text.lowercased().contains("eye"), text)
            assertOneOrTwoSentences(text)
        }
    }

    func testEveryCombinationStaysWithinTwoSentences() {
        for size in [1, 2, 30] {
            for rank in [1, 2] where rank <= size {
                for eye in [EyeState.open, .closed, .uncertain, nil] {
                    for penalties in [[], [CullPenalty.cutOff], [.motionBlur, .smallPreview]] {
                        for similar in [0, 1, 3] {
                            for suggestion in [CullSuggestion.best, .keep] {
                                var why = CullWhy(burstSize: size, sharpnessRank: rank, relativeSharpness: rank == 1 ? 1 : 0.8,
                                                  eye: eye, similarSofter: similar, penalties: penalties)
                                why.noSubject = similar == 3
                                assertOneOrTwoSentences(pick(why, suggestion))
                            }
                        }
                    }
                }
            }
        }
    }

    func testSingleFrameAndNoSubject() {
        XCTAssertEqual(pick(CullWhy(burstSize: 1)), "The only frame of this moment, and nothing in it measured as unusable.")
        let text = pick(CullWhy(burstSize: 4, sharpnessRank: 1, noSubject: true))
        XCTAssertTrue(text.contains("in the centre of the frame (no subject was found)"), text)
    }

    func testUserOverrides() {
        let why = CullWhy(burstSize: 6, sharpnessRank: 4, relativeSharpness: 0.5)
        XCTAssertEqual(CullExplainer.caption(why: why, suggestion: .soft, decision: .keep), "Picked by you.")
        XCTAssertEqual(CullExplainer.caption(why: why, suggestion: .best, decision: .reject), "Rejected by you.")
        // Agreeing with the suggestion keeps the machine explanation.
        XCTAssertTrue(CullExplainer.caption(why: why, suggestion: .best, decision: .keep)?.contains("50% as sharp") ?? false)
    }

    func testRejectReasonsAreShort() {
        let pickID = CullContentID(rawValue: "p")
        func reason(_ why: CullWhy, _ suggestion: CullSuggestion) -> String? {
            CullExplainer.caption(why: why, suggestion: suggestion, decision: .undecided) { $0 == pickID ? "P1010007" : nil }
        }
        XCTAssertEqual(reason(CullWhy(penalties: [.eyeClosed]), .nearDuplicate), "Eye closed.")
        XCTAssertEqual(reason(CullWhy(duplicateOf: pickID), .nearDuplicate), "Near-duplicate of P1010007, slightly softer.")
        XCTAssertEqual(reason(CullWhy(relativeToPick: 0.62), .soft), "Softer than the pick (62% of its sharpness).")
        XCTAssertEqual(reason(CullWhy(penalties: [.motionBlur]), .soft), "Possible motion blur.")
        XCTAssertEqual(reason(CullWhy(unusable: "Almost black"), .unusable), "Almost black.")
        XCTAssertNil(reason(CullWhy(), .pending))
        XCTAssertNil(reason(CullWhy(), .failed))
        for text in [reason(CullWhy(duplicateOf: pickID), .nearDuplicate), reason(CullWhy(relativeToPick: 0.62), .soft)] {
            XCTAssertEqual(CullExplainer.sentenceCount(text ?? ""), 1)
        }
    }

    /// End to end: the ranker's facts produce a matching sentence.
    func testRankerFeedsTheExplanation() {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        let ids = (0..<3).map { CullContentID(rawValue: "r\($0)") }
        for (index, sharpness) in [1.0, 0.98, 0.4].enumerated() {
            var a = FrameAnalysis()
            a.subjectSharpness = sharpness
            a.subjectMethod = .foregroundMask
            a.subjectArea = 0.1
            a.meanLuma = 0.45
            a.featurePrint = FeaturePrintMath.quantize(index == 2 ? [0, 0, 1] : [1, 0.1, 0])
            analyses[ids[index]] = a
        }
        let ranks = CullRanker.rank(frameIDs: ids, analyses: analyses, config: CullConfig())
        let best = ranks[ids[0]]!
        XCTAssertEqual(best.suggestion, .best)
        XCTAssertEqual(best.why.similarSofter, 1)
        XCTAssertEqual(CullExplainer.caption(why: best.why, suggestion: best.suggestion, decision: .undecided),
                       "Sharpest on the subject of the 3 frames in this burst. One similar frame was slightly softer.")
        let duplicate = ranks[ids[1]]!
        XCTAssertEqual(duplicate.suggestion, .nearDuplicate)
        XCTAssertEqual(duplicate.why.duplicateOf, ids[0])
        let soft = ranks[ids[2]]!
        XCTAssertEqual(soft.suggestion, .soft)
        XCTAssertEqual(CullExplainer.caption(why: soft.why, suggestion: soft.suggestion, decision: .undecided),
                       "Softer than the pick (40% of its sharpness).")
    }
}
