import XCTest
import CoreGraphics
@testable import CameraTransfer

final class CullSwipeTests: XCTestCase {
    let size = CGSize(width: 390, height: 500)

    func testAxisLocksAfterASmallMovementToTheDominantDirection() {
        XCTAssertEqual(CullSwipeGesture.lockAxis(CGPoint(x: 3, y: 4)), .undecided)
        XCTAssertEqual(CullSwipeGesture.lockAxis(CGPoint(x: 12, y: 5)), .horizontal)
        XCTAssertEqual(CullSwipeGesture.lockAxis(CGPoint(x: -4, y: -20)), .vertical)
        XCTAssertEqual(CullSwipeGesture.lockAxis(CGPoint(x: 10, y: 10)), .horizontal)
    }

    func testLockedAxisIgnoresTheOtherDirection() {
        let horizontal = CullSwipeGesture.displayOffset(CGPoint(x: -80, y: 30), axis: .horizontal, size: size,
                                                        canGoPrevious: true, canGoNext: true)
        XCTAssertEqual(horizontal, CGPoint(x: -80, y: 0))
        let vertical = CullSwipeGesture.displayOffset(CGPoint(x: 25, y: -60), axis: .vertical, size: size,
                                                      canGoPrevious: true, canGoNext: true)
        XCTAssertEqual(vertical, CGPoint(x: 0, y: -60))
    }

    func testFirstAndLastFrameRubberBand() {
        let atLast = CullSwipeGesture.displayOffset(CGPoint(x: -300, y: 0), axis: .horizontal, size: size,
                                                    canGoPrevious: true, canGoNext: false)
        XCTAssertLessThan(abs(atLast.x), 300 * 0.5, "drag past the last frame follows only partly")
        XCTAssertLessThan(atLast.x, 0)
        XCTAssertLessThan(abs(CullSwipeGesture.rubberBand(10_000, limit: 100)), 100)
        XCTAssertEqual(CullSwipeGesture.rubberBand(0, limit: 100), 0)
    }

    func testPagingNeedsDistanceOrAFlick() {
        func outcome(_ x: CGFloat, _ vx: CGFloat, previous: Bool = true, next: Bool = true) -> CullSwipeOutcome {
            CullSwipeGesture.outcome(translation: CGPoint(x: x, y: 0), velocity: CGPoint(x: vx, y: 0), size: size,
                                     axis: .horizontal, canGoPrevious: previous, canGoNext: next)
        }
        XCTAssertEqual(outcome(-100, 0), .none, "under 35% of the width springs back")
        XCTAssertEqual(outcome(-140, 0), .next)
        XCTAssertEqual(outcome(140, 0), .previous)
        XCTAssertEqual(outcome(-40, -900), .next, "a fast flick pages from a short distance")
        XCTAssertEqual(outcome(-10, -900), .none, "a flick that barely moved does nothing")
        XCTAssertEqual(outcome(-200, 900), .none, "flicking back cancels")
        XCTAssertEqual(outcome(-200, 0, next: false), .none, "no next frame at the end of the burst")
        XCTAssertEqual(outcome(200, 0, previous: false), .none)
    }

    func testUpKeepsDownRejectsPastTheThresholdOnly() {
        func outcome(_ y: CGFloat, _ vy: CGFloat) -> CullSwipeOutcome {
            CullSwipeGesture.outcome(translation: CGPoint(x: 0, y: y), velocity: CGPoint(x: 0, y: vy), size: size,
                                     axis: .vertical, canGoPrevious: true, canGoNext: true)
        }
        XCTAssertEqual(outcome(-60, 0), .none, "under the threshold nothing is decided")
        XCTAssertEqual(outcome(-110, 0), .keep)
        XCTAssertEqual(outcome(110, 0), .reject)
        XCTAssertEqual(outcome(-30, -800), .keep, "a flick up keeps")
        XCTAssertEqual(outcome(150, -800), .none, "flicking back cancels")
    }

    func testBadgeProgressAndPendingDecision() {
        XCTAssertEqual(CullSwipeGesture.decisionProgress(CGPoint(x: 0, y: -50), axis: .vertical, size: size), 0.5, accuracy: 0.001)
        XCTAssertEqual(CullSwipeGesture.pendingDecision(CGPoint(x: 0, y: -50), axis: .vertical, size: size), .none)
        XCTAssertEqual(CullSwipeGesture.pendingDecision(CGPoint(x: 0, y: -100), axis: .vertical, size: size), .keep)
        XCTAssertEqual(CullSwipeGesture.pendingDecision(CGPoint(x: 0, y: 120), axis: .vertical, size: size), .reject)
        XCTAssertEqual(CullSwipeGesture.decisionProgress(CGPoint(x: -200, y: 0), axis: .horizontal, size: size), 0)
    }

    func testZoomedInPagesOnlyAtTheImageEdge() {
        XCTAssertTrue(CullSwipeGesture.pagesWhileZoomed(dragX: 50, atLeftEdge: true, atRightEdge: false))
        XCTAssertFalse(CullSwipeGesture.pagesWhileZoomed(dragX: 50, atLeftEdge: false, atRightEdge: true))
        XCTAssertTrue(CullSwipeGesture.pagesWhileZoomed(dragX: -50, atLeftEdge: false, atRightEdge: true))
        XCTAssertFalse(CullSwipeGesture.pagesWhileZoomed(dragX: -50, atLeftEdge: true, atRightEdge: false))
    }

    func testAnUnlockedReleaseUsesTheDominantDirection() {
        XCTAssertEqual(CullSwipeGesture.outcome(translation: CGPoint(x: -150, y: 20), velocity: .zero, size: size,
                                                axis: .undecided, canGoPrevious: true, canGoNext: true), .next)
        XCTAssertEqual(CullSwipeGesture.outcome(translation: CGPoint(x: 2, y: 3), velocity: .zero, size: size,
                                                axis: .undecided, canGoPrevious: true, canGoNext: true), .none)
    }

    func testOnlyATouchAtTheLeadingEdgeIsTheBackSwipe() {
        // A 402 pt phone: the back swipe keeps its edge; a drag that starts anywhere else on the photo is the
        // photo's (it used to go back to the burst list from the middle of the photo on iOS 26).
        XCTAssertTrue(CullSwipeGesture.isBackSwipeTouch(x: 0, windowWidth: 402))
        XCTAssertTrue(CullSwipeGesture.isBackSwipeTouch(x: 24, windowWidth: 402))
        XCTAssertFalse(CullSwipeGesture.isBackSwipeTouch(x: 25, windowWidth: 402))
        XCTAssertFalse(CullSwipeGesture.isBackSwipeTouch(x: 60, windowWidth: 402), "the UI test's drag back starts here")
        XCTAssertFalse(CullSwipeGesture.isBackSwipeTouch(x: 201, windowWidth: 402))
        XCTAssertFalse(CullSwipeGesture.isBackSwipeTouch(x: 400, windowWidth: 402))
        // Right to left: the back swipe is at the right edge.
        XCTAssertTrue(CullSwipeGesture.isBackSwipeTouch(x: 390, windowWidth: 402, rightToLeft: true))
        XCTAssertFalse(CullSwipeGesture.isBackSwipeTouch(x: 10, windowWidth: 402, rightToLeft: true))
    }
}
