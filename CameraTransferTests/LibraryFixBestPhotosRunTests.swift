import XCTest
@testable import CameraTransfer

/// Audit 29: a saved Best Photos run without the fields added later still opens.
final class BestPhotosRunDecodingTests: XCTestCase {
    func testOldRecordWithOnlyTheEssentialsDecodes() throws {
        let id = UUID()
        let json = """
        {"id":"\(id.uuidString)","start":0,"end":86400,"amount":20}
        """
        let run = try JSONDecoder().decode(BestPhotosRun.self, from: Data(json.utf8))
        XCTAssertEqual(run.id, id)
        XCTAssertEqual(run.amount, 20)
        XCTAssertEqual(run.state, .analysing)
        XCTAssertTrue(run.picks.isEmpty)
        XCTAssertNil(run.title)
        XCTAssertTrue(run.isUsable)
    }

    func testRoundTripKeepsEverything() throws {
        let run = BestPhotosRun(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 86_400), amount: 40,
                                state: .finished, done: 10, total: 12, albumName: "Trip", newFavoriteCount: 3, title: "Weekend")
        let back = try JSONDecoder().decode(BestPhotosRun.self, from: JSONEncoder().encode(run))
        XCTAssertEqual(back, run)
    }
}
