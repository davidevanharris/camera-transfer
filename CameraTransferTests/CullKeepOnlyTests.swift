import XCTest
@testable import CameraTransfer

/// "Reject the Other N": after you keep one or two frames of a burst yourself, one tap rejects every
/// frame you have not decided. Synthetic ids only.
final class CullKeepOnlyTests: XCTestCase {
    private let ids = (0..<8).map { CullContentID(rawValue: "F|B\($0)") }

    func testNothingIsOfferedUntilYouKeepAFrameYourself() {
        XCTAssertTrue(CullBulkDecisions.keepOnlyKept(frameIDs: ids, decisions: [:]).isEmpty)
        XCTAssertTrue(CullBulkDecisions.keepOnlyKept(frameIDs: ids, decisions: [ids[0]: .reject]).isEmpty,
                      "a reject alone does not offer it")
    }

    func testEveryUndecidedFrameIsRejectedAndYourDecisionsStay() {
        let decisions: [CullContentID: CullDecision] = [ids[2]: .keep, ids[5]: .keep, ids[6]: .reject]
        let changes = CullBulkDecisions.keepOnlyKept(frameIDs: ids, decisions: decisions)
        XCTAssertEqual(Set(changes.keys), [ids[0], ids[1], ids[3], ids[4], ids[7]])
        XCTAssertTrue(changes.values.allSatisfy { $0 == .reject })
        XCTAssertNil(changes[ids[2]], "a frame you kept is never changed")
        XCTAssertNil(changes[ids[6]], "a frame you rejected is never changed")
    }

    func testSuggestedPicksAndFramesNotAnalysedYetAreRejectedToo() {
        // The rule does not look at suggestions at all: a suggested best pick, a keep candidate and a
        // frame still being analysed are all "the rest" once you chose your own frame.
        let changes = CullBulkDecisions.keepOnlyKept(frameIDs: Array(ids.prefix(4)), decisions: [ids[3]: .keep])
        XCTAssertEqual(changes, [ids[0]: .reject, ids[1]: .reject, ids[2]: .reject])
    }

    func testAFavoriteIsNeverRejected() {
        let changes = CullBulkDecisions.keepOnlyKept(frameIDs: Array(ids.prefix(4)), decisions: [ids[0]: .keep],
                                                     favorites: [ids[2]])
        XCTAssertEqual(changes, [ids[1]: .reject, ids[3]: .reject])
    }

    func testNothingLeftToRejectGivesNoChanges() {
        let decisions: [CullContentID: CullDecision] = [ids[0]: .keep, ids[1]: .reject]
        XCTAssertTrue(CullBulkDecisions.keepOnlyKept(frameIDs: Array(ids.prefix(2)), decisions: decisions).isEmpty)
    }

    func testOnlyFramesOfThisBurstAreTouched() {
        let other = CullContentID(rawValue: "F|OTHER")
        let changes = CullBulkDecisions.keepOnlyKept(frameIDs: Array(ids.prefix(3)), decisions: [ids[0]: .keep, other: .undecided])
        XCTAssertNil(changes[other])
        XCTAssertEqual(changes.count, 2)
    }

    func testWording() {
        XCTAssertEqual(CullBulkWording.keepOnlyTitle(rest: 9), "Reject the Other 9")
        XCTAssertEqual(CullBulkWording.keepOnlyTitle(rest: 1), "Reject the Other Photo")
        XCTAssertEqual(CullBulkWording.keepOnlyAccessibilityLabel(kept: 2, rest: 9), "Keep your 2 kept photos and reject the other 9")
        XCTAssertEqual(CullBulkWording.keepOnlyAccessibilityLabel(kept: 1, rest: 1), "Keep your 1 kept photo and reject the other photo")
        XCTAssertEqual(CullBulkWording.keepOnlyDone(kept: 2, rest: 9), "Kept 2, rejected the other 9")
    }
}
