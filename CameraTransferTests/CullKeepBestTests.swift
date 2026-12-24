import XCTest
@testable import CameraTransfer

/// "Keep Best 1" / "Keep Best 2": one tap keeps the top frames by the existing rank and sets the rest
/// aside, never changing a frame you decided or rejecting a favorite. Synthetic ids only.
final class CullKeepBestTests: XCTestCase {
    private let ids = (0..<6).map { CullContentID(rawValue: "F|K\($0)") }

    /// Frame 3 is the pick, then scores fall 4 > 1 > 0 > 5 > 2.
    private var scores: [CullContentID: Double] {
        [ids[0]: 0.6, ids[1]: 0.8, ids[2]: 0.1, ids[3]: 1.2, ids[4]: 0.9, ids[5]: 0.3]
    }

    private var suggestions: [CullContentID: CullSuggestion] {
        [ids[0]: .nearDuplicate, ids[1]: .keep, ids[2]: .soft, ids[3]: .best, ids[4]: .keep, ids[5]: .soft]
    }

    private var ranked: [CullContentID] {
        CullBulkDecisions.rankOrder(frameIDs: ids, picks: [ids[3]], scores: scores, suggestions: suggestions)
    }

    func testRankOrderPutsPicksFirstThenScore() {
        XCTAssertEqual(ranked, [ids[3], ids[4], ids[1], ids[0], ids[5], ids[2]])
    }

    func testRankOrderKeepsPickOrderEvenWhenAScoreIsHigher() {
        // A focus stack's result comes first in `picks` though a source frame may score higher.
        var s = scores
        s[ids[4]] = 5
        let order = CullBulkDecisions.rankOrder(frameIDs: ids, picks: [ids[3]], scores: s, suggestions: suggestions)
        XCTAssertEqual(order.first, ids[3])
    }

    func testRankOrderLeavesOutFramesNotAnalysed() {
        var s = suggestions
        s[ids[4]] = .pending
        s[ids[1]] = .failed
        let order = CullBulkDecisions.rankOrder(frameIDs: ids, picks: [ids[3]], scores: scores, suggestions: s)
        XCTAssertFalse(order.contains(ids[4]))
        XCTAssertFalse(order.contains(ids[1]))
        XCTAssertEqual(order.count, 4)
    }

    func testKeepBestOneKeepsOnlyTheTopFrame() {
        let changes = CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: [:])
        XCTAssertEqual(changes[ids[3]], .keep)
        XCTAssertEqual(changes.values.filter { $0 == .keep }.count, 1)
        XCTAssertEqual(changes.values.filter { $0 == .reject }.count, 5,
                       "a keep candidate (frame 4) is set aside too, unlike Accept Suggestions")
    }

    func testKeepBestTwoKeepsTheTopTwo() {
        let changes = CullBulkDecisions.keepBest(count: 2, ranked: ranked, decisions: [:])
        XCTAssertEqual(Set(changes.filter { $0.value == .keep }.keys), [ids[3], ids[4]])
        XCTAssertEqual(changes.values.filter { $0 == .reject }.count, 4)
    }

    func testYourDecisionsAreNeverChanged() {
        let decisions: [CullContentID: CullDecision] = [ids[2]: .keep, ids[3]: .reject]
        let changes = CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: decisions)
        XCTAssertNil(changes[ids[2]], "a frame you kept stays kept")
        XCTAssertNil(changes[ids[3]], "a frame you rejected stays rejected")
        XCTAssertEqual(changes[ids[4]], .keep, "the best frame you have not rejected is kept")
        XCTAssertEqual(changes.values.filter { $0 == .keep }.count, 1)
    }

    func testAFavoriteIsNeverSetAside() {
        let changes = CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: [:], favorites: [ids[2]])
        XCTAssertNil(changes[ids[2]])
        XCTAssertEqual(changes[ids[3]], .keep)
    }

    func testFramesNotRankedAreNotTouched() {
        let changes = CullBulkDecisions.keepBest(count: 1, ranked: [ids[3], ids[4]], decisions: [:])
        XCTAssertEqual(changes, [ids[3]: .keep, ids[4]: .reject])
    }

    func testNothingWithoutRanksOrCount() {
        XCTAssertTrue(CullBulkDecisions.keepBest(count: 1, ranked: [], decisions: [:]).isEmpty)
        XCTAssertTrue(CullBulkDecisions.keepBest(count: 0, ranked: ranked, decisions: [:]).isEmpty)
    }

    func testAlreadyDoneChangesNothing() {
        let first = CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: [:])
        XCTAssertTrue(CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: first).isEmpty)
    }

    func testRareSpeciesGuardStillApplies() {
        // You rejected every frame but the top one; Keep Best keeps it, so the guard has nothing to undo.
        let decisions = Dictionary(uniqueKeysWithValues: ids.filter { $0 != ids[3] }.map { ($0, CullDecision.reject) })
        let changes = CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: decisions)
        let guarded = RareSighting.guarded(changes, frameIDs: ids, decisions: decisions, best: ids[3])
        XCTAssertEqual(guarded[ids[3]], .keep)
    }

    func testOfferedRule() {
        XCTAssertTrue(CullKeepBestRule.isOffered(count: 1, frameCount: 2, isStack: false))
        XCTAssertFalse(CullKeepBestRule.isOffered(count: 2, frameCount: 2, isStack: false), "Keep Best 2 hidden for a burst of 2")
        XCTAssertTrue(CullKeepBestRule.isOffered(count: 2, frameCount: 3, isStack: false))
        XCTAssertFalse(CullKeepBestRule.isOffered(count: 1, frameCount: 1, isStack: false), "not for a single photo")
        XCTAssertFalse(CullKeepBestRule.isOffered(count: 1, frameCount: 9, isStack: true), "focus stacks as today")
    }

    func testWording() {
        XCTAssertEqual(CullKeepBestRule.title(count: 1, setsAside: 23, isReady: true), "Keep Best 1 \u{00B7} sets 23 aside")
        XCTAssertEqual(CullKeepBestRule.title(count: 2, setsAside: 22, isReady: true), "Keep Best 2 \u{00B7} sets 22 aside")
        XCTAssertEqual(CullKeepBestRule.title(count: 1, setsAside: 0, isReady: true), "Keep Best 1")
        XCTAssertEqual(CullKeepBestRule.title(count: 1, setsAside: 5, isReady: false), "Keep Best 1")
        XCTAssertEqual(CullKeepBestRule.accessibilityLabel(count: 1, setsAside: 23), "Keep the best photo and set the other 23 aside")
        XCTAssertEqual(CullKeepBestRule.accessibilityLabel(count: 2, setsAside: 1), "Keep the best 2 photos and set the other photo aside")
        XCTAssertEqual(CullKeepBestRule.doneMessage(count: 1, kept: 1, setAside: 23), "Kept the best photo, set 23 aside")
        XCTAssertEqual(CullKeepBestRule.doneMessage(count: 2, kept: 2, setAside: 4), "Kept the best 2, set 4 aside")
    }

    func testKeysOneAndTwo() {
        XCTAssertEqual(CullKeyMap.action(for: .character("1")), .keepBest1)
        XCTAssertEqual(CullKeyMap.action(for: .character("2")), .keepBest2)
        XCTAssertNil(CullKeyMap.action(for: .character("1"), modifiers: .command), "⌘1 stays the shell's")
        XCTAssertTrue(CullKeyMap.help.contains { $0.action == .keepBest1 })
    }
}
