import XCTest
@testable import CameraTransfer

/// The keep buttons ("Keep Best 1", "Keep Your 2", "Keep Your 2 + Best 1"): their words, that their numbers come from
/// the change itself and add up to the burst, that they never touch a frame you decided, when Accept Suggestions is
/// hidden, and the marks of a kept pick. Synthetic ids only.
final class CullKeepChoicesTests: XCTestCase {
    private let ids = (0..<10).map { CullContentID(rawValue: "F|SYN\($0)") }

    private func plan(_ decisions: [CullContentID: CullDecision] = [:], favorites: Set<CullContentID> = [],
                      ranked: [CullContentID]? = nil, frames: [CullContentID]? = nil,
                      isStack: Bool = false, isReady: Bool = true) -> [CullKeepChoice] {
        CullKeepChoices.plan(frameIDs: frames ?? ids, ranked: ranked ?? ids, decisions: decisions, favorites: favorites,
                             isStack: isStack, isReady: isReady)
    }

    // MARK: State 1: nothing kept by hand

    func testKeepBestTitlesAndSecondLines() {
        let choices = plan()
        XCTAssertEqual(choices.map(\.title), ["Keep Best 1", "Keep Best 2"])
        XCTAssertEqual(choices.map(\.secondLine), ["rejects the other 9", "rejects the other 8"])
        XCTAssertEqual(choices[0].changes[ids[0]], .keep)
        XCTAssertEqual(choices[0].accessibilityLabel, "Keep the best photo, and reject the other 9.")
        XCTAssertEqual(choices[1].accessibilityLabel, "Keep the best 2 photos, and reject the other 8.")
        XCTAssertEqual(choices[0].doneMessage, "Kept the best 1, rejected 9")
    }

    func testNoSecondLineWhenNothingIsRejectedOrBeforeAnalysis() {
        // A burst of 2: Keep Best 2 is not offered; Keep Best 1 rejects the other.
        let two = plan(ranked: Array(ids.prefix(2)), frames: Array(ids.prefix(2)), isReady: true)
        XCTAssertEqual(two.map(\.title), ["Keep Best 1"])
        XCTAssertEqual(two.first?.secondLine, "rejects the other 1")
        // Every other frame already rejected by you: no second line.
        var rejected: [CullContentID: CullDecision] = [:]
        for id in ids.dropFirst() { rejected[id] = .reject }
        let onlyBest = plan(rejected)
        XCTAssertNil(onlyBest.first?.secondLine)
        XCTAssertEqual(onlyBest.map(\.title), ["Keep Best 1"], "Keep Best 2 would do the same, so it is not offered")
        // Still analysing: the title only, nothing to do yet.
        let waiting = plan(isReady: false)
        XCTAssertEqual(waiting.map(\.title), ["Keep Best 1", "Keep Best 2"])
        XCTAssertTrue(waiting.allSatisfy { $0.secondLine == nil && $0.changes.isEmpty })
        XCTAssertTrue(waiting[0].accessibilityLabel.hasSuffix("Available once this burst is analyzed."))
    }

    // MARK: State 2: you kept frames by hand

    func testYourTitlesAndSecondLines() {
        let choices = plan([ids[5]: .keep])
        XCTAssertEqual(choices.map(\.title), ["Keep Your 1", "Keep Your 1 + Best 1", "Keep Your 1 + Best 2"])
        XCTAssertEqual(choices.map(\.secondLine), ["rejects the other 9", "keeps 2, rejects 8", "keeps 3, rejects 7"])
        XCTAssertEqual(choices[0].accessibilityLabel, "Keep the photo you kept, and reject the other 9.")
        XCTAssertEqual(choices[1].accessibilityLabel, "Keep the photo you kept and the best other photo, 2 in all, and reject the other 8.")
        XCTAssertEqual(choices[2].accessibilityLabel, "Keep the photo you kept and the best 2 other photos, 3 in all, and reject the other 7.")
        XCTAssertEqual(choices[1].doneMessage, "Kept your 1 and the best 1, rejected 8")
        XCTAssertEqual(choices[0].doneMessage, "Kept your 1, rejected 9")
        XCTAssertFalse(choices.contains { $0.title.contains("Keep Best") }, "the old titles are gone")
    }

