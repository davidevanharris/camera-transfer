import XCTest
@testable import CameraTransfer

/// The numbers on Keep Best and Accept add up to the burst when a frame was already kept by hand.
final class CullCountsAddUpTests: XCTestCase {
    func testKeepBestSaysWhenYourOwnKeepStays() {
        XCTAssertEqual(CullKeepBestRule.title(count: 1, setsAside: 9, isReady: true, yours: 1),
                       "Keep Best 1 + your 1 \u{00B7} sets 9 aside")
        XCTAssertEqual(CullKeepBestRule.title(count: 2, setsAside: 8, isReady: true, yours: 1),
                       "Keep Best 2 + your 1 \u{00B7} sets 8 aside")
        XCTAssertEqual(CullKeepBestRule.title(count: 1, setsAside: 10, isReady: true), "Keep Best 1 \u{00B7} sets 10 aside")
        XCTAssertEqual(CullKeepBestRule.title(count: 1, setsAside: 9, isReady: false, yours: 1), "Keep Best 1")
        XCTAssertEqual(CullKeepBestRule.accessibilityLabel(count: 1, setsAside: 9, yours: 1),
                       "Keep the best photo and the 1 you kept and set the other 9 aside")
    }

    func testAcceptSaysWhenYourOwnKeepStays() {
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 2, reject: 8), yours: 1), "Accept: Keep 2 + your 1, Reject 8")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 0, reject: 10), yours: 1), "Accept: Keep your 1, Reject 10")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 2, reject: 9)), "Accept: Keep 2, Reject 9")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 0, reject: 0), yours: 1), "Suggestions Accepted")
    }
}
