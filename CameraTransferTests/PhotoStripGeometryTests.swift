import XCTest
@testable import CameraTransfer

/// The Photos-style thumbnail strip: which frame is under the centre at a scroll offset, where a scroll
/// comes to rest, how the current thumbnail widens, and what happens when the burst changes.
final class PhotoStripGeometryTests: XCTestCase {
    /// 56 pt tall strip: 31 pt slices, 2 pt apart (33 pt per frame), the current one 56 pt with 5 pt more gap.
    private func strip(_ count: Int) -> PhotoStripGeometry {
        PhotoStripMetrics(height: 56).geometry(count: count)
    }

    // MARK: Offset to frame

    func testMetricsFollowTheHeight() {
        let metrics = PhotoStripMetrics(height: 56)
        XCTAssertEqual(metrics.narrowWidth, 31)
        XCTAssertEqual(metrics.wideWidth, 56)
        XCTAssertEqual(strip(10).pitch, 33)
    }

    func testEachFrameIsOnePitchOfScrolling() {
        let geometry = strip(120)
        XCTAssertEqual(geometry.offset(for: 0), 0)
        XCTAssertEqual(geometry.offset(for: 3), 99)
        XCTAssertEqual(geometry.offset(for: 119), 119 * 33)
        XCTAssertEqual(geometry.maxOffset, 119 * 33)
        XCTAssertEqual(geometry.offset(for: 500), geometry.maxOffset, "clamped to the last frame")
        XCTAssertEqual(geometry.offset(for: -4), 0, "clamped to the first frame")
    }

    func testTheFrameUnderTheCentre() {
        let geometry = strip(120)
        XCTAssertEqual(geometry.index(atOffset: 0), 0)
        XCTAssertEqual(geometry.index(atOffset: 99), 3)
        XCTAssertEqual(geometry.index(atOffset: 99 + 16), 3, "just short of halfway: still the same frame")
        XCTAssertEqual(geometry.index(atOffset: 99 + 16.5), 4, "halfway: the next frame")
        XCTAssertEqual(geometry.index(atOffset: 99 - 17), 2)
    }

    func testABounceStaysOnTheEndFrames() {
        let geometry = strip(10)
        XCTAssertEqual(geometry.index(atOffset: -80), 0)
        XCTAssertEqual(geometry.index(atOffset: geometry.maxOffset + 80), 9)
        XCTAssertEqual(geometry.position(atOffset: -80), 0)
        XCTAssertNil(strip(0).index(atOffset: 0))
        XCTAssertEqual(strip(1).index(atOffset: 50), 0)
    }

    func testEveryCrossingOfALongBurstIsSeen() {
        // A fast fling through a 150-frame burst: each frame is crossed in turn, none skipped by the maths.
        let geometry = strip(150)
        var seen: [Int] = []
        var offset = 0.0
        while offset <= geometry.maxOffset {
            if let index = geometry.index(atOffset: offset), seen.last != index { seen.append(index) }
            offset += 7.5
        }
        XCTAssertEqual(seen, Array(0..<150))
    }

    // MARK: Snapping

    func testAScrollComesToRestWithAFrameCentred() {
        let geometry = strip(40)
        XCTAssertEqual(geometry.snappedOffset(99 + 10), 99)
        XCTAssertEqual(geometry.snappedOffset(99 + 20), 132)
        XCTAssertEqual(geometry.snappedOffset(-200), 0)
        XCTAssertEqual(geometry.snappedOffset(10_000), geometry.maxOffset)
        for target in stride(from: 0.0, through: geometry.maxOffset, by: 3.7) {
            let snapped = geometry.snappedOffset(target)
            XCTAssertEqual(snapped.truncatingRemainder(dividingBy: geometry.pitch), 0, accuracy: 0.0001)
            XCTAssertLessThanOrEqual(abs(snapped - target), geometry.pitch / 2 + 0.0001)
        }
    }

    // MARK: Layout

