import XCTest
@testable import CameraTransfer

final class NearbyPhotosTests: XCTestCase {
    func testTheWindowIsInTimeOrderWithTheTargetOnce() {
        // before: newest first; after: oldest first and includes the target.
        let ids = NearbyPhotosOrder.merge(before: ["c", "b", "a"], target: "t", after: ["t", "x", "y"])
        XCTAssertEqual(ids, ["a", "b", "c", "t", "x", "y"])
    }

    func testTheTargetIsListedEvenWhenTheFetchDidNotReturnIt() {
        XCTAssertEqual(NearbyPhotosOrder.merge(before: ["a"], target: "t", after: ["x"]), ["a", "t", "x"])
        XCTAssertEqual(NearbyPhotosOrder.merge(before: [], target: "t", after: []), ["t"])
    }

    func testAnItemWithTheSameTimeOnBothSidesIsNotRepeated() {
        XCTAssertEqual(NearbyPhotosOrder.merge(before: ["b", "a"], target: "t", after: ["b", "t", "x"]), ["a", "b", "t", "x"])
    }

    func testTheSummaryCountsEachSide() {
        XCTAssertEqual(NearbyPhotosOrder.summary(ids: ["a", "b", "t", "x"], target: "t"), "2 before, 1 after, by the time each was taken.")
        XCTAssertEqual(NearbyPhotosOrder.summary(ids: ["t"], target: "t"), "No other photos near this one.")
        XCTAssertEqual(NearbyPhotosOrder.summary(ids: ["a"], target: "t"), "")
    }
}
