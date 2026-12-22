import XCTest
@testable import CameraTransfer

/// One moment, one or two keepers: a burst of near-identical frames suggests the best frame, plus a
/// second only when it brings something the first lacks. Synthetic analyses only.
final class CullKeepCapTests: XCTestCase {
    private let config = CullConfig()

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(n)") }

    /// A feature print a little away from a shared base: any two of these are about 0.14 apart (above the
    /// old near-duplicate distance of 0.08, below a different look at 0.15).
    private func nearPrint(_ n: Int, look: Int = 0, dims: Int = 40) -> [Float] {
        var values = [Float](repeating: 0, count: dims)
        values[look] = 1
        values[10 + n] = 0.1
        return values
    }

    /// Prints that are far apart (orthogonal): clearly different shots.
    private func distinctPrint(_ n: Int, dims: Int = 40) -> [Float] {
        var values = [Float](repeating: 0, count: dims)
        values[n] = 1
        return values
    }

    private func analysis(_ sharpness: Double, area: Double = 0.1, print: [Float]?) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectSharpness = sharpness
        a.motionAnisotropy = 0.1
        a.subjectArea = area
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
        a.meanLuma = 0.45
        a.featurePrint = print.map(FeaturePrintMath.quantize)
        return a
    }

    private func rank(_ values: [FrameAnalysis?], config: CullConfig? = nil,
                      intentionalBlur: Set<Int> = []) -> [CullContentID: FrameRank] {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, value) in values.enumerated() {
            if let value { analyses[id(index)] = value }
        }
        return CullRanker.rank(frameIDs: values.indices.map(id), analyses: analyses,
                               intentionalBlur: Set(intentionalBlur.map(id)), config: config ?? self.config)
    }

    private func keeps(_ ranks: [CullContentID: FrameRank]) -> [CullContentID] {
        ranks.filter { $0.value.suggestion.suggestedDecision == .keep }.map(\.key).sorted()
    }

    private func twelveNearIdentical() -> [FrameAnalysis?] {
        (0..<12).map { analysis(10 - 0.1 * Double($0), print: nearPrint($0)) }
    }

    /// The rule before the cap: no frame counts as "the same moment" as a better keeper.
    private var uncapped: CullConfig {
        var config = CullConfig()
        config.sameShotDistance = -1
        return config
    }

    // MARK: Root cause

    func testWithoutTheCapEveryNearIdenticalFrameWasAKeep() {
        // The old rule: a frame was a near-duplicate only under 0.08 apart; everything else close in
        // score was a keep candidate. Twelve steady frames came out as "Keep 12".
        let ranks = rank(twelveNearIdentical(), config: uncapped)
        XCTAssertEqual(keeps(ranks).count, 12)
    }

    // MARK: The cap

    func testTwelveNearIdenticalFramesSuggestOneOrTwoKeeps() {
        let ranks = rank(twelveNearIdentical())
        let kept = keeps(ranks)
        XCTAssertTrue((1...2).contains(kept.count), "\(kept.count) keeps")
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        for index in 1..<12 where !kept.contains(id(index)) {
            XCTAssertEqual(ranks[id(index)]?.suggestion, .nearDuplicate)
            XCTAssertEqual(ranks[id(index)]?.why.duplicateOf, id(0))
            XCTAssertEqual(ranks[id(index)]?.why.sameShot, true)
        }
        let counts = CullBulkDecisions.acceptSuggestions(frameIDs: (0..<12).map(id),
                                                         suggestions: ranks.mapValues(\.suggestion), decisions: [:])
        XCTAssertEqual(counts.values.filter { $0 == .keep }.count, kept.count)
        XCTAssertEqual(counts.values.filter { $0 == .reject }.count, 12 - kept.count)
    }

    func testAClearSingleWinnerGivesOneKeep() {
        // The best frame is the sharpest and nothing else adds anything: only it is suggested, even
        // though a burst of 8 asks for two picks.
        let ranks = rank((0..<8).map { analysis($0 == 0 ? 10 : 9.4, print: nearPrint($0)) })
        XCTAssertEqual(keeps(ranks), [id(0)])
        XCTAssertEqual(ranks.values.filter { $0.suggestion == .best }.count, 1)
    }

    func testTwoDifferentStrengthsGiveTwoKeeps() {
        // f0 has the biggest subject and scores best; f1 is the sharpest. Both are suggested, the rest not.
        var values: [FrameAnalysis?] = [analysis(9.5, area: 0.2, print: nearPrint(0)),
                                        analysis(10, area: 0.0, print: nearPrint(1))]
        values += (2..<10).map { analysis(9.2, area: 0.1, print: nearPrint($0)) }
        let ranks = rank(values)
        XCTAssertEqual(keeps(ranks), [id(0), id(1)])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
    }

    func testADifferentPoseIsASecondKeep() {
        var values: [FrameAnalysis?] = [analysis(10, print: nearPrint(0))]
        // About 0.2 from f0: the same moment, a different pose.
        var pose = nearPrint(1)
        pose[10 + 1] = 0.2
        values.append(analysis(9.8, print: pose))
        values += (2..<8).map { analysis(9.7, print: nearPrint($0)) }
        let ranks = rank(values)
        XCTAssertEqual(keeps(ranks), [id(0), id(1)])
    }

    func testDistinctShotsAreLeftAlone() {
        let values: [FrameAnalysis?] = (0..<8).map { analysis(10 - 0.1 * Double($0), print: distinctPrint($0)) }
        let capped = rank(values)
        let old = rank(values, config: uncapped)
        for index in 0..<8 {
            XCTAssertEqual(capped[id(index)]?.suggestion, old[id(index)]?.suggestion)
        }
        XCTAssertEqual(keeps(capped).count, 8)
    }

    func testFramesWithoutFeaturePrintsAreLeftAlone() {
        let values: [FrameAnalysis?] = (0..<8).map { analysis(10 - 0.1 * Double($0), print: nil) }
        XCTAssertEqual(keeps(rank(values)), keeps(rank(values, config: uncapped)))
    }

    func testEachLookOfAMixedGroupKeepsUpToTwo() {
        // Two looks of six frames each (different perches): each look keeps its own best.
        let values: [FrameAnalysis?] = (0..<12).map { index in
            analysis(10 - 0.05 * Double(index), print: nearPrint(index, look: index < 6 ? 0 : 1))
        }
        let ranks = rank(values)
        let firstLook = keeps(ranks).filter { Int($0.rawValue.dropFirst())! < 6 }
        let secondLook = keeps(ranks).filter { Int($0.rawValue.dropFirst())! >= 6 }
        XCTAssertTrue((1...2).contains(firstLook.count))
        XCTAssertTrue((1...2).contains(secondLook.count))
        XCTAssertTrue(firstLook.contains(id(0)))
        XCTAssertTrue(secondLook.contains(id(6)))
    }

    func testFixedKeepersPerBurstSetsTheCap() {
        let one = CullConfig.make(strictness: 0.5, keepersPerBurst: 1, gapSensitivity: 0.5)
        XCTAssertEqual(one.burstKeepCap, 1)
        XCTAssertEqual(CullConfig.make(strictness: 0.5, keepersPerBurst: 0, gapSensitivity: 0.5).burstKeepCap, 2)
        var values: [FrameAnalysis?] = [analysis(9.5, area: 0.2, print: nearPrint(0)),
                                        analysis(10, area: 0.0, print: nearPrint(1))]
        values += (2..<10).map { analysis(9.2, print: nearPrint($0)) }
        XCTAssertEqual(keeps(rank(values, config: one)), [id(0)])
    }

    func testDeliberateBlurMarkedByYouIsNeverCapped() {
        let ranks = rank(twelveNearIdentical(), intentionalBlur: [7])
        XCTAssertEqual(ranks[id(7)]?.suggestion.suggestedDecision, .keep)
    }

    // MARK: Decisions stay yours

    func testManualKeepsArePreserved() {
        let ranks = rank(twelveNearIdentical())
        let frameIDs = (0..<12).map(id)
        let suggestions = ranks.mapValues(\.suggestion)
        XCTAssertEqual(suggestions[id(5)], .nearDuplicate)
        // You kept f5 and rejected f0: accepting changes neither.
        let decisions: [CullContentID: CullDecision] = [id(5): .keep, id(0): .reject]
        let changes = CullBulkDecisions.acceptSuggestions(frameIDs: frameIDs, suggestions: suggestions, decisions: decisions)
        XCTAssertNil(changes[id(5)])
        XCTAssertNil(changes[id(0)])
        // "Reject the Other N" still keeps only what you kept.
        let rest = CullBulkDecisions.keepOnlyKept(frameIDs: frameIDs, decisions: [id(5): .keep])
        XCTAssertEqual(rest.count, 11)
        XCTAssertNil(rest[id(5)])
        XCTAssertTrue(rest.values.allSatisfy { $0 == .reject })
        // The caption says it was your choice.
        XCTAssertEqual(CullExplainer.caption(why: ranks[id(5)]!.why, suggestion: .nearDuplicate, decision: .keep), "Kept by you.")
    }

    // MARK: Not analysed yet

    func testUnanalysedBurstClaimsNoSuggestion() {
        let ranks = rank(Array(repeating: nil, count: 12))
        XCTAssertTrue(ranks.values.allSatisfy { $0.suggestion == .pending })
        let changes = CullBulkDecisions.acceptSuggestions(frameIDs: (0..<12).map(id),
                                                          suggestions: ranks.mapValues(\.suggestion), decisions: [:])
        XCTAssertTrue(changes.isEmpty)
        XCTAssertEqual(CullBulkWording.acceptButtonTitle((keep: 0, reject: 0), isReady: false), "Analyzing\u{2026}")
        // Partly analysed: the button shows no counts until the burst is ready.
        XCTAssertEqual(CullBulkWording.acceptButtonTitle((keep: 1, reject: 3), isReady: false), "Analyzing\u{2026}")
        XCTAssertEqual(CullBulkWording.acceptButtonTitle((keep: 1, reject: 11), isReady: true), "Accept: Keep 1, Reject 11")
    }

    func testPartlyAnalysedBurstLeavesPendingFramesUndecided() {
        var values = twelveNearIdentical()
        for index in 6..<12 { values[index] = nil }
        let ranks = rank(values)
        let changes = CullBulkDecisions.acceptSuggestions(frameIDs: (0..<12).map(id),
                                                          suggestions: ranks.mapValues(\.suggestion), decisions: [:])
        for index in 6..<12 { XCTAssertNil(changes[id(index)]) }
        XCTAssertTrue((1...2).contains(keeps(ranks).count))
    }

    // MARK: Reason

    func testCappedFrameSaysWhy() {
        let ranks = rank(twelveNearIdentical())
        let why = ranks[id(5)]!.why
        let text = CullExplainer.caption(why: why, suggestion: .nearDuplicate, decision: .undecided) { other in
            other == self.id(0) ? "IMG_0001" : nil
        }
        XCTAssertEqual(text, "Looks like IMG_0001, which scored higher.")
        // The pick does not claim capped frames were "slightly softer".
        XCTAssertEqual(ranks[id(0)]?.why.similarSofter, 0)
    }
}
