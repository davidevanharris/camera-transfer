import XCTest
@testable import CameraTransfer

/// "Keep Best 1 per Burst": the top-ranked frame of every burst that needs review is kept and the rest rejected,
/// in one step. Synthetic ids only.
final class CullKeepOnePerBurstTests: XCTestCase {
    private func ids(_ burst: String, _ count: Int) -> [CullContentID] {
        (0..<count).map { CullContentID(rawValue: "F|\(burst)-\($0)") }
    }

    private func burst(_ name: String, count: Int = 4, best: Int? = 2, scores: [Double]? = nil,
                       suggestions: [CullSuggestion]? = nil, isReady: Bool = true, needsReview: Bool = true,
                       isStack: Bool = false, isLoneSpecies: Bool = false) -> CullKeepOnePerBurst.Burst {
        let frames = ids(name, count)
        var suggestionMap: [CullContentID: CullSuggestion] = [:]
        var scoreMap: [CullContentID: Double] = [:]
        for (index, id) in frames.enumerated() {
            suggestionMap[id] = suggestions?[index] ?? (index == best ? .best : .soft)
            scoreMap[id] = scores?[index] ?? (index == best ? 1.0 : 0.5)
        }
        return CullKeepOnePerBurst.Burst(id: frames[0], frameIDs: frames, suggestions: suggestionMap, scores: scoreMap,
                                         bestID: best.map { frames[$0] }, isReady: isReady, needsReview: needsReview,
                                         isStack: isStack, isLoneSpecies: isLoneSpecies)
    }

    func testTheTopRankedFrameIsKeptAndTheRestRejected() {
        let b = burst("A")
        let changes = CullKeepOnePerBurst.perBurst(b, decisions: [:], favorites: [])
        XCTAssertEqual(changes[b.frameIDs[2]], .keep)
        XCTAssertEqual(changes.values.filter { $0 == .reject }.count, 3)
    }

    func testAFrameYouKeptIsTheOneAndNothingNewIsKept() {
        let b = burst("A")
        let changes = CullKeepOnePerBurst.perBurst(b, decisions: [b.frameIDs[0]: .keep], favorites: [])
        XCTAssertNil(changes[b.frameIDs[0]], "your keep is never changed")
        XCTAssertEqual(changes[b.frameIDs[2]], .reject, "the suggested best is set aside: you already chose one")
        XCTAssertFalse(changes.values.contains(.keep))
    }

    func testAFavoriteIsNeverRejectedAndCountsAsTheOne() {
        let b = burst("A")
        let changes = CullKeepOnePerBurst.perBurst(b, decisions: [:], favorites: [b.frameIDs[3]])
        XCTAssertNil(changes[b.frameIDs[3]])
        XCTAssertFalse(changes.values.contains(.keep))
        XCTAssertEqual(changes.count, 3)
    }

    func testYourRejectsStayAndTheNextBestIsKeptWhenYouRejectedTheSuggestedBest() {
        let b = burst("A", scores: [0.2, 0.9, 1.0, 0.4])
        let changes = CullKeepOnePerBurst.perBurst(b, decisions: [b.frameIDs[2]: .reject], favorites: [])
        XCTAssertNil(changes[b.frameIDs[2]], "your reject is never changed")
        XCTAssertEqual(changes[b.frameIDs[1]], .keep, "highest score among the undecided frames")
    }

    func testFramesThatFailedOrArePendingAreLeftUndecided() {
        let b = burst("A", suggestions: [.failed, .pending, .best, .soft])
        let changes = CullKeepOnePerBurst.perBurst(b, decisions: [:], favorites: [])
        XCTAssertNil(changes[b.frameIDs[0]])
        XCTAssertNil(changes[b.frameIDs[1]])
        XCTAssertEqual(changes[b.frameIDs[2]], .keep)
        XCTAssertEqual(changes[b.frameIDs[3]], .reject)
    }

    func testABurstIsNeverRejectedWhole() {
        let b = burst("A", count: 2, best: nil, suggestions: [.failed, .failed])
        XCTAssertTrue(CullKeepOnePerBurst.perBurst(b, decisions: [:], favorites: []).isEmpty)
    }

    func testWithoutASuggestedBestTheKeepCandidateThenScoreWins() {
        let b = burst("A", best: nil, scores: [0.9, 0.3, 0.5, 0.8], suggestions: [.soft, .keep, .keep, .nearDuplicate])
        XCTAssertEqual(CullKeepOnePerBurst.perBurst(b, decisions: [:], favorites: [])[b.frameIDs[2]], .keep)
    }

    func testTiesGoToTheEarlierFrame() {
        let b = burst("A", best: nil, scores: [0.5, 0.5, 0.5, 0.5], suggestions: [.keep, .keep, .keep, .keep])
        XCTAssertEqual(CullKeepOnePerBurst.perBurst(b, decisions: [:], favorites: [])[b.frameIDs[0]], .keep)
    }

    func testThePlanSkipsReviewedAnalysingStacksAndLoneSpeciesAndCountsThem() {
        let bursts = [
            burst("A"), burst("B"),
            burst("C", needsReview: false),
            burst("D", isReady: false), burst("E", isReady: false),
            burst("F", isStack: true),
            burst("G", isLoneSpecies: true),
            burst("H", count: 1, best: 0),
        ]
        let plan = CullKeepOnePerBurst.plan(bursts, decisions: [:], favorites: [])
        XCTAssertEqual(plan.burstCount, 2)
        XCTAssertEqual(plan.keepCount, 2)
        XCTAssertEqual(plan.rejectCount, 6)
        XCTAssertEqual(plan.skipped, [.reviewed: 1, .analysing: 2, .stack: 1, .loneSpecies: 1],
                       "a single photo is not a burst and is not counted")
        XCTAssertFalse(plan.changes.keys.contains { $0.rawValue.hasPrefix("F|G") || $0.rawValue.hasPrefix("F|F") })
    }

    func testABurstWithNothingToChangeIsNotCounted() {
        let b = burst("A", count: 2, best: 0)
        let decisions: [CullContentID: CullDecision] = [b.frameIDs[0]: .keep, b.frameIDs[1]: .reject]
        let plan = CullKeepOnePerBurst.plan([b], decisions: decisions, favorites: [])
        XCTAssertTrue(plan.isEmpty)
        XCTAssertEqual(plan.burstCount, 0)
    }

    func testWording() {
        let plan = CullKeepOnePerBurst.plan((0..<14).map { burst("B\($0)") }, decisions: [:], favorites: [])
        XCTAssertEqual(CullKeepOnePerBurstWording.actionTitle(plan), "Keep Best 1 in 14 Bursts")
        XCTAssertEqual(CullKeepOnePerBurstWording.undoTitle(plan), "Kept the best photo in each of 14 bursts")
        XCTAssertTrue(CullKeepOnePerBurstWording.message(plan).hasPrefix("Keeps 14 photos and rejects 42 photos."))
        var skipped = plan
        skipped.skipped = [.analysing: 3, .loneSpecies: 1]
        let message = CullKeepOnePerBurstWording.message(skipped)
        XCTAssertTrue(message.contains("3 bursts still being analyzed"))
        XCTAssertTrue(message.contains("the only burst of a species"))
        XCTAssertEqual(CullKeepOnePerBurstWording.message(CullKeepOnePerBurst.Plan()), "No burst needs it now.")
    }
}
