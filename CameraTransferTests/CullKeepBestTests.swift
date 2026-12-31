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
        // The keep buttons' words (CullKeepChoice): a title and the result on a second line.
        let best1 = CullKeepChoice(kind: .best(1), changes: changes(keep: 1, reject: 23), isReady: true)
        let best2 = CullKeepChoice(kind: .best(2), changes: changes(keep: 2, reject: 1), isReady: true)
        XCTAssertEqual(best1.title, "Keep Best 1")
        XCTAssertEqual(best1.secondLine, "rejects the other 23")
        XCTAssertEqual(best2.title, "Keep Best 2")
        XCTAssertEqual(CullKeepChoice(kind: .best(1), changes: changes(keep: 1, reject: 0), isReady: true).secondLine, nil)
        XCTAssertNil(CullKeepChoice(kind: .best(1), changes: [:], isReady: false).secondLine)
        XCTAssertEqual(best1.accessibilityLabel, "Keep the best photo, and reject the other 23.")
        XCTAssertEqual(best2.accessibilityLabel, "Keep the best 2 photos, and reject the other photo.")
        XCTAssertEqual(best1.doneMessage, "Kept the best 1, rejected 23")
        XCTAssertEqual(CullKeepChoice(kind: .best(2), changes: changes(keep: 2, reject: 4), isReady: true).doneMessage, "Kept the best 2, rejected 4")
    }

    /// Synthetic changes: `keep` frames kept, `reject` rejected.
    private func changes(keep: Int, reject: Int) -> [CullContentID: CullDecision] {
        var result: [CullContentID: CullDecision] = [:]
        for index in 0..<(keep + reject) { result[CullContentID(rawValue: "F|W\(index)")] = index < keep ? .keep : .reject }
        return result
    }

    func testRankOrderTiesKeepTheBurstOrderAndUnscoredFramesGoLast() {
        let scores: [CullContentID: Double] = [ids[0]: 0.5, ids[1]: 0.9, ids[2]: 0.5, ids[4]: 0.5]
        let suggestions = Dictionary(uniqueKeysWithValues: ids.map { ($0, CullSuggestion.keep) })
        let order = CullBulkDecisions.rankOrder(frameIDs: ids, picks: [], scores: scores, suggestions: suggestions)
        XCTAssertEqual(order, [ids[1], ids[0], ids[2], ids[4], ids[3], ids[5]])
    }

    func testRankOrderIgnoresPicksFromAnotherBurst() {
        let stranger = CullContentID(rawValue: "F|OTHER")
        let order = CullBulkDecisions.rankOrder(frameIDs: ids, picks: [stranger, ids[3]], scores: scores, suggestions: suggestions)
        XCTAssertFalse(order.contains(stranger))
        XCTAssertEqual(order.first, ids[3])
        XCTAssertEqual(order.count, ids.count)
    }

    func testKeepBestMoreThanRankedKeepsThemAllAndSetsNothingAside() {
        let changes = CullBulkDecisions.keepBest(count: 2, ranked: [ids[3]], decisions: [:])
        XCTAssertEqual(changes, [ids[3]: .keep])
    }

    func testKeepBestCountsAFrameYouAlreadyKeptAmongTheBest() {
        // You kept the top frame: Keep Best 1 only sets the undecided rest aside.
        let changes = CullBulkDecisions.keepBest(count: 1, ranked: ranked, decisions: [ids[3]: .keep])
        XCTAssertNil(changes[ids[3]])
        XCTAssertEqual(changes.values.filter { $0 == .keep }.count, 0)
        XCTAssertEqual(changes.values.filter { $0 == .reject }.count, 5)
    }

    func testEveryFrameRejectedByYouChangesNothing() {
        let decisions = Dictionary(uniqueKeysWithValues: ids.map { ($0, CullDecision.reject) })
        XCTAssertTrue(CullBulkDecisions.keepBest(count: 2, ranked: ranked, decisions: decisions).isEmpty)
    }

    func testNotOfferedForFocusStacksOrExposureBrackets() {
        let burst = CullBurstState(burst: Burst(frameIDs: ids, startTime: nil, cameraKey: "T"), ranks: [:], isReady: true)
        XCTAssertTrue(CullKeepBestRule.isOffered(count: 1, burst: burst))
        XCTAssertTrue(CullKeepBestRule.isOffered(count: 2, burst: burst))
        // An exposure bracket is carried as a stack set with every frame a source and no stacked result.
        var bracket = burst
        bracket.stack = FocusStackSet(sources: ids, result: nil, resultCertain: false, evidence: .metadata)
        XCTAssertFalse(CullKeepBestRule.isOffered(count: 1, burst: bracket))
        XCTAssertFalse(CullKeepBestRule.isOffered(count: 2, burst: bracket))
        var stack = burst
        stack.stack = FocusStackSet(sources: Array(ids.dropLast()), result: ids[5], resultCertain: true, evidence: .metadata)
        XCTAssertFalse(CullKeepBestRule.isOffered(count: 1, burst: stack))
    }

    func testDoneMessageWhenNothingIsSetAside() {
        XCTAssertEqual(CullKeepChoice(kind: .best(1), changes: changes(keep: 1, reject: 0), isReady: true).doneMessage, "Kept the best 1")
        XCTAssertEqual(CullKeepChoice(kind: .best(2), changes: [:], isReady: true).doneMessage, "Nothing changed")
        XCTAssertEqual(CullKeepChoice(kind: .best(1), changes: changes(keep: 1, reject: 0), isReady: true).accessibilityLabel, "Keep the best photo.")
    }

    func testFullScreenKeysOneAndTwoStayCompare() {
        // In the full-screen viewer 1 and 2 choose a side in Compare 2; Keep Best never takes them there.
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("1")), .compare(.keepAOnly))
        XCTAssertEqual(CullFullScreenCommand.command(for: .character("2")), .compare(.keepBOnly))
    }

    func testKeysOneAndTwo() {
        // Shift with 1 or 2 (the number keys alone rate the photo).
        XCTAssertEqual(CullKeyMap.action(for: .character("1"), modifiers: .shift), .keepChoice1)
        XCTAssertEqual(CullKeyMap.action(for: .character("2"), modifiers: .shift), .keepChoice2)
        XCTAssertEqual(CullKeyMap.action(for: .character("1")), .rate1)
        XCTAssertNil(CullKeyMap.action(for: .character("1"), modifiers: .command), "⌘1 stays the shell's")
        XCTAssertTrue(CullKeyMap.help.contains { $0.action == .keepChoice1 })
    }
}
