import XCTest
@testable import CameraTransfer

/// The numbers on Keep Best and Accept add up to the burst when a frame was already kept by hand.
final class CullCountsAddUpTests: XCTestCase {
    func testKeepBestSaysWhenYourOwnKeepStays() {
        // Once you kept a frame yourself the buttons say "Your" and count your keep in "keeps".
        let ids = (0..<11).map { CullContentID(rawValue: "F|C\($0)") }
        let choices = CullKeepChoices.plan(frameIDs: ids, ranked: ids, decisions: [ids[4]: .keep], favorites: [],
                                           isStack: false, isReady: true)
        XCTAssertEqual(choices.map(\.title), ["Keep Your 1", "Keep Your 1 + Best 1", "Keep Your 1 + Best 2"])
        XCTAssertEqual(choices.map(\.secondLine), ["rejects the other 10", "keeps 2, rejects 9", "keeps 3, rejects 8"])
        XCTAssertEqual(CullKeepChoices.plan(frameIDs: ids, ranked: ids, decisions: [:], favorites: [], isStack: false,
                                            isReady: true).first?.secondLine, "rejects the other 10")
        XCTAssertEqual(CullKeepChoices.plan(frameIDs: ids, ranked: ids, decisions: [ids[4]: .keep], favorites: [], isStack: false,
                                            isReady: false).map(\.title), ["Keep Your 1"])
        XCTAssertEqual(choices[1].accessibilityLabel,
                       "Keep the photo you kept and the best other photo, 2 in all, and reject the other 9.")
    }

    func testAcceptSaysWhenYourOwnKeepStays() {
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 2, reject: 8), yours: 1), "Accept: Keep 3, Reject 8")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 0, reject: 10), yours: 1), "Accept: Keep 1, Reject 10")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 2, reject: 9)), "Accept: Keep 2, Reject 9")
        XCTAssertEqual(CullBulkWording.acceptTitle((keep: 0, reject: 0), yours: 1), "Suggestions Accepted")
    }
}
