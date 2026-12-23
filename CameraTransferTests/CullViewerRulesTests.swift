import XCTest
import CoreGraphics
@testable import CameraTransfer

/// The rules the cull viewers share: which photo is acted on, where a decision moves to, what stays decoded.
final class CullViewerRulesTests: XCTestCase {
    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    // MARK: Best Photos viewer

    func testBestViewerPlaysNoKeepOrRejectAnimation() {
        XCTAssertEqual(CullSwipeDecisions.result(.keep, allowsDecisions: false), .play(.none),
                       "a swipe up keeps nothing and shows nothing")
        XCTAssertEqual(CullSwipeDecisions.result(.reject, allowsDecisions: false), .report(.down),
                       "a swipe down closes the viewer, with no reject fly-off")
        XCTAssertEqual(CullSwipeDecisions.result(.next, allowsDecisions: false), .play(.next))
        XCTAssertEqual(CullSwipeDecisions.result(.previous, allowsDecisions: false), .play(.previous))
        XCTAssertEqual(CullSwipeDecisions.result(.none, allowsDecisions: false), .play(.none))
    }

    func testReviewsStillDecideBySwipe() {
        for outcome in [CullSwipeOutcome.keep, .reject, .next, .previous, .none] {
            XCTAssertEqual(CullSwipeDecisions.result(outcome, allowsDecisions: true), .play(outcome))
        }
    }

    func testBestViewerStaysNearAPhotoThatLeftTheList() {
        let list = [BestViewerPaging.Entry(id: id("a"), position: 1),
                    BestViewerPaging.Entry(id: id("c"), position: 3),
                    BestViewerPaging.Entry(id: id("d"), position: 4)]
        XCTAssertEqual(BestViewerPaging.resolve(id("c"), in: list, lastPosition: 3), id("c"))
        // "b" (position 2) was re-ranked out: the viewer goes on with the next photo, never gets stuck.
        XCTAssertEqual(BestViewerPaging.resolve(id("b"), in: list, lastPosition: 2), id("c"))
        XCTAssertEqual(BestViewerPaging.resolve(id("z"), in: list, lastPosition: 9), id("a"), "past the end: the first photo")
        XCTAssertEqual(BestViewerPaging.resolve(id("z"), in: list, lastPosition: nil), id("a"))
        XCTAssertNil(BestViewerPaging.resolve(id("z"), in: [], lastPosition: 2))
    }

    func testBestViewerCounterCountsWhatItPagesThrough() {
        // People chip: 20 photos to page through, even if the whole list has 50.
        XCTAssertEqual(BestViewerPaging.counter(index: 0, count: 20), "1 of 20")
        XCTAssertEqual(BestViewerPaging.counter(index: 19, count: 20), "20 of 20")
        XCTAssertNil(BestViewerPaging.counter(index: nil, count: 20))
        XCTAssertNil(BestViewerPaging.counter(index: 0, count: 0))
    }

    // MARK: Quick Review: the photo shown is the photo decided

    func testQuickReviewActsOnTheFrameItShows() {
        let frames = [id("1"), id("2"), id("3")]
        XCTAssertEqual(CullViewerRules.shownFrame(current: id("3"), frames: frames, best: id("2")), id("3"))
        // No frame chosen (after the end screen): the best frame is shown, so Keep keeps the best frame,
        // not frame 1.
        XCTAssertEqual(CullViewerRules.shownFrame(current: nil, frames: frames, best: id("2")), id("2"))
        // A frame of another burst is never acted on.
        XCTAssertEqual(CullViewerRules.shownFrame(current: id("9"), frames: frames, best: id("2")), id("2"))
    }

    // MARK: A late swipe callback decides the frame that flew off

    func testALateDecisionMovesOnOnlyFromTheFrameStillShown() {
        XCTAssertTrue(CullViewerRules.movesOn(after: id("4"), current: id("4")))
        // Keep on frame 4, then Next Burst within the fly-off: frame 4 is kept, the new burst's frame
        // is neither decided nor skipped.
        XCTAssertFalse(CullViewerRules.movesOn(after: id("4"), current: id("b1")))
        XCTAssertFalse(CullViewerRules.movesOn(after: id("4"), current: nil))
    }

    func testFrameAfterDecisionIsTheNextUndecided() {
        let frames = [id("1"), id("2"), id("3"), id("4")]
        let undecided: Set<CullContentID> = [id("1"), id("2"), id("4")]
        XCTAssertEqual(CullViewerRules.frameAfterDecision(on: id("2"), frames: frames, isUndecided: undecided.contains), id("4"))
        XCTAssertEqual(CullViewerRules.frameAfterDecision(on: id("4"), frames: frames, isUndecided: undecided.contains), id("1"),
                       "wraps to the first undecided frame")
        XCTAssertNil(CullViewerRules.frameAfterDecision(on: id("1"), frames: [id("1")], isUndecided: { _ in true }),
                     "the last undecided frame: nothing to move to")
    }

    // MARK: Quick Review stays on its end screen