    func testYourPlusBestKeepsTheBestFramesYouHaveNotDecided() {
        // You kept the best frame and rejected the second: "+ Best 1" is the third, "+ Best 2" the third and fourth.
        let decisions: [CullContentID: CullDecision] = [ids[0]: .keep, ids[1]: .reject, ids[7]: .keep]
        let choices = plan(decisions)
        XCTAssertEqual(choices.map(\.title), ["Keep Your 2", "Keep Your 2 + Best 1", "Keep Your 2 + Best 2"])
        XCTAssertEqual(Set(choices[1].changes.filter { $0.value == .keep }.keys), [ids[2]])
        XCTAssertEqual(Set(choices[2].changes.filter { $0.value == .keep }.keys), [ids[2], ids[3]])
        for choice in choices {
            for id in decisions.keys { XCTAssertNil(choice.changes[id], "\(choice.title) never touches a frame you decided") }
        }
        // 2 yours + 2 best, the other 5 undecided rejected, 1 rejected by you: 10.
        XCTAssertEqual(choices[2].secondLine, "keeps 4, rejects 5")
    }

    func testPlusBestNeedsThatManyFramesAndNeverMoreThanThreeButtons() {
        // One undecided frame left: Your K and + Best 1 only.
        var decisions: [CullContentID: CullDecision] = [:]
        for id in ids.prefix(9) { decisions[id] = .keep }
        let choices = plan(decisions)
        XCTAssertEqual(choices.map(\.title), ["Keep Your 9", "Keep Your 9 + Best 1"])
        XCTAssertEqual(choices[1].secondLine, "keeps 10")
        XCTAssertLessThanOrEqual(plan([ids[0]: .keep]).count, CullKeepChoices.maximum)
        // Nothing left to decide: no buttons.
        decisions[ids[9]] = .reject
        XCTAssertTrue(plan(decisions).isEmpty)
        // A focus stack: Keep Your K only.
        XCTAssertEqual(plan([ids[0]: .keep], isStack: true).map(\.title), ["Keep Your 1"])
        // Not ranked yet: Keep Your K only (it needs no ranking).
        XCTAssertEqual(plan([ids[0]: .keep], isReady: false).map(\.title), ["Keep Your 1"])
    }

    // MARK: The numbers add up

    func testNumbersAddUpOverManySmallBursts() {
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<400 {
            let count = Int.random(in: 2...7, using: &generator)
            let frames = Array(ids.prefix(count))
            let ranked = frames.shuffled(using: &generator)
            var decisions: [CullContentID: CullDecision] = [:]
            var favorites: Set<CullContentID> = []
            for id in frames {
                switch Int.random(in: 0..<5, using: &generator) {
                case 0: decisions[id] = .keep
                case 1: decisions[id] = .reject
                case 2: decisions[id] = .keep; favorites.insert(id)      // a heart always keeps
                default: break
                }
            }
            let rejectedByYou = frames.filter { decisions[$0] == .reject }.count
            let keptByYou = frames.filter { decisions[$0] == .keep }.count
            let choices = CullKeepChoices.plan(frameIDs: frames, ranked: ranked, decisions: decisions, favorites: favorites,
                                               isStack: false, isReady: true)
            XCTAssertLessThanOrEqual(choices.count, CullKeepChoices.maximum)
            for choice in choices {
                for (id, _) in choice.changes {
                    XCTAssertEqual(decisions[id] ?? .undecided, .undecided, "\(choice.title) changes only frames you left")
                    XCTAssertFalse(favorites.contains(id) && choice.changes[id] == .reject, "a favorite is never rejected")
                }
                XCTAssertEqual(choice.keeps + choice.rejects + rejectedByYou, count,
                               "\(choice.title): keeps \(choice.keeps) + rejects \(choice.rejects) + \(rejectedByYou) rejected = \(count)")
                switch choice.kind {
                case .best(let best):
                    XCTAssertEqual(keptByYou, 0)
                    XCTAssertLessThanOrEqual(choice.newKeeps, best)
                case .yours(let kept):
                    XCTAssertEqual(kept, keptByYou)
                    XCTAssertEqual(choice.newKeeps, 0)
                case .yoursPlusBest(let kept, let best):
                    XCTAssertEqual(kept + best, choice.keeps, "the title's numbers add up to \"keeps\"")
                    XCTAssertEqual(choice.newKeeps, best)
                }
            }
            // Each button differs from the one before it.
            for (a, b) in zip(choices, choices.dropFirst()) { XCTAssertNotEqual(a.changes, b.changes) }
        }
    }

