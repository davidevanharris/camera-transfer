import XCTest
@testable import CameraTransfer

/// The import's time-left line stays sensible while the card is read and Photos has taken little.
final class ImportTimeLeftTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testBurstyProgressDoesNotRunToThousandsOfHours() {
        // A block lands every 5 s; four reports a second in between show no change.
        var estimate = TimeEstimate()
        var done = 0.0
        for tick in 0...240 {
            if tick % 20 == 0 { done += 10 }
            estimate.add(done: done, total: 2_000, at: start.addingTimeInterval(Double(tick) * 0.25))
        }
        // 2 per second on average, about 1,870 left: roughly 16 minutes.
        let seconds = try? XCTUnwrap(estimate.shownSeconds)
        XCTAssertNotNil(seconds)
        XCTAssertGreaterThan(seconds ?? 0, 600)
        XCTAssertLessThan(seconds ?? .infinity, 1_500)
    }

    func testAStallKeepsTheFigureInsteadOfInventingOne() {
        var estimate = TimeEstimate()
        for second in 0...40 { estimate.add(done: Double(second) * 10, total: 10_000, at: start.addingTimeInterval(Double(second))) }
        let before = estimate.shownSeconds
        XCTAssertNotNil(before)
        for second in 41...200 { estimate.add(done: 400, total: 10_000, at: start.addingTimeInterval(Double(second))) }
        // The figure grows while the speed drops, then stays put: never thousands of hours.
        XCTAssertLessThan(estimate.shownSeconds ?? .infinity, 86_400)
        XCTAssertFalse(estimate.isMoving(within: 15))
        // Work resumes at the old speed: back to about 16 minutes within the window.
        for second in 201...260 { estimate.add(done: 400 + Double(second - 200) * 10, total: 10_000, at: start.addingTimeInterval(Double(second))) }
        XCTAssertLessThan(estimate.shownSeconds ?? .infinity, 1_500)
    }

    func testPastADayThereIsNoFigure() {
        XCTAssertEqual(TimeEstimate.text(seconds: 2_975 * 3_600), "More than a day left")
        XCTAssertEqual(TimeEstimate.text(seconds: 3 * 3_600), "About 3 h left")
    }

    func testWhileTheCardIsReadTheCardSetsTheFigure() {
        // The card reads 10 MB a second; Photos has only taken the first few files.
        var left = ImportStageTimeLeft()
        let total: Int64 = 60_000_000_000
        for second in 0...60 {
            left.add(cardBytesDone: Int64(second) * 10_000_000, photosBytesDone: second < 3 ? Int64(second) * 20_000_000 : 40_000_000,
                     bytesTotal: total, cardFinished: false, at: start.addingTimeInterval(Double(second)))
        }
        let seconds = left.seconds ?? .infinity
        // About 59.4 GB left at 10 MB a second: about 99 minutes.
        XCTAssertGreaterThan(seconds, 80 * 60)
        XCTAssertLessThan(seconds, 120 * 60)
        XCTAssertTrue(left.text.hasPrefix("About 1 h"))
    }

    func testAfterTheCardPhotosSetsTheFigure() {
        var left = ImportStageTimeLeft()
        let total: Int64 = 1_000_000_000
        for second in 0...60 {
            left.add(cardBytesDone: total, photosBytesDone: Int64(second) * 5_000_000, bytesTotal: total,
                     cardFinished: true, at: start.addingTimeInterval(Double(second)))
        }
        // 700 MB left at 5 MB a second: about 2 minutes.
        XCTAssertEqual(left.text, "About 2 min left")
    }

    func testNoFigureBeforeAnythingIsMeasured() {
        XCTAssertEqual(ImportStageTimeLeft().text, "Estimating\u{2026}")
    }
}
