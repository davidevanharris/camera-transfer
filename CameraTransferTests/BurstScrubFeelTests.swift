import XCTest
@testable import CameraTransfer

/// Feeling the best frame while scrubbing a burst: which frame changes get the firmer bump.
final class BurstScrubFeelTests: XCTestCase {
    private func bump(from: Int?, to: Int, count: Int = 10, marks: Set<Int>,
                      sinceFirm: Double? = nil) -> BurstScrubFeel.Bump {
        BurstScrubFeel.bump(from: from, to: to, count: count, secondsSinceLastFirm: sinceFirm,
                            isMark: { marks.contains($0) })
    }

    func testOneStepOntoAMarkIsFirmAndRingsIt() {
        XCTAssertEqual(bump(from: 3, to: 4, marks: [4]), .firm(ring: 4))
        XCTAssertEqual(bump(from: 5, to: 4, marks: [4]), .firm(ring: 4), "scrubbing back onto it too")
    }

    func testOrdinaryFramesTick() {
        XCTAssertEqual(bump(from: 3, to: 4, marks: [7]), .tick)
        XCTAssertEqual(bump(from: 3, to: 4, marks: []), .tick)
    }

    func testLeavingAMarkIsATick() {
        XCTAssertEqual(bump(from: 4, to: 5, marks: [4]), .tick, "only arriving at or passing a mark bumps")
        XCTAssertEqual(bump(from: 4, to: 3, marks: [4]), .tick)
    }

    func testSmallJumpThatSkipsAMarkStillBumpsOnce() {
        // A quick drag from 2 to 4 skips frame 3: the pick was passed, so one firm bump, ringing frame 3.
        XCTAssertEqual(bump(from: 2, to: 4, marks: [3]), .firm(ring: 3))
        XCTAssertEqual(bump(from: 6, to: 4, marks: [5]), .firm(ring: 5))
    }

    func testTwoMarksPassedAtOnceRingTheOneLandedNearest() {
        XCTAssertEqual(bump(from: 1, to: 4, marks: [2, 4]), .firm(ring: 4))
        XCTAssertEqual(bump(from: 1, to: 4, marks: [2, 3]), .firm(ring: 3))
        XCTAssertEqual(bump(from: 7, to: 4, marks: [4, 6]), .firm(ring: 4))
        XCTAssertEqual(bump(from: 7, to: 4, marks: [5, 6]), .firm(ring: 5))
    }

    func testBigJumpsNeverBump() {
        XCTAssertEqual(BurstScrubFeel.maxStepForFirm, 3)
        XCTAssertEqual(bump(from: 1, to: 4, marks: [4]), .firm(ring: 4), "three frames is still a scrub")
        XCTAssertEqual(bump(from: 0, to: 4, marks: [4]), .tick, "four frames at once is a fling")
        XCTAssertEqual(bump(from: 9, to: 0, marks: [0, 5]), .tick)
    }

    func testFirmBumpsTooCloseTogetherBecomeTicks() {
        XCTAssertEqual(bump(from: 3, to: 4, marks: [4], sinceFirm: 0.05), .tick)
        XCTAssertEqual(bump(from: 3, to: 4, marks: [4], sinceFirm: 0.149), .tick)
        XCTAssertEqual(bump(from: 3, to: 4, marks: [4], sinceFirm: 0.15), .firm(ring: 4))
        XCTAssertEqual(bump(from: 3, to: 4, marks: [4], sinceFirm: 2), .firm(ring: 4))
    }

    func testFingerJitterAtAMarkDoesNotBuzz() {
        // 4 → 5 → 4 → 5 → 4 within a fraction of a second, mark at 4: one firm bump, then ticks.
        var lastFirm: Double?
        var now = 0.0
        var firm = 0
        var at = 5
        for to in [4, 5, 4, 5, 4] {
            let result = BurstScrubFeel.bump(from: at, to: to, count: 10,
                                             secondsSinceLastFirm: lastFirm.map { now - $0 },
                                             isMark: { $0 == 4 })
            if result.isFirm {
                firm += 1
                lastFirm = now
            }
            at = to
            now += 0.03
        }
        XCTAssertEqual(firm, 1)
    }

