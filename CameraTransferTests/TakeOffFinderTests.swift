import XCTest
@testable import CameraTransfer

/// Synthetic bursts only. The thresholds are untuned on real bursts; these pin the intended behaviour.
final class TakeOffFinderTests: XCTestCase {
    private let gap = 0.05   // 20 fps, Pro Capture style

    private func box(_ x: Double, _ y: Double, _ side: Double = 0.1) -> NormRect {
        NormRect(x: x, y: y, width: side, height: side)
    }

    /// A tiny deterministic wobble, as the analyser's boxes have on a still subject.
    private func wobble(_ i: Int) -> Double { 0.002 * sin(Double(i) * 1.7) }

    private func frames(_ boxes: [NormRect?], gap: Double? = nil) -> [TakeOffFrame] {
        let step = gap ?? self.gap
        return boxes.enumerated().map { TakeOffFrame(time: 100 + Double($0.offset) * step, box: $0.element) }
    }

    /// Perched for `perched` frames, then flying up and right, faster each frame.
    private func perchedThenLeaving(perched: Int = 23, total: Int = 60) -> [NormRect?] {
        (0..<total).map { i in
            if i < perched { return box(0.4 + wobble(i), 0.4 + wobble(i + 3)) }
            let t = Double(i - perched + 1)
            return box(min(0.85, 0.4 + 0.06 * t * t), max(0.02, 0.4 - 0.03 * t))
        }
    }

    func testPerchedThenLeavingFindsTheFirstMovingFrame() throws {
        let result = try XCTUnwrap(TakeOffFinder.find(frames: frames(perchedThenLeaving())))
        XCTAssertEqual(result.index, 23)
        XCTAssertGreaterThanOrEqual(result.confidence, 0.5)
        XCTAssertLessThanOrEqual(result.confidence, 1)
    }

    func testSubjectLeavingTheFrameStillCounts() throws {
        var boxes = perchedThenLeaving(perched: 30, total: 40)
        for i in 32..<40 { boxes[i] = nil }
        let result = try XCTUnwrap(TakeOffFinder.find(frames: frames(boxes)))
        XCTAssertEqual(result.index, 30)
    }

    func testWingsOpeningIsASharpSizeChange() throws {
        let boxes: [NormRect?] = (0..<30).map { i in
            i < 15 ? box(0.45 + wobble(i), 0.45, 0.1) : box(0.42, 0.42, 0.16)
        }
        let result = try XCTUnwrap(TakeOffFinder.find(frames: frames(boxes)))
        XCTAssertEqual(result.index, 15)
    }

    func testSteadyFlightHasNoTakeOff() {
        let boxes: [NormRect?] = (0..<40).map { i in box(0.05 + 0.02 * Double(i), 0.4) }
        XCTAssertNil(TakeOffFinder.find(frames: frames(boxes)))
    }

    func testStillSubjectHasNoTakeOff() {
        let boxes: [NormRect?] = (0..<40).map { i in box(0.4 + wobble(i), 0.4 + wobble(i + 1)) }
        XCTAssertNil(TakeOffFinder.find(frames: frames(boxes)))
    }

    func testNoSubjectHasNoTakeOff() {
        XCTAssertNil(TakeOffFinder.find(frames: frames(Array(repeating: nil, count: 40))))
    }

    func testJitteryBoxesHaveNoTakeOff() {
        // A box that jumps around by a third of its size every frame: nothing was ever still.
        let offsets = [0.0, 0.035, -0.02, 0.03, -0.035, 0.01, 0.04, -0.03]
        let boxes: [NormRect?] = (0..<48).map { i in
            box(0.4 + offsets[i % offsets.count], 0.4 + offsets[(i + 3) % offsets.count])
        }
        XCTAssertNil(TakeOffFinder.find(frames: frames(boxes)))
    }

    func testOneFrameGlitchOnAStillSubjectIsIgnored() {
        var boxes: [NormRect?] = (0..<40).map { i in box(0.4 + wobble(i), 0.4) }
        boxes[20] = box(0.5, 0.4)
        XCTAssertNil(TakeOffFinder.find(frames: frames(boxes)))
    }

    func testShortBurstIsIgnored() {
        XCTAssertNil(TakeOffFinder.find(frames: frames(perchedThenLeaving(perched: 5, total: 10))))
    }

    func testSlowBurstIsIgnored() {
        XCTAssertNil(TakeOffFinder.find(frames: frames(perchedThenLeaving(), gap: 1.0)))
    }

    func testMissingCaptureTimesGiveNoAnswer() {
        var input = frames(perchedThenLeaving())
        input[10].time = nil
        XCTAssertNil(TakeOffFinder.find(frames: input))
    }

