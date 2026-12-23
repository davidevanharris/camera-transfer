import XCTest
@testable import CameraTransfer

/// Moving to another burst (Reject Burst, Next Burst, a burst picked in the list) shows that burst's
/// frames and photo, never the previous burst's (owner, device: "move to next burst but images stay the same").
final class BurstSwitchTests: XCTestCase {
    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    // MARK: The frame a burst opens on

    func testAnotherBurstOpensOnItsOwnBestFrame() {
        let next = [id("b2-1"), id("b2-2"), id("b2-3")]
        let start = CullViewerRules.frameOnOpening(burst: id("b2-1"), frames: next, best: id("b2-2"),
                                                   previousBurst: id("b1-1"), current: id("b1-3"))
        XCTAssertEqual(start, id("b2-2"))
    }

    func testSameBurstRegroupedKeepsTheFrameShown() {
        // Analysis regrouped the burst on screen: it still holds the burst shown before and the frame.
        let frames = [id("b1-1"), id("b1-2"), id("b1-3"), id("b1-4")]
        XCTAssertNil(CullViewerRules.frameOnOpening(burst: id("b1-1"), frames: frames, best: id("b1-4"),
                                                    previousBurst: id("b1-1"), current: id("b1-3")))
        // ...but not when the frame shown left it.
        XCTAssertEqual(CullViewerRules.frameOnOpening(burst: id("b1-1"), frames: frames, best: id("b1-4"),
                                                      previousBurst: id("b1-1"), current: id("x")), id("b1-4"))
    }

    func testFirstBurstOpensOnItsBestFrame() {
        XCTAssertEqual(CullViewerRules.frameOnOpening(burst: id("a"), frames: [id("a"), id("b")], best: id("b"),
                                                      previousBurst: nil, current: nil), id("b"))
        XCTAssertEqual(CullViewerRules.frameOnOpening(burst: id("a"), frames: [id("a"), id("b")], best: id("gone"),
                                                      previousBurst: nil, current: nil), id("a"))
    }

    // MARK: Late loads

    func testAPhotoLoadedForTheOldBurstIsNotShownForTheNewOne() {
        XCTAssertTrue(CullViewerRules.imageForShownFrame(loadedFor: id("b2-1"), shown: id("b2-1")))
        XCTAssertFalse(CullViewerRules.imageForShownFrame(loadedFor: id("b1-3"), shown: id("b2-1")),
                       "a late result for the burst left is dropped")
        XCTAssertFalse(CullViewerRules.imageForShownFrame(loadedFor: nil, shown: id("b2-1")))
        XCTAssertFalse(CullViewerRules.imageForShownFrame(loadedFor: id("b1-3"), shown: nil))
    }

    // MARK: The picture a swipe brought in

    func testSwipePictureIsKeptOnlyUntilTheReviewCatchesUp() {
        var state = CullStaleImageRule.State(leftFrame: "b1-1")
        // The review still passes the old frame's image: keep the incoming picture.
        XCTAssertEqual(CullStaleImageRule.decide(frame: "b1-1", givenIsStale: true, givenMissing: false, state: &state), .keepShown)
        // It moved to the frame the swipe brought in, whose full image is not loaded yet: keep it.
        XCTAssertEqual(CullStaleImageRule.decide(frame: "b1-2", givenIsStale: false, givenMissing: true, state: &state), .keepShown)
        // Its full image arrived: shown.
        XCTAssertEqual(CullStaleImageRule.decide(frame: "b1-2", givenIsStale: false, givenMissing: false, state: &state), .showGiven)
    }

    func testRejectBurstAfterASwipeShowsTheNextBurstAtOnce() {
        // Swipe-reject b1-1 (b1-2 slides in), then Reject Burst: the review goes to burst 2 while its
        // full-size photo is still decoding. Before the fix the photo kept burst 1's picture until then.
        var state = CullStaleImageRule.State(leftFrame: "b1-1")
        XCTAssertEqual(CullStaleImageRule.decide(frame: "b1-2", givenIsStale: false, givenMissing: true, state: &state), .keepShown)
        XCTAssertEqual(CullStaleImageRule.decide(frame: "b2-1", givenIsStale: false, givenMissing: true, state: &state), .showGiven,
                       "another burst's frame: its stand-in is shown, not the previous burst's photo")
    }

    func testWithoutFrameKeysOnlyTheImageCounts() {
        var state = CullStaleImageRule.State(leftFrame: nil)
        XCTAssertEqual(CullStaleImageRule.decide(frame: nil, givenIsStale: false, givenMissing: true, state: &state), .keepShown)
        XCTAssertEqual(CullStaleImageRule.decide(frame: nil, givenIsStale: false, givenMissing: false, state: &state), .showGiven)
    }
}
