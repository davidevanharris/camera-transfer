import XCTest
@testable import CameraTransfer

/// A burst opens on its best pick (your first kept frame when you have kept any), on first open, Next
/// Burst, after Reject Burst and when you come back to it; a burst still being analysed opens on its first
/// frame and moves to the pick once known, only if you have not moved in it.
final class CullOpeningFrameTests: XCTestCase {
    private func id(_ s: String) -> CullContentID { CullContentID(rawValue: s) }
    private lazy var frames = (1...8).map { id("f\($0)") }

    func testOpensOnTheBestPick() {
        XCTAssertEqual(CullViewerRules.openingFrame(frames: frames, best: id("f5"), firstKept: nil), id("f5"))
    }

    func testYourFirstKeptFrameWinsOverThePick() {
        XCTAssertEqual(CullViewerRules.openingFrame(frames: frames, best: id("f5"), firstKept: id("f3")), id("f3"))
        XCTAssertEqual(CullViewerRules.openingFrame(frames: frames, best: id("f5"), firstKept: id("elsewhere")), id("f5"),
                       "a kept frame of another burst is ignored")
    }

    func testStillAnalysedOpensOnTheFirstFrame() {
        // While analysing, the burst's best is its first frame (`CullBurstState.bestID`).
        XCTAssertEqual(CullViewerRules.openingFrame(frames: frames, best: frames[0], firstKept: nil), frames[0])
        XCTAssertEqual(CullViewerRules.openingFrame(frames: frames, best: id("gone"), firstKept: nil), frames[0])
        XCTAssertNil(CullViewerRules.openingFrame(frames: [], best: id("x"), firstKept: nil))
    }

    func testNextBurstAndRejectBurstOpenTheNextBurstOnItsPick() {
        // Moving to another burst (Next Burst, or after Reject Burst moves on) is a burst switch.
        let next = (1...6).map { id("n\($0)") }
        XCTAssertEqual(CullViewerRules.frameOnOpening(burst: id("n1"), frames: next, best: id("n4"),
                                                      previousBurst: id("f1"), current: id("f7")), id("n4"))
    }

    func testComingBackToABurstOpensOnYourKeepOrThePick() {
        XCTAssertEqual(CullViewerRules.frameOnOpening(burst: id("f1"), frames: frames, best: id("f5"), firstKept: id("f2"),
                                                      previousBurst: id("n1"), current: id("n3")), id("f2"))
        XCTAssertEqual(CullViewerRules.frameOnOpening(burst: id("f1"), frames: frames, best: id("f5"),
                                                      previousBurst: nil, current: nil), id("f5"))
    }

    func testMovesToThePickWhenItArrivesIfYouHaveNotMoved() {
        XCTAssertEqual(CullViewerRules.frameWhenPickKnown(openedOn: id("f1"), current: id("f1"), userMoved: false,
                                                          frames: frames, best: id("f6"), firstKept: nil), id("f6"))
    }

    func testNeverPullsYouAwayOnceYouHaveMoved() {
        // Scrolled or tapped to another frame.
        XCTAssertNil(CullViewerRules.frameWhenPickKnown(openedOn: id("f1"), current: id("f4"), userMoved: true,
                                                        frames: frames, best: id("f6"), firstKept: nil))
        // Moved away and came back to the first frame: still yours.
        XCTAssertNil(CullViewerRules.frameWhenPickKnown(openedOn: id("f1"), current: id("f1"), userMoved: true,
                                                        frames: frames, best: id("f6"), firstKept: nil))
    }

    func testStaysWhenThePickIsTheFrameShown() {
        XCTAssertNil(CullViewerRules.frameWhenPickKnown(openedOn: id("f1"), current: id("f1"), userMoved: false,
                                                        frames: frames, best: id("f1"), firstKept: nil))
        XCTAssertNil(CullViewerRules.frameWhenPickKnown(openedOn: nil, current: id("f1"), userMoved: false,
                                                        frames: frames, best: id("f6"), firstKept: nil))
    }
}
