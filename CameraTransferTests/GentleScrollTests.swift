import XCTest
@testable import CameraTransfer

final class GentleScrollTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 10_000)

    func testNotGentleBeforeAnyScroll() {
        XCTAssertFalse(GentleScrollState().isGentle(now: t0))
    }

    func testGentleWhileScrolling() {
        var state = GentleScrollState()
        state.scrollChanged(active: true, now: t0)
        XCTAssertTrue(state.isGentle(now: t0))
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(10)), "a long drag stays gentle")
    }

    func testStaysGentleForAboutASecondAfterTheScrollEnds() {
        var state = GentleScrollState()
        state.scrollChanged(active: true, now: t0)
        state.scrollChanged(active: false, now: t0.addingTimeInterval(2))
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(2.5)))
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(2.99)))
        XCTAssertFalse(state.isGentle(now: t0.addingTimeInterval(3.0)))
        XCTAssertFalse(state.isGentle(now: t0.addingTimeInterval(60)))
    }

    func testAnotherScrollStartsTheHoldAgain() {
        var state = GentleScrollState()
        state.scrollChanged(active: true, now: t0)
        state.scrollChanged(active: false, now: t0.addingTimeInterval(1))
        state.scrollChanged(active: true, now: t0.addingTimeInterval(1.5))
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(5)))
        state.scrollChanged(active: false, now: t0.addingTimeInterval(6))
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(6.9)))
        XCTAssertFalse(state.isGentle(now: t0.addingTimeInterval(7.1)))
    }

    func testATouchHoldsToo() {
        var state = GentleScrollState()
        state.touched(now: t0)
        XCTAssertFalse(state.isGentle(now: t0.addingTimeInterval(1.2)), "a touch without a scroll only holds for the hold time")
        XCTAssertTrue(state.isGentle(now: t0))
        state.scrollChanged(active: true, now: t0)
        state.touched(now: t0.addingTimeInterval(5))
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(24)))
    }

    func testAScrollThatNeverEndedStopsCounting() {
        var state = GentleScrollState()
        state.scrollChanged(active: true, now: t0)
        XCTAssertTrue(state.isGentle(now: t0.addingTimeInterval(GentleScrollState.longestScroll - 1)))
        XCTAssertFalse(state.isGentle(now: t0.addingTimeInterval(GentleScrollState.longestScroll + 1)))
    }

    func testTheSharedFlagFollowsTheState() {
        let flag = GentleScroll()
        XCTAssertFalse(flag.isGentle(now: t0))
        flag.scrollChanged(active: true, now: t0)
        XCTAssertTrue(flag.isGentle(now: t0.addingTimeInterval(0.1)))
        flag.scrollChanged(active: false, now: t0.addingTimeInterval(1))
        XCTAssertFalse(flag.isGentle(now: t0.addingTimeInterval(2.5)))
        flag.reset()
        XCTAssertFalse(flag.isGentle(now: t0.addingTimeInterval(1)))
    }

    func testDraggingStartsAtOnceAndIsThrottled() {
        let flag = GentleScroll()
        flag.dragMoved(now: t0)
        XCTAssertTrue(flag.isGentle(now: t0))
        for step in 1...50 { flag.dragMoved(now: t0.addingTimeInterval(Double(step) * 0.01)) }
        XCTAssertTrue(flag.isGentle(now: t0.addingTimeInterval(1.2)), "quarter-second touches keep it going")
    }

    // MARK: What it changes

    func testScrollingMeansOnePhotoAtATime() {
        XCTAssertEqual(AnalysisLoad.gentle(4, scrolling: true), 1)
        XCTAssertEqual(AnalysisLoad.gentle(4, scrolling: false), 4)
        XCTAssertEqual(AnalysisLoad.gentle(1, scrolling: false), 1)
        XCTAssertEqual(AnalysisLoad.gentle(0, scrolling: false), 1)
    }

    func testRerankWaitsItsIntervalInSlices() {
        var clock = RerankClock()
        var slices = 0
        while !clock.advance(interval: 4, gentle: false) { slices += 1 }
        XCTAssertEqual(slices + 1, 8, "4 seconds in half-second slices")
    }

    func testRerankIsNotDueWhileTheListIsScrolled() {
        var clock = RerankClock()
        for _ in 0..<40 { XCTAssertFalse(clock.advance(interval: 4, gentle: true)) }
        XCTAssertTrue(clock.advance(interval: 4, gentle: false), "due at the first slice after the scroll ends")
    }

    func testRerankClockStartsOverAfterAReset() {
        var clock = RerankClock()
        for _ in 0..<7 { _ = clock.advance(interval: 4, gentle: false) }
        clock.reset()
        XCTAssertEqual(clock.waited, 0)
        XCTAssertFalse(clock.advance(interval: 4, gentle: false))
    }
}