    // MARK: Accept Suggestions

    func testAcceptIsHiddenExactlyWhenAButtonDoesTheSame() {
        let choices = plan()
        let sameAsBest2 = choices[1].changes
        XCTAssertTrue(CullKeepChoices.acceptIsRedundant(acceptChanges: sameAsBest2, choices: choices))
        // Keeps 3, or leaves a frame undecided: different, so it stays.
        var keepsThree = sameAsBest2
        keepsThree[ids[2]] = .keep
        XCTAssertFalse(CullKeepChoices.acceptIsRedundant(acceptChanges: keepsThree, choices: choices))
        var leavesOne = sameAsBest2
        leavesOne[ids[9]] = nil
        XCTAssertFalse(CullKeepChoices.acceptIsRedundant(acceptChanges: leavesOne, choices: choices))
        // Nothing to accept is not "the same" (it is disabled, as before).
        XCTAssertFalse(CullKeepChoices.acceptIsRedundant(acceptChanges: [:], choices: choices))
    }

    func testRareSpeciesGuardAppliesToKeepBest() {
        let guarded = CullKeepChoices.plan(frameIDs: ids, ranked: ids, decisions: [:], favorites: [], isStack: false, isReady: true) {
            $0.filter { $0.key != self.ids[9] }
        }
        XCTAssertNil(guarded[0].changes[ids[9]])
        XCTAssertEqual(guarded[0].secondLine, "rejects the other 8")
    }

    // MARK: Marks

    func testAKeptPickShowsBothMarks() {
        XCTAssertEqual(CullFrameMark.marks(suggestion: .best, decision: .keep), [.keptByYou, .suggestedBest])
        XCTAssertEqual(CullFrameMark.marks(suggestion: .keep, decision: .keep), [.keptByYou], "a kept frame that is not a pick: keep only")
        XCTAssertEqual(CullFrameMark.marks(suggestion: .soft, decision: .keep), [.keptByYou])
        XCTAssertEqual(CullFrameMark.marks(suggestion: .best, decision: .undecided), [.suggestedBest])
        XCTAssertEqual(CullFrameMark.marks(suggestion: .best, decision: .reject), [.rejectedByYou])
        XCTAssertEqual(CullFrameMark.suggestedBest.symbol, "star.circle", "the pick's outlined mark")
        XCTAssertEqual(CullFrameMark.keptByYou.symbol, "checkmark.circle.fill")
    }

    // MARK: Keys

    func testKeysFollowTheButtonsByPosition() {
        XCTAssertEqual(CullKeyMap.action(for: .character("1"), modifiers: .shift), .keepChoice1)
        XCTAssertEqual(CullKeyMap.action(for: .character("2"), modifiers: .shift), .keepChoice2)
        XCTAssertEqual(CullKeyMap.action(for: .character("3"), modifiers: .shift), .keepChoice3)
        XCTAssertEqual(CullKeyMap.action(for: .character("#")), .keepChoice3)
        XCTAssertEqual(CullKeyMap.action(for: .character("3")), .rate3, "3 alone still rates")
    }
}
