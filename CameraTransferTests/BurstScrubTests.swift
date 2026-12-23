import XCTest
@testable import CameraTransfer

/// Scrubbing a burst like a Live Photo: filmstrip position, drag distance, playback rate, preview budget
/// and when the sharp image is loaded.
final class BurstScrubTests: XCTestCase {
    // MARK: Filmstrip

    func testFingerPicksTheCellUnderIt() {
        // 10 cells of 62 pt starting at 20 pt.
        XCTAssertEqual(BurstScrub.frameIndex(atX: 21, rowOrigin: 20, cellWidth: 62, count: 10), 0)
        XCTAssertEqual(BurstScrub.frameIndex(atX: 20 + 62 * 3 + 1, rowOrigin: 20, cellWidth: 62, count: 10), 3)
        XCTAssertEqual(BurstScrub.frameIndex(atX: 20 + 62 * 10 - 1, rowOrigin: 20, cellWidth: 62, count: 10), 9)
    }

    func testFingerOffTheEndsStaysOnTheFirstOrLastFrame() {
        XCTAssertEqual(BurstScrub.frameIndex(atX: -40, rowOrigin: 20, cellWidth: 62, count: 10), 0)
        XCTAssertEqual(BurstScrub.frameIndex(atX: 5000, rowOrigin: 20, cellWidth: 62, count: 10), 9)
        XCTAssertNil(BurstScrub.frameIndex(atX: 50, rowOrigin: 0, cellWidth: 62, count: 0))
        XCTAssertEqual(BurstScrub.frameIndex(atX: 50, rowOrigin: 0, cellWidth: 0, count: 4), 0, "no width: first frame, no crash")
    }

    func testScrolledStripMapsThroughItsOffset() {
        // Scrolled 600 pt: the content starts 600 pt left of the strip (plus 12 pt padding).
        let origin = -600.0 + 12
        XCTAssertEqual(BurstScrub.frameIndex(atX: 10, rowOrigin: origin, cellWidth: 62, count: 40), 9)
    }

    func testCentredRowOrigin() {
        XCTAssertEqual(BurstScrub.centredRowOrigin(width: 400, cellWidth: 62, count: 4), 76)
    }

    func testEdgeZonesScrollAndGoFasterDeeperIn() {
        let zone = BurstScrub.edgeZone(cellWidth: 62)
        XCTAssertEqual(zone, 46.5)
        XCTAssertEqual(BurstScrub.edgeDirection(x: 10, width: 390, zone: zone), -1)
        XCTAssertEqual(BurstScrub.edgeDirection(x: 380, width: 390, zone: zone), 1)
        XCTAssertEqual(BurstScrub.edgeDirection(x: 200, width: 390, zone: zone), 0)
        XCTAssertEqual(BurstScrub.edgeDirection(x: 10, width: 60, zone: zone), 0, "too narrow for edge zones")
        let shallow = BurstScrub.edgeStepInterval(x: 380 - 30, width: 390, zone: zone)
        let deep = BurstScrub.edgeStepInterval(x: 389, width: 390, zone: zone)
        XCTAssertLessThan(deep, shallow)
        XCTAssertEqual(BurstScrub.edgeStepInterval(x: 500, width: 390, zone: zone), BurstScrub.fastEdgeStep, accuracy: 0.0001)
        XCTAssertEqual(BurstScrub.edgeStepInterval(x: -30, width: 390, zone: zone), BurstScrub.fastEdgeStep, accuracy: 0.0001)
    }

    // MARK: Drag on the photo

    func testShortDragIsOneFrameAndDirectionFollowsPaging() {
        XCTAssertEqual(BurstScrub.frameOffset(dragX: -5, width: 390, count: 20), 0, "a touch is not a step")
        XCTAssertEqual(BurstScrub.frameOffset(dragX: -15, width: 390, count: 20), 1, "short drag left: next frame")
        XCTAssertEqual(BurstScrub.frameOffset(dragX: 15, width: 390, count: 20), -1, "short drag right: previous frame")
    }

    func testLongDragRunsThroughManyFrames() {
        // 40 frames on a 390 pt photo: 12 pt per frame (the minimum), so a full-width drag passes ~32 frames.
        XCTAssertEqual(BurstScrub.pointsPerFrame(width: 390, count: 40), 12)
        XCTAssertEqual(BurstScrub.frameOffset(dragX: -390, width: 390, count: 40), 32)
        // 3 frames: steps are capped at 44 pt so a short burst never needs a long drag.
        XCTAssertEqual(BurstScrub.pointsPerFrame(width: 390, count: 3), 44)
        XCTAssertEqual(BurstScrub.frameOffset(dragX: -60, width: 390, count: 3), 2)
    }

