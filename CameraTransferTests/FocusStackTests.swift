import XCTest
@testable import CameraTransfer

final class FocusStackTests: XCTestCase {
    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "s\(n)") }

    /// A grid sharp in one cell (row-major index), soft elsewhere.
    private func grid(sharpAt cell: Int) -> [Double] {
        (0..<9).map { $0 == cell ? 10 : 1 }
    }

    private func frame(_ n: Int,
                       time: Double? = nil,
                       distance: Double? = nil,
                       exposure: Double = 1.0 / 250,
                       size: (Int, Int) = (5000, 3750),
                       grid: [Double]? = nil,
                       centre: NormPoint = NormPoint(x: 0.5, y: 0.5),
                       print: [Float] = [1, 0.1, 0]) -> FocusStackFrame {
        FocusStackFrame(id: id(n),
                        time: time ?? Double(n) * 0.2,
                        shot: CullShotInfo(exposureTime: exposure, fNumber: 8, iso: 200, focalLength: 60,
                                           subjectDistance: distance, pixelWidth: size.0, pixelHeight: size.1),
                        focusGrid: grid,
                        subjectCentre: centre,
                        featurePrint: FeaturePrintMath.quantize(print))
    }

    // MARK: Metadata

    func testFocusDistanceStepsWithStackedResult() throws {
        var frames = (0..<5).map { frame($0, distance: 0.3 + Double($0) * 0.05) }
        // The in-camera result: last, slightly cropped, no focus distance.
        frames.append(frame(5, time: 1.5, size: (4800, 3600)))
        let set = try XCTUnwrap(FocusStackDetector.detect(frames.shuffled()))
        XCTAssertEqual(set.evidence, .metadata)
        XCTAssertEqual(set.sources, (0..<5).map(id))
        XCTAssertEqual(set.result, id(5))
        XCTAssertTrue(set.resultCertain)
        XCTAssertEqual(set.count, 6)
    }

    func testNotAStackWhenExposureChangesOrDistanceIsNotMonotonic() {
        let exposureBracket = (0..<4).map { frame($0, distance: 0.3 + Double($0) * 0.05, exposure: 1.0 / Double(250 << $0)) }
        XCTAssertNil(FocusStackDetector.detect(exposureBracket))
        let wobble = [0.3, 0.5, 0.4, 0.6].enumerated().map { frame($0.offset, distance: $0.element) }
        XCTAssertNil(FocusStackDetector.detect(wobble), "no steady grid either")
        let slow = (0..<4).map { frame($0, time: Double($0) * 5, distance: 0.3 + Double($0) * 0.05) }
        XCTAssertNil(FocusStackDetector.detect(slow), "too far apart in time")
        XCTAssertNil(FocusStackDetector.detect([frame(0, distance: 0.3), frame(1, distance: 0.4)]), "too short")
    }

    // MARK: Heuristic

    func testSharpRegionMovingThroughAStillFrameLooksLikeAStack() throws {
        // Bottom row -> middle -> top: focus moving from near to far, same framing.
        let frames = [6, 7, 4, 1].enumerated().map { frame($0.offset, grid: grid(sharpAt: $0.element)) }
        let set = try XCTUnwrap(FocusStackDetector.detect(frames))
        XCTAssertEqual(set.evidence, .heuristic)
        XCTAssertNil(set.result)
    }

    func testABirdBurstIsNotAStack() {
        // Focus stays on the bird (same cell).
        let still = (0..<6).map { frame($0, grid: grid(sharpAt: 4)) }
        XCTAssertNil(FocusStackDetector.detect(still))
        // A flying bird: the sharp region moves, but so does the subject.
        let flight = [3, 4, 5].enumerated().map { frame($0.offset, grid: grid(sharpAt: $0.element),
                                                        centre: NormPoint(x: 0.2 + 0.3 * Double($0.offset), y: 0.5)) }
        XCTAssertNil(FocusStackDetector.detect(flight))
        // Different framing (feature prints far apart).
        let reframed = [6, 4, 1].enumerated().map { frame($0.offset, grid: grid(sharpAt: $0.element),
                                                         print: $0.offset == 1 ? [0, 0, 1] : [1, 0.1, 0]) }
        XCTAssertNil(FocusStackDetector.detect(reframed))
    }

    func testProbableResultIsEvenlySharpAndLast() throws {
        var frames = [6, 7, 4, 1].enumerated().map { frame($0.offset, grid: grid(sharpAt: $0.element)) }
        frames.append(frame(4, grid: [Double](repeating: 9, count: 9)))
        let set = try XCTUnwrap(FocusStackDetector.detect(frames))
        XCTAssertEqual(set.result, id(4))
        XCTAssertFalse(set.resultCertain, "a guess, labelled as probable")
    }

    func testManualStack() {
        let set = FocusStackDetector.manual([frame(1), frame(0)])
        XCTAssertEqual(set.sources, [id(0), id(1)])
        XCTAssertEqual(set.evidence, .manual)
        XCTAssertNil(set.result)
    }

    func testCentroid() throws {
        let top = try XCTUnwrap(FocusStackDetector.centroid(grid(sharpAt: 1)))
        XCTAssertEqual(top.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(top.y, 1.0 / 6, accuracy: 1e-9)
        XCTAssertNil(FocusStackDetector.centroid([Double](repeating: 3, count: 9)), "evenly sharp: no centre")
        XCTAssertEqual(FocusStackDetector.spread([Double](repeating: 3, count: 9)), 1)
    }

    // MARK: Decisions and explanations

    private var set: FocusStackSet {
        FocusStackSet(sources: [id(0), id(1), id(2)], result: id(3), resultCertain: true, evidence: .metadata)
    }

    func testKeepAll() {
        let s = FocusStackDecider.suggestions(set, option: .keepAll, bestSource: id(1))
        XCTAssertEqual(s, [id(0): .keep, id(1): .best, id(2): .keep, id(3): .best])
        XCTAssertTrue(s.values.allSatisfy { $0.suggestedDecision == .keep })
    }

    func testResultAndBest() {
        let s = FocusStackDecider.suggestions(set, option: .resultAndBest, bestSource: id(1))
        XCTAssertEqual(s, [id(0): .stackExtra, id(1): .best, id(2): .stackExtra, id(3): .best])
        XCTAssertEqual(CullSuggestion.stackExtra.suggestedDecision, .reject, "set aside: rejects stay non-destructive")
        var noResult = set
        noResult.result = nil
        let only = FocusStackDecider.suggestions(noResult, option: .resultAndBest, bestSource: id(2))
        XCTAssertEqual(only.filter { $0.value == .best }.map(\.key), [id(2)])
    }

    func testStackExplanations() {
        func text(_ frame: Int, _ option: FocusStackOption, _ suggestion: CullSuggestion, set: FocusStackSet? = nil) -> String {
            let stackSet = set ?? self.set
            let why = CullWhy(stack: FocusStackDecider.why(for: id(frame), in: stackSet, option: option, bestSource: id(1)))
            return CullExplainer.caption(why: why, suggestion: suggestion, decision: .undecided) ?? ""
        }
        XCTAssertEqual(text(3, .resultAndBest, .best),
                       "Stacked result of a focus stack of 4 frames (focus distance steps in the metadata). Only the stacked result and the best source frame are kept.")
        XCTAssertEqual(text(1, .keepAll, .best),
                       "Best source frame (sharpest on the subject) of a focus stack of 4 frames (focus distance steps in the metadata). All source frames and the stacked result are kept.")
        XCTAssertEqual(text(0, .resultAndBest, .stackExtra),
                       "Other source frame of a focus stack (only the stacked result and the best source frame are kept).")
        var guessed = set
        guessed.evidence = .heuristic
        guessed.resultCertain = false
        XCTAssertTrue(text(3, .keepAll, .best, set: guessed).hasPrefix("Probably the stacked result"))
        XCTAssertTrue(text(3, .keepAll, .best, set: guessed).contains("looks like a focus stack"))
        var noResult = set
        noResult.result = nil
        XCTAssertTrue(text(1, .resultAndBest, .best, set: noResult).hasSuffix("No stacked result was found, so only the best source frame is kept."))
        for option in FocusStackOption.allCases {
            for frame in 0..<4 {
                let value = text(frame, option, frame == 1 || frame == 3 ? .best : .keep)
                XCTAssertTrue((1...2).contains(CullExplainer.sentenceCount(value)), value)
            }
        }
    }

    func testRankingPicksTheBestSourceByTheUsualMeasures() {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, sharpness) in [0.5, 1.0, 0.7, 0.9].enumerated() {
            var a = FrameAnalysis()
            a.subjectSharpness = sharpness
            a.subjectMethod = .foregroundMask
            a.meanLuma = 0.45
            analyses[id(index)] = a
        }
        let ranks = CullRanker.rank(frameIDs: (0..<4).map(id), analyses: analyses, config: CullConfig())
        let applied = FocusStackRanking.apply(set, option: .resultAndBest, ranks: ranks, analyses: analyses, failed: [], config: CullConfig())
        XCTAssertEqual(applied[id(1)]?.suggestion, .best, "sharpest source")
        XCTAssertEqual(applied[id(3)]?.suggestion, .best, "stacked result, though softer than source 1")
        XCTAssertEqual(applied[id(0)]?.suggestion, .stackExtra)
        XCTAssertEqual(applied[id(2)]?.suggestion, .stackExtra)
        XCTAssertEqual(applied[id(3)]?.why.stack?.isResult, true)
    }

    func testStackEditsAndOldStoreFormat() throws {
        var edits = BurstEdits()
        edits.setStack(true, for: id(0))
        XCTAssertTrue(edits.forceStack.contains(id(0)))
        edits.setStack(false, for: id(0))
        XCTAssertEqual(edits.forceStack, [])
        XCTAssertTrue(edits.forceNormal.contains(id(0)))
        edits.setStack(nil, for: id(0))
        XCTAssertEqual(edits, BurstEdits())
        edits.stackOptions[id(0)] = .resultAndBest
        let data = try JSONEncoder().encode(edits)
        XCTAssertEqual(try JSONDecoder().decode(BurstEdits.self, from: data), edits)
        let old = try JSONDecoder().decode(BurstEdits.self, from: Data(#"{"joinBefore":[{"rawValue":"a"}],"breakBefore":[]}"#.utf8))
        XCTAssertEqual(old.joinBefore, [CullContentID(rawValue: "a")])
        XCTAssertEqual(old.stackOptions, [:])
    }
}
