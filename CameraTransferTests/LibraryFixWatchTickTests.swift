import XCTest
@testable import CameraTransfer

/// Audit 22: the watch snapshot runs every second only while a job runs.
final class WatchTickTests: XCTestCase {
    func testIntervals() {
        XCTAssertEqual(WatchLink.tickInterval(usable: true, running: true), 1_000_000_000)
        XCTAssertEqual(WatchLink.tickInterval(usable: true, running: false), 5_000_000_000)
        XCTAssertEqual(WatchLink.tickInterval(usable: false, running: true), 10_000_000_000)
    }

    func testCountsStillRead() {
        XCTAssertEqual(WatchSnapshotBuilder.counts(inTitle: "Importing 412 of 732 \u{00B7} step 1 of 2")?.done, 412)
        XCTAssertNil(WatchSnapshotBuilder.counts(inTitle: "step 1 of 2"))
    }
}