    func testTargetStaysInTheBurst() {
        XCTAssertEqual(BurstScrub.target(start: 2, dragX: 300, width: 390, count: 10), 0)
        XCTAssertEqual(BurstScrub.target(start: 8, dragX: -300, width: 390, count: 10), 9)
        XCTAssertEqual(BurstScrub.target(start: 4, dragX: -15, width: 390, count: 10), 5)
        XCTAssertEqual(BurstScrub.target(start: 0, dragX: -15, width: 390, count: 0), 0)
    }

    // MARK: Zoom kept on a preview

    func testPreviewShowsTheSamePartOfThePhotoAndBack() {
        // 100% on a 5000 px image is 5000 / 1000 on its 1000 px preview.
        let onPreview = BurstScrub.previewScale(1, fullLongEdge: 5000, previewLongEdge: 1000)
        XCTAssertEqual(onPreview ?? 0, 5, accuracy: 0.0001)
        let back = BurstScrub.sharedScale(fromPreview: onPreview, fullLongEdge: 5000, previewLongEdge: 1000)
        XCTAssertEqual(back ?? 0, 1, accuracy: 0.0001)
        XCTAssertNil(BurstScrub.previewScale(nil, fullLongEdge: 5000, previewLongEdge: 1000), "fit stays fit")
        XCTAssertEqual(BurstScrub.previewScale(0.5, fullLongEdge: nil, previewLongEdge: 1000), 0.5)
        XCTAssertEqual(BurstScrub.zoomLimitFactor(fullLongEdge: 5000, previewLongEdge: 1000), 5)
        XCTAssertEqual(BurstScrub.zoomLimitFactor(fullLongEdge: nil, previewLongEdge: 1000), 1)
        XCTAssertEqual(BurstScrub.zoomLimitFactor(fullLongEdge: 800, previewLongEdge: 1000), 1, "never below the usual limit")
    }

    // MARK: Sharp image after a rest

    func testSharpImageWaitsForTheFingerToRest() {
        XCTAssertEqual(BurstSharpenRule.delayBeforeFullImage(fingerDown: true, playing: false, secondsSinceLastStep: nil), 0.15)
        XCTAssertEqual(BurstSharpenRule.delayBeforeFullImage(fingerDown: false, playing: false, secondsSinceLastStep: 0.05), 0.15,
                       "a held arrow key counts as scrubbing")
        XCTAssertEqual(BurstSharpenRule.delayBeforeFullImage(fingerDown: false, playing: false, secondsSinceLastStep: 2), 0)
        XCTAssertEqual(BurstSharpenRule.delayBeforeFullImage(fingerDown: false, playing: false, secondsSinceLastStep: nil), 0)
        XCTAssertNil(BurstSharpenRule.delayBeforeFullImage(fingerDown: true, playing: true, secondsSinceLastStep: 0))
    }

    // MARK: Playback rate

    func testPlaybackUsesTheShootingRate() {
        let start = Date(timeIntervalSince1970: 1_000)
        let tenPerSecond = (0..<6).map { Optional(start.addingTimeInterval(Double($0) * 0.1)) }
        XCTAssertEqual(BurstPlayback.frameInterval(captureDates: tenPerSecond), 0.1, accuracy: 0.0001)
        // Whole-second stamps (gaps of 0) and missing dates are skipped.
        let coarse: [Date?] = [start, start, nil, start.addingTimeInterval(0.2), start.addingTimeInterval(0.4)]
        XCTAssertEqual(BurstPlayback.frameInterval(captureDates: coarse), 0.2, accuracy: 0.0001)
        XCTAssertEqual(BurstPlayback.frameInterval(captureDates: [start, start, start]), BurstPlayback.fallback)
        XCTAssertEqual(BurstPlayback.frameInterval(captureDates: []), BurstPlayback.fallback)
        // 60 fps clamps to 30; one frame every 2 s clamps to 0.5 s.
        let fast = (0..<4).map { Optional(start.addingTimeInterval(Double($0) / 60)) }
        XCTAssertEqual(BurstPlayback.frameInterval(captureDates: fast), BurstPlayback.fastest, accuracy: 0.0001)
        let slow = (0..<4).map { Optional(start.addingTimeInterval(Double($0) * 2)) }
        XCTAssertEqual(BurstPlayback.frameInterval(captureDates: slow), BurstPlayback.slowest)
    }