    func testTheCurrentFrameIsCentredAndWide() {
        let geometry = strip(20)
        let cells = geometry.cells(atOffset: geometry.offset(for: 5), visibleWidth: 390)
        let current = try? XCTUnwrap(cells.first { $0.index == 5 })
        XCTAssertEqual(current?.centerX ?? 99, 0, accuracy: 0.0001)
        XCTAssertEqual(current?.width ?? 0, 56, accuracy: 0.0001)
        XCTAssertEqual(current?.emphasis ?? 0, 1, accuracy: 0.0001)
        // Its neighbours are slices, the same distance either side, with the spacing plus the extra gap
        // between their edges and the current one's.
        let left = cells.first { $0.index == 4 }!
        let right = cells.first { $0.index == 6 }!
        XCTAssertEqual(left.width, 31, accuracy: 0.0001)
        XCTAssertEqual(right.width, 31, accuracy: 0.0001)
        XCTAssertEqual(-left.centerX, right.centerX, accuracy: 0.0001)
        XCTAssertEqual(right.centerX - right.width / 2 - 28, 2 + 5, accuracy: 0.0001)
        // Further out, slices sit one pitch apart.
        let further = cells.first { $0.index == 7 }!
        XCTAssertEqual(further.centerX - right.centerX, 33, accuracy: 0.0001)
    }

    func testCellsNeverOverlapAndMoveSmoothlyBetweenFrames() {
        let geometry = strip(30)
        var previous: [Int: Double] = [:]
        for step in 0...330 {
            let offset = Double(step) * 0.5 + geometry.offset(for: 10)
            let cells = geometry.cells(atOffset: offset, visibleWidth: 390)
            for (a, b) in zip(cells, cells.dropFirst()) {
                XCTAssertEqual(b.index, a.index + 1)
                XCTAssertGreaterThanOrEqual((b.centerX - b.width / 2) - (a.centerX + a.width / 2), 2 - 0.0001,
                                            "at offset \(offset)")
            }
            for cell in cells {
                if let before = previous[cell.index] {
                    // Half a point of scrolling never jumps a thumbnail more than a couple of points.
                    XCTAssertLessThan(abs(cell.centerX - before), 3, "frame \(cell.index) at offset \(offset)")
                }
                previous[cell.index] = cell.centerX
            }
        }
    }

    func testHalfwayBothFramesShareTheWidth() {
        let geometry = strip(10)
        let cells = geometry.cells(atOffset: geometry.offset(for: 2) + geometry.pitch / 2, visibleWidth: 390)
        let two = cells.first { $0.index == 2 }!
        let three = cells.first { $0.index == 3 }!
        XCTAssertEqual(two.width, three.width, accuracy: 0.0001)
        XCTAssertEqual(two.width, (31 + 56) / 2, accuracy: 0.0001)
        XCTAssertEqual(-two.centerX, three.centerX, accuracy: 0.0001, "the centre is between them")
    }

    func testALongBurstDrawsOnlyWhatIsOnScreen() {
        let geometry = strip(300)
        let cells = geometry.cells(atOffset: geometry.offset(for: 150), visibleWidth: 390)
        XCTAssertLessThan(cells.count, 20)
        XCTAssertTrue(cells.contains { $0.index == 150 })
        for cell in cells {
            XCTAssertLessThanOrEqual(abs(cell.centerX) - cell.width / 2, 195 + geometry.pitch)
        }
    }

