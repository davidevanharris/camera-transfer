import XCTest
@testable import CameraTransfer

/// The app stopped on a real phone because a time estimate (bytes left divided by a rate close to
/// zero) was too large for Int. None of these may ever trap.
final class SafeNumbersTests: XCTestCase {
    func testSaturatingConversionNeverTraps() {
        XCTAssertEqual(Int(saturating: .infinity), Int.max)
        XCTAssertEqual(Int(saturating: -.infinity), Int.min)
        XCTAssertEqual(Int(saturating: .nan), 0)
        XCTAssertEqual(Int(saturating: 1e300), Int.max)
        XCTAssertEqual(Int(saturating: -1e300), Int.min)
        XCTAssertEqual(Int(saturating: 41.9), 41)
        XCTAssertEqual(Int(saturating: -3.2), -3)
    }

    func testTimeLeftSurvivesAbsurdValues() {
        for seconds in [1e12, 1e19, 1e300, Double.greatestFiniteMagnitude] {
            XCTAssertEqual(ImportDurationText.estimate(seconds), "more than a day")
        }
        XCTAssertEqual(ImportDurationText.estimate(.infinity), "")
        XCTAssertEqual(ImportDurationText.estimate(.nan), "")
        XCTAssertEqual(ImportDurationText.estimate(-5), "")
        XCTAssertEqual(ImportDurationText.estimate(86_399), "about 24 h")
        XCTAssertEqual(ImportDurationText.estimate(600), "about 10 min")
    }

    func testSpeedSurvivesAbsurdValues() {
        XCTAssertFalse(ImportDurationText.speed(bytesPerSecond: 1e300).isEmpty)
        XCTAssertEqual(ImportDurationText.speed(bytesPerSecond: .infinity), "0 MB/s")
        XCTAssertEqual(ImportDurationText.speed(bytesPerSecond: .nan), "0 MB/s")
    }

    func testAnEstimateWithARateCloseToZeroDoesNotTrap() {
        var estimator = ImportETAEstimator()
        let start = Date(timeIntervalSince1970: 1_000_000)
        var input = ImportETAEstimator.Input(cardBytesDone: 60_000_000_000, cardBytesTotal: 60_000_000_000, cardFinished: true,
                                             photosItemsDone: 1_700, photosItemsTotal: 1_916,
                                             photosBytesDone: 50_000_000_000, photosBytesTotal: 60_000_000_000, pipelined: true)
        // Progress that barely moves over a long time: the rates approach zero.
        for step in 0..<400 {
            input.photosItemsDone = 1_700 + (step == 399 ? 1 : 0)
            input.photosBytesDone = 50_000_000_000 + Int64(step == 399 ? 1 : 0)
            _ = estimator.update(input, now: start.addingTimeInterval(Double(step) * 30))
        }
        _ = estimator.estimate(input, now: start.addingTimeInterval(13_000))
    }
}
