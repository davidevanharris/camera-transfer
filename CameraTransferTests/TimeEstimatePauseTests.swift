import XCTest
@testable import CameraTransfer

/// After the app was away (no progress report at all for minutes), the time left must not jump to many
/// hours: the pause is not slow work.
final class TimeEstimatePauseTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testAPauseWithNoReportsDoesNotMakeTheFigureRunToHours() {
        var estimate = TimeEstimate()
        let total = 2_000.0
        var done = 0.0
        var second = 0.0
        for _ in 0..<60 {
            second += 1
            done += 1
            estimate.add(done: done, total: total, at: start.addingTimeInterval(second))
        }
        XCTAssertEqual(try XCTUnwrap(estimate.shownSeconds), total - done, accuracy: 60)
        // The app is away for ten minutes: no reports at all. Then the work goes on at the same speed.
        second += 600
        var worst = 0.0
        for _ in 0..<120 {
            second += 1
            done += 1
            estimate.add(done: done, total: total, at: start.addingTimeInterval(second))
            if let shown = estimate.shownSeconds { worst = max(worst, shown / (total - done)) }
        }
        XCTAssertLessThan(worst, 1.5, "the figure after the pause stays near the truth (it was up to 37 times too long)")
        XCTAssertNotNil(estimate.shownSeconds, "a figure comes back once the new rate is known")
    }

    func testRightAfterAPauseItSaysEstimatingRatherThanAnOldFigure() {
        var estimate = TimeEstimate()
        for second in 1...60 { estimate.add(done: Double(second), total: 1_000, at: start.addingTimeInterval(Double(second))) }
        XCTAssertTrue(estimate.isSettled)
        estimate.add(done: 61, total: 1_000, at: start.addingTimeInterval(60 + 900))
        XCTAssertEqual(estimate.text, "Estimating\u{2026}")
    }

    func testImportTimeLeftAfterTheAppWasAway() {
        var left = ImportStageTimeLeft()
        let total: Int64 = 4_000_000_000
        var card: Int64 = 0
        var photos: Int64 = 0
        var second = 0.0
        func step() {
            second += 1
            card += 2_000_000
            photos += 2_000_000
            left.add(cardBytesDone: card, photosBytesDone: photos, bytesTotal: total, cardFinished: false,
                     at: start.addingTimeInterval(second))
        }
        for _ in 0..<60 { step() }
        let before = try? XCTUnwrap(left.seconds)
        XCTAssertNotNil(before)
        second += 1_200
        var worst = 0.0
        for _ in 0..<90 {
            step()
            if let shown = left.seconds { worst = max(worst, shown / (Double(total - photos) / 2_000_000)) }
        }
        XCTAssertLessThan(worst, 1.5, "no hours-long figure after the app comes back")
    }
}