    // MARK: Preload budget

    func testBudgetFollowsDeviceMemoryAndPressure() {
        let gigabyte: UInt64 = 1_073_741_824
        let megabyte = 1024 * 1024
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 4 * gigabyte, secondsSinceWarning: nil), Int(4 * gigabyte / 48))
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 6 * gigabyte, secondsSinceWarning: nil), 128 * megabyte)
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 12 * gigabyte, secondsSinceWarning: nil), 128 * megabyte)
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 1 * gigabyte, secondsSinceWarning: nil), 32 * megabyte)
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 8 * gigabyte, secondsSinceWarning: 10), 32 * megabyte,
                       "a quarter right after a memory warning")
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 2 * gigabyte, secondsSinceWarning: 10), 16 * megabyte)
        XCTAssertEqual(BurstPreloadPlan.budgetBytes(physicalMemory: 8 * gigabyte, secondsSinceWarning: 120), 128 * megabyte)
    }

    func testPlanShrinksPreviewsSoTheWholeBurstFits() {
        let budget = 128 * 1024 * 1024
        let plan = BurstPreloadPlan.make(count: 40, current: 0, viewportLongEdgePixels: 1179, aspect: 1.5, budget: budget)
        XCTAssertEqual(plan.indices.count, 40, "every frame of a 40-frame burst")
        XCTAssertLessThanOrEqual(plan.bytes, budget)
        XCTAssertLessThan(plan.edge, 1179)
        XCTAssertGreaterThanOrEqual(plan.edge, BurstPreloadPlan.minimumEdge)
        // A short burst keeps the full photo-area size.
        let short = BurstPreloadPlan.make(count: 8, current: 3, viewportLongEdgePixels: 1179, aspect: 1.5, budget: budget)
        XCTAssertEqual(short.edge, 1179)
        XCTAssertEqual(short.indices.count, 8)
        // Never larger than the maximum, never smaller than the minimum.
        XCTAssertEqual(BurstPreloadPlan.make(count: 2, current: 0, viewportLongEdgePixels: 4000, aspect: 1.5, budget: budget).edge,
                       BurstPreloadPlan.maximumEdge)
        XCTAssertEqual(BurstPreloadPlan.make(count: 2, current: 0, viewportLongEdgePixels: 300, aspect: 1.5, budget: budget).edge,
                       BurstPreloadPlan.minimumEdge)
    }

    func testVeryLongBurstPreloadsTheFramesNearestTheCurrentOne() {
        let budget = 32 * 1024 * 1024
        let plan = BurstPreloadPlan.make(count: 200, current: 100, viewportLongEdgePixels: 1179, aspect: 1.5, budget: budget)
        XCTAssertEqual(plan.edge, BurstPreloadPlan.minimumEdge)
        XCTAssertLessThan(plan.indices.count, 200)
        XCTAssertLessThanOrEqual(plan.bytes, budget)
        XCTAssertEqual(plan.indices.first, 100)
        XCTAssertEqual(Array(plan.indices.prefix(5)), [100, 101, 99, 102, 98])
        let span = (plan.indices.max() ?? 0) - (plan.indices.min() ?? 0)
        XCTAssertLessThanOrEqual(span, plan.indices.count, "a window around the current frame")
        XCTAssertEqual(BurstPreloadPlan.replanStride(planned: plan.indices.count), max(1, plan.indices.count / 4))
    }

    func testOrderCoversEveryFrameOnceNearestFirst() {
        XCTAssertEqual(BurstPreloadPlan.order(count: 5, current: 0, limit: 10), [0, 1, 2, 3, 4])
        XCTAssertEqual(BurstPreloadPlan.order(count: 5, current: 4, limit: 10), [4, 3, 2, 1, 0])
        XCTAssertEqual(BurstPreloadPlan.order(count: 5, current: 2, limit: 3), [2, 3, 1])
        XCTAssertEqual(BurstPreloadPlan.order(count: 5, current: 9, limit: 2), [4, 3], "an out-of-range current is clamped")
        XCTAssertEqual(BurstPreloadPlan.order(count: 0, current: 0, limit: 3), [])
        XCTAssertEqual(BurstPreloadPlan.order(count: 3, current: 1, limit: 0), [])
        XCTAssertTrue(BurstPreloadPlan.make(count: 0, current: 0, viewportLongEdgePixels: 1000, aspect: 1.5, budget: 1).indices.isEmpty)
    }
}