    func testChangeOnTheLastFramesIsTooLittleToTell() {
        // The burst ends one frame after the jump: could be a glitch.
        let boxes = perchedThenLeaving(perched: 28, total: 30)
        XCTAssertNil(TakeOffFinder.find(frames: frames(boxes)))
    }

    func testCentreFallbackIsNotASubject() {
        var analysis = FrameAnalysis()
        analysis.subjectMethod = .centre
        XCTAssertNil(TakeOffFrame(item: nil, analysis: analysis).box)
        analysis.subjectMethod = .foregroundMask
        analysis.subjectBox = box(0.3, 0.3)
        XCTAssertEqual(TakeOffFrame(item: nil, analysis: analysis).box, box(0.3, 0.3))
        XCTAssertNil(TakeOffFrame(item: nil, analysis: nil).box)
    }

    func testKeepRangeIsClampedToTheBurst() {
        XCTAssertEqual(TakeOffFinder.keepRange(around: 22, count: 60), 19...27)
        XCTAssertEqual(TakeOffFinder.keepRange(around: 1, count: 60), 0...6)
        XCTAssertEqual(TakeOffFinder.keepRange(around: 58, count: 60), 55...59)
        XCTAssertNil(TakeOffFinder.keepRange(around: 60, count: 60))
    }

    func testWording() {
        XCTAssertEqual(TakeOffWording.title(index: 22, count: 60), "Take-off · frame 23 of 60")
        XCTAssertEqual(TakeOffWording.keepButton(index: 22, count: 60), "Keep 3 Before and 5 After")
        XCTAssertEqual(TakeOffWording.keepButton(index: 1, count: 60), "Keep 1 Before and 5 After")
        XCTAssertEqual(TakeOffWording.keepButton(index: 59, count: 60), "Keep 3 Before")
        XCTAssertEqual(TakeOffWording.keptMessage(frames: 9), "Kept 9 frames around the take-off")
    }
    // MARK: Edge cases added in review

    func testWordingAtTheEdgesOfTheBurst() {
        XCTAssertEqual(TakeOffWording.keepButton(index: 0, count: 1), "Keep This Frame")
        XCTAssertEqual(TakeOffWording.keepButton(index: 0, count: 60), "Keep 5 After")
        XCTAssertNil(TakeOffWording.keepButton(index: 5, count: 0))
        XCTAssertEqual(TakeOffWording.keptMessage(frames: 1), "Kept 1 frame at the take-off")
    }

    func testKeepRangeRejectsBadInput() {
        XCTAssertNil(TakeOffFinder.keepRange(around: 0, count: 0))
        XCTAssertNil(TakeOffFinder.keepRange(around: -1, count: 10))
        XCTAssertEqual(TakeOffFinder.keepRange(around: 0, count: 1), 0...0)
    }

    func testTimesGoingBackwardsGiveNoAnswer() {
        var input = frames(perchedThenLeaving())
        input[30].time = 0
        XCTAssertNil(TakeOffFinder.find(frames: input))
    }

    func testAllInOneSecondWithoutFractionsIsAFastBurst() throws {
        // Every gap is 0 even though the frames claim sub-second times: taken as one second of evenly spaced frames.
        let result = try XCTUnwrap(TakeOffFinder.find(frames: frames(perchedThenLeaving(), gap: 0)))
        XCTAssertEqual(result.index, 23)
    }

    // MARK: Whole-second capture times (no SubSecTimeOriginal)

    /// Frames at `fps` whose times are cut to the whole second, as a file without sub-second EXIF gives them.
    /// `offset` shifts the start inside the first second, so the first and last seconds are partial.
    private func wholeSecondFrames(_ boxes: [NormRect?], fps: Double, offset: Double = 0) -> [TakeOffFrame] {
        boxes.enumerated().map { index, box in
            TakeOffFrame(time: (100 + offset + Double(index) / fps).rounded(.down), box: box, hasSubsecond: false)
        }
    }

    func testWholeSecondTimesStillFindTheTakeOff() throws {
        let result = try XCTUnwrap(TakeOffFinder.find(frames: wholeSecondFrames(perchedThenLeaving(), fps: 20)))
        XCTAssertEqual(result.index, 23)
    }

    func testWholeSecondTimesWithPartialFirstAndLastSeconds() throws {
        let input = wholeSecondFrames(perchedThenLeaving(), fps: 20, offset: 0.65)
        let result = try XCTUnwrap(TakeOffFinder.find(frames: input))
        XCTAssertEqual(result.index, 23)
    }

    func testSlowBurstWithWholeSecondTimesIsIgnored() {
        // One frame a second: the rate estimate is 1 fps, not a fast burst.
        XCTAssertNil(TakeOffFinder.find(frames: wholeSecondFrames(perchedThenLeaving(), fps: 1)))
        // Two a second is still not under the half-second gate.
        XCTAssertNil(TakeOffFinder.find(frames: wholeSecondFrames(perchedThenLeaving(), fps: 2)))
    }