    func testAShortBurstShowsEveryFrame() {
        // Five frames on a 13-inch iPad (88 pt strip, 672 pt wide): all on screen, the first one centred.
        let geometry = PhotoStripMetrics(height: 88).geometry(count: 5)
        let cells = geometry.cells(atOffset: 0, visibleWidth: 672)
        XCTAssertEqual(cells.map(\.index), [0, 1, 2, 3, 4])
        XCTAssertEqual(cells[0].centerX, 0, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(cells[4].centerX + cells[4].width / 2, 336)
    }

    func testABounceMovesTheWholeStrip() {
        let geometry = strip(10)
        let resting = geometry.cells(atOffset: 0, visibleWidth: 390).first { $0.index == 0 }!
        let pulled = geometry.cells(atOffset: -40, visibleWidth: 390).first { $0.index == 0 }!
        XCTAssertEqual(pulled.centerX - resting.centerX, 40, accuracy: 0.0001)
        XCTAssertEqual(pulled.width, 56, accuracy: 0.0001)
    }

    func testAnEmptyStripDrawsNothing() {
        XCTAssertEqual(strip(0).cells(atOffset: 0, visibleWidth: 390), [])
    }

    // MARK: Burst switch and outside changes

    func testAnotherBurstAlwaysJumpsBackToItsCurrentFrame() {
        // After a long burst scrolled far right, a short burst must show its own frames: jump, never keep
        // the old position, and never slide (even with animation allowed, even mid-glide).
        XCTAssertEqual(PhotoStripSync.action(framesChanged: true, count: 6, currentIndex: nil, shownIndex: 37,
                                             userScrolling: false, animated: true), .jump(0))
        XCTAssertEqual(PhotoStripSync.action(framesChanged: true, count: 6, currentIndex: 4, shownIndex: 37,
                                             userScrolling: true, animated: true), .jump(4))
        XCTAssertEqual(PhotoStripSync.action(framesChanged: true, count: 6, currentIndex: 0, shownIndex: 0,
                                             userScrolling: false, animated: false), .jump(0),
                       "the same index in other frames still resets the strip")
    }

    func testRejectingAWholeBurstMovesToTheNextBurstsFrames() {
        // The next burst (longer this time) opens on its first frame with all its frames in the strip.
        let next = strip(42)
        let action = PhotoStripSync.action(framesChanged: true, count: 42, currentIndex: nil, shownIndex: 3,
                                           userScrolling: false, animated: true)
        XCTAssertEqual(action, .jump(0))
        XCTAssertEqual(next.cells(atOffset: next.offset(for: 0), visibleWidth: 390).first?.index, 0)
        XCTAssertEqual(next.index(atOffset: next.maxOffset), 41, "the last frame can be reached")
    }

    func testAnEmptyBurstDoesNothing() {
        XCTAssertEqual(PhotoStripSync.action(framesChanged: true, count: 0, currentIndex: nil, shownIndex: 2,
                                             userScrolling: false, animated: true), .none)
    }

    func testATapOrSwipeSlidesAndReduceMotionJumps() {
        XCTAssertEqual(PhotoStripSync.action(framesChanged: false, count: 20, currentIndex: 7, shownIndex: 6,
                                             userScrolling: false, animated: true), .slide(7))
        XCTAssertEqual(PhotoStripSync.action(framesChanged: false, count: 20, currentIndex: 7, shownIndex: 6,
                                             userScrolling: false, animated: false), .jump(7))
    }

    func testTheStripIsLeftAloneWhenItAlreadyAgreesOrIsUnderTheFinger() {
        XCTAssertEqual(PhotoStripSync.action(framesChanged: false, count: 20, currentIndex: 7, shownIndex: 7,
                                             userScrolling: false, animated: true), .none)
        XCTAssertEqual(PhotoStripSync.action(framesChanged: false, count: 20, currentIndex: 2, shownIndex: 9,
                                             userScrolling: true, animated: true), .none,
                       "the finger owns the strip while it moves")
        XCTAssertEqual(PhotoStripSync.action(framesChanged: false, count: 20, currentIndex: nil, shownIndex: 9,
                                             userScrolling: false, animated: true), .none)
    }

    func testAskingForTheFrameTheStripIsLeavingStopsTheSlideToAnother() {
        // Tap frame 5 (a slide from 0 to 300 starts), then at once frame 0 again: the offset has not moved yet.
        XCTAssertEqual(PhotoStripSync.move(target: 0, offset: 0.2, slidingTo: 300, animated: true), .stop,
                       "the slide to frame 5 must not go on while frame 0 is shown")
        XCTAssertEqual(PhotoStripSync.move(target: 0, offset: 0.2, slidingTo: nil, animated: true), .none)
        XCTAssertEqual(PhotoStripSync.move(target: 300, offset: 299.8, slidingTo: 300, animated: true), .none,
                       "the slide under way already goes there")
        XCTAssertEqual(PhotoStripSync.move(target: 120, offset: 40, slidingTo: 300, animated: true), .go(animated: true))
        XCTAssertEqual(PhotoStripSync.move(target: 120, offset: 40, slidingTo: nil, animated: false), .go(animated: false))
    }
}