    func testAFastScrubAcrossTheBurstFiresAtMostOnePerChange() {
        // Frame by frame through 30 frames with three marks: exactly three firm bumps.
        let marks: Set<Int> = [5, 12, 25]
        var firm = 0
        for to in 1..<30 where bump(from: to - 1, to: to, count: 30, marks: marks).isFirm {
            firm += 1
        }
        XCTAssertEqual(firm, 3)
        // The same burst flung five frames at a time: no bumps at all.
        var flung = 0
        for to in stride(from: 5, to: 30, by: 5) where bump(from: to - 5, to: to, count: 30, marks: marks).isFirm {
            flung += 1
        }
        XCTAssertEqual(flung, 0)
    }

    func testFirstChangeOfAGestureCountsOnlyTheLandingFrame() {
        XCTAssertEqual(bump(from: nil, to: 4, marks: [4]), .firm(ring: 4))
        XCTAssertEqual(bump(from: nil, to: 4, marks: [3, 5]), .tick)
    }

    func testNoChangeAndOutOfRangeAreTicks() {
        XCTAssertEqual(bump(from: 4, to: 4, marks: [4]), .tick)
        XCTAssertEqual(bump(from: 4, to: 10, marks: [9]), .tick)
        XCTAssertEqual(bump(from: 0, to: -1, marks: [0]), .tick)
        XCTAssertEqual(bump(from: nil, to: 0, count: 0, marks: [0]), .tick)
    }

    func testHapticPulseForEachBump() {
        XCTAssertEqual(CullHapticPattern.scrubPulse(for: .tick), CullHapticPulse(style: .selection))
        XCTAssertEqual(CullHapticPattern.scrubPulse(for: .firm(ring: 2)), CullHapticPulse(style: .medium))
    }

    @MainActor
    func testMarksAreTheBestPickAndKeptFrames() {
        let kept: Set<String> = ["b"]
        let marks = BurstScrubMarks { kept.contains($0.rawValue) }
        XCTAssertTrue(marks.isMark(CullContentID(rawValue: "b")))
        XCTAssertFalse(marks.isMark(CullContentID(rawValue: "a")))
    }
    func testOneFrameBurstAndEdgesOfTheBurst() {
        XCTAssertEqual(bump(from: nil, to: 0, count: 1, marks: [0]), .firm(ring: 0))
        XCTAssertEqual(bump(from: 1, to: 0, count: 10, marks: [0]), .firm(ring: 0), "first frame")
        XCTAssertEqual(bump(from: 8, to: 9, count: 10, marks: [9]), .firm(ring: 9), "last frame")
        XCTAssertEqual(bump(from: 7, to: 9, count: 10, marks: [8]), .firm(ring: 8))
    }

    func testEveryFrameKeptStillBumpsNoFasterThanTheLimit() {
        // A burst where every frame was kept, scrubbed frame by frame 0.06 s apart: a firm bump every third
        // change (0, 0.18, 0.36 s …), ticks between, never a buzz.
        var lastFirm: Double?
        var firm = 0
        for to in 1..<20 {
            let now = Double(to - 1) * 0.06
            let result = BurstScrubFeel.bump(from: to - 1, to: to, count: 20,
                                             secondsSinceLastFirm: lastFirm.map { now - $0 }, isMark: { _ in true })
            if result.isFirm {
                firm += 1
                lastFirm = now
            }
        }
        XCTAssertEqual(firm, 7)
    }

    @MainActor
    func testRingShowsTheFrameAndClears() {
        let ring = BurstScrubRing()
        XCTAssertNil(ring.id)
        ring.show(CullContentID(rawValue: "a"))
        XCTAssertEqual(ring.id, CullContentID(rawValue: "a"))
        ring.show(CullContentID(rawValue: "b"))
        XCTAssertEqual(ring.id, CullContentID(rawValue: "b"), "a newer bump moves the ring")
        ring.clear()
        XCTAssertNil(ring.id)
    }

    @MainActor
    func testRingClearsItselfShortlyAfter() async throws {
        let ring = BurstScrubRing()
        ring.show(CullContentID(rawValue: "a"))
        try await Task.sleep(nanoseconds: UInt64((BurstScrubRing.seconds + 0.5) * 1_000_000_000))
        XCTAssertNil(ring.id)
    }
}