    func testWholeSecondGapsComeFromFramesPerSecond() throws {
        // Seconds 100 (3 frames, partial), 101 (10), 102 (10), then a pause to 105 (2, partial).
        let seconds = Array(repeating: 100.0, count: 3) + Array(repeating: 101.0, count: 10)
            + Array(repeating: 102.0, count: 10) + Array(repeating: 105.0, count: 2)
        let input = seconds.map { TakeOffFrame(time: $0, box: nil, hasSubsecond: false) }
        let gaps = try XCTUnwrap(TakeOffFinder.stepGaps(input))
        XCTAssertEqual(gaps.count, input.count - 1)
        XCTAssertEqual(gaps[0], 0.1, accuracy: 1e-9)          // within a second
        XCTAssertEqual(gaps[2], 0.1, accuracy: 1e-9)          // into the next second
        XCTAssertEqual(gaps[22], 2.1, accuracy: 1e-9)         // 102 -> 105: a pause of over a second
        XCTAssertGreaterThan(gaps[22], TakeOffFinder.Thresholds.maxStepGap)
    }

    func testPauseInWholeSecondTimesIsNotMeasuredAsATakeOff() {
        // Perched, then a two-second pause, then the subject is elsewhere: the jump spans the pause, so no answer.
        var input = wholeSecondFrames(Array(repeating: box(0.4, 0.4), count: 40), fps: 20)
        for i in 30..<40 { input[i].box = box(0.7, 0.4) }
        // Control: without the pause the same jump is a take-off.
        XCTAssertEqual(TakeOffFinder.find(frames: input)?.index, 30)
        for i in 30..<40 { input[i].time = (input[i].time ?? 0) + 3 }
        XCTAssertNil(TakeOffFinder.find(frames: input))
    }

    func testRealSubSecondGapsAreKept() throws {
        let input = [0.0, 0.05, 0.12, 0.2].map { TakeOffFrame(time: 100 + $0, box: nil, hasSubsecond: true) }
        let gaps = try XCTUnwrap(TakeOffFinder.stepGaps(input))
        XCTAssertEqual(gaps[0], 0.05, accuracy: 1e-9)
        XCTAssertEqual(gaps[1], 0.07, accuracy: 1e-9)
        XCTAssertEqual(gaps[2], 0.08, accuracy: 1e-9)
    }

    func testWholeSecondTimesGoingBackwardsGiveNoAnswer() {
        let input = [101.0, 100.0, 100.0].map { TakeOffFrame(time: $0, box: nil, hasSubsecond: false) }
        XCTAssertNil(TakeOffFinder.stepGaps(input))
    }

    func testItemWithoutSubsecondMarksTheFrame() {
        XCTAssertFalse(TakeOffFrame(item: nil, analysis: nil).hasSubsecond)
    }

    func testAFewMissingBoxesWhilePerchedStillFindTheTakeOff() throws {
        var boxes = perchedThenLeaving()
        boxes[5] = nil
        boxes[6] = nil
        let result = try XCTUnwrap(TakeOffFinder.find(frames: frames(boxes)))
        XCTAssertEqual(result.index, 23)
        XCTAssertGreaterThanOrEqual(result.confidence, 0.5)
    }

    func testMismatchedItemsAndAnalysesGiveNoAnswer() {
        XCTAssertNil(TakeOffFinder.find(items: [nil, nil], analyses: [nil]))
    }

    func testMemoRunsTheFinderOnlyWhenTheBurstOrItsAnalysesChange() {
        let memo = TakeOffFinderMemo()
        let ids = (0..<3).map { CullContentID(rawValue: "F|T\($0)") }
        let answer = TakeOffFinder.Result(index: 1, confidence: 0.8)
        let key = TakeOffFinderMemo.Key(frames: ids, analysed: 2)
        XCTAssertEqual(memo.result(for: key) { answer }, answer)
        XCTAssertEqual(memo.result(for: key) { nil }, answer)          // held: not run again
        XCTAssertEqual(memo.computeCount, 1)
        XCTAssertNil(memo.result(for: TakeOffFinderMemo.Key(frames: ids, analysed: 3)) { nil })
        XCTAssertEqual(memo.computeCount, 2)
        XCTAssertNil(memo.result(for: TakeOffFinderMemo.Key(frames: ids, analysed: 3)) { answer })  // a held nil too
        XCTAssertEqual(memo.computeCount, 2)
        XCTAssertEqual(memo.result(for: TakeOffFinderMemo.Key(frames: Array(ids.prefix(2)), analysed: 3)) { answer }, answer)
        XCTAssertEqual(memo.computeCount, 3)
    }
}