    func testRegroupingDoesNotLeaveTheEndScreen() {
        XCTAssertFalse(CullViewerRules.needsStartBurst(selected: nil, selectedExists: false, reachedEnd: true),
                       "every burst reviewed: analysis regrouping does not pull you back to burst 1")
        XCTAssertTrue(CullViewerRules.needsStartBurst(selected: nil, selectedExists: false, reachedEnd: false),
                      "the first bursts appear while analyzing: one is chosen")
        XCTAssertTrue(CullViewerRules.needsStartBurst(selected: id("b"), selectedExists: false, reachedEnd: false),
                      "the burst shown was regrouped away")
        XCTAssertFalse(CullViewerRules.needsStartBurst(selected: id("b"), selectedExists: true, reachedEnd: false))
    }

    // MARK: Similar Photos review memory

    func testOnlyThePhotoShownAndItsNeighboursStayDecoded() {
        let items = (1...30).map { "photo\($0)" }
        XCTAssertEqual(CullViewerRules.retained(around: "photo10", in: items), ["photo9", "photo10", "photo11"])
        XCTAssertEqual(CullViewerRules.retained(around: "photo1", in: items), ["photo1", "photo2"])
        XCTAssertEqual(CullViewerRules.retained(around: "photo30", in: items), ["photo29", "photo30"])
        XCTAssertEqual(CullViewerRules.retained(around: "gone", in: items), ["gone"])
    }

    // MARK: Compare with three or four panes

    func testOnlyTheCurrentFrameIsFullSizeInALargeCompare() {
        XCTAssertFalse(CullViewerRules.comparePaneUsesReducedImage(paneIndex: 0, paneCount: 1))
        XCTAssertFalse(CullViewerRules.comparePaneUsesReducedImage(paneIndex: 1, paneCount: 2), "Compare 2 stays full size")
        XCTAssertFalse(CullViewerRules.comparePaneUsesReducedImage(paneIndex: 0, paneCount: 4), "the current frame is full size")
        XCTAssertTrue(CullViewerRules.comparePaneUsesReducedImage(paneIndex: 1, paneCount: 3))
        XCTAssertTrue(CullViewerRules.comparePaneUsesReducedImage(paneIndex: 3, paneCount: 4))
    }

    func testAReducedCopyShowsTheSamePartOfThePhoto() {
        // Scale is points per image pixel. At 100% a 6000 px photo is drawn 6000 pt across. To show the same
        // part at the same size, its 2048 px copy must also be drawn 6000 pt across: 6000 / 2048 ≈ 2.93 pt per
        // copy pixel (each copy pixel stands for 6000 / 2048 photo pixels). The old rule gave 2048 / 6000 ≈ 0.34,
        // which drew the copy about 8.6 times smaller than the full-size pane beside it.
        let onCopy = CullViewerRules.scale(1, referenceLongEdge: 6000, shownLongEdge: 2048)
        XCTAssertEqual(onCopy ?? 0, 6000.0 / 2048.0, accuracy: 0.0001)
        XCTAssertEqual(6000 * 1, 2048 * (onCopy ?? 0), accuracy: 0.01, "both panes draw the photo the same width")
        // A pinch on the copy is stored back as the scale for the full-size photo.
        let back = CullViewerRules.scale(onCopy, referenceLongEdge: 2048, shownLongEdge: 6000)
        XCTAssertEqual(back ?? 0, 1, accuracy: 0.0001)
        // The same conversion as a scrub preview and the live linked zoom between panes of the same size.
        XCTAssertEqual(Double(onCopy ?? 0), BurstScrub.previewScale(1, fullLongEdge: 6000, previewLongEdge: 2048) ?? 0, accuracy: 0.0001)
        let viewport = CGSize(width: 400, height: 300)
        let linked = ZoomMath.linkedScale(1, sourceImage: CGSize(width: 6000, height: 4000), sourceViewport: viewport,
                                          targetImage: CGSize(width: 2048, height: 1365.33), targetViewport: viewport)
        XCTAssertEqual(linked, onCopy ?? 0, accuracy: 0.001, "applying the zoom matches what the live linked pinch shows")
        XCTAssertEqual(BurstScrub.zoomLimitFactor(fullLongEdge: 6000, previewLongEdge: 2048), 6000.0 / 2048.0, accuracy: 0.0001,
                       "the copy may zoom far enough to follow the photo to its own limit")
        XCTAssertNil(CullViewerRules.scale(nil, referenceLongEdge: 6000, shownLongEdge: 2048), "Fit stays Fit")
        XCTAssertEqual(CullViewerRules.scale(0.5, referenceLongEdge: nil, shownLongEdge: 2048), 0.5, "no reference: as is")
        XCTAssertEqual(CullViewerRules.longEdge(CGSize(width: 4000, height: 6000)), 6000)
    }

    /// Review F7: Quick Review's badges keep clear of the Nearby, Crop and Edit buttons at the top right.
    func testBadgesKeepClearOfTheEditButtons() {
        XCTAssertEqual(CullViewerRules.editButtonsReserve(canEdit: false, hasNearby: false), 0, "no buttons: no gap")
        XCTAssertEqual(CullViewerRules.editButtonsReserve(canEdit: false, hasNearby: true), 52)
        XCTAssertEqual(CullViewerRules.editButtonsReserve(canEdit: true, hasNearby: false), 104)
        XCTAssertEqual(CullViewerRules.editButtonsReserve(canEdit: true, hasNearby: true), 156)
    }
}
