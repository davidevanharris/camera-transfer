import XCTest
@testable import CameraTransfer

final class CullRankerTests: XCTestCase {
    private let config = CullConfig()

    private func id(_ n: Int) -> CullContentID { CullContentID(rawValue: "f\(n)") }

    private func analysis(_ sharpness: Double, anisotropy: Double = 0.1, area: Double = 0.1,
                          print: [Float]? = nil, method: SubjectMethod = .foregroundMask) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectSharpness = sharpness
        a.motionAnisotropy = anisotropy
        a.subjectArea = area
        a.subjectMethod = method
        a.subjectBox = NormRect(x: 0.3, y: 0.3, width: 0.3, height: 0.3)
        a.meanLuma = 0.45
        a.featurePrint = print.map(FeaturePrintMath.quantize)
        return a
    }

    private func rank(_ values: [FrameAnalysis?], config: CullConfig? = nil, failed: Set<Int> = []) -> [CullContentID: FrameRank] {
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for (index, value) in values.enumerated() {
            if let value { analyses[id(index)] = value }
        }
        return CullRanker.rank(frameIDs: values.indices.map(id), analyses: analyses,
                               failed: Set(failed.map(id)), config: config ?? self.config)
    }

    func testKeeperCountRules() {
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 1, config: config), 1)
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 5, config: config), 1)
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 6, config: config), 2)
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 20, config: config), 2)
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 21, config: config), 3)
        let fixed = CullConfig.make(strictness: 0.5, keepersPerBurst: 4, gapSensitivity: 0.5)
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 3, config: fixed), 4)
        XCTAssertEqual(CullRanker.keeperCount(burstSize: 50, config: fixed), 4)
    }

    func testClassificationInABurst() {
        // 6 frames -> 2 best picks.
        let ranks = rank([analysis(10, print: [1, 0, 0]),
                          analysis(9.5, print: [0, 1, 0]),
                          analysis(5, print: [0, 0, 1]),
                          analysis(2, print: [1, 1, 0]),
                          analysis(9.8, print: [0, 1, 1]),
                          analysis(0.002, print: [1, 0, 1])])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(4)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .keep)
        XCTAssertEqual(ranks[id(2)]?.suggestion, .soft)
        XCTAssertEqual(ranks[id(3)]?.suggestion, .soft)
        XCTAssertEqual(ranks[id(5)]?.suggestion, .unusable)
        XCTAssertEqual(ranks[id(0)]?.sharpnessRank, 1)
        XCTAssertEqual(ranks[id(4)]?.sharpnessRank, 2)
        XCTAssertEqual(ranks[id(0)]?.relativeSharpness ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(ranks[id(2)]?.relativeSharpness ?? 0, 0.5, accuracy: 1e-9)
    }

    func testScoresAreRelativeWithinTheBurst() {
        let low = rank([analysis(0.2), analysis(0.19), analysis(0.05)])
        let high = rank([analysis(200), analysis(190), analysis(50)])
        for index in 0..<3 {
            XCTAssertEqual(low[id(index)]?.suggestion, high[id(index)]?.suggestion)
            XCTAssertEqual(low[id(index)]?.score ?? 0, high[id(index)]?.score ?? 1, accuracy: 1e-9)
        }
        XCTAssertEqual(low[id(0)]?.suggestion, .best)
        XCTAssertEqual(low[id(1)]?.suggestion, .keep)
        XCTAssertEqual(low[id(2)]?.suggestion, .soft)
    }

    func testNearDuplicateOfAPick() {
        let same: [Float] = [1, 0.2, 0]
        let ranks = rank([analysis(10, print: same), analysis(9.7, print: same), analysis(9.6, print: [0, 0, 1])])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .nearDuplicate)
        XCTAssertEqual(ranks[id(2)]?.suggestion, .keep)
    }

    func testStrictnessChangesKeepCandidates() {
        let values = [analysis(10), analysis(8)]  // 80%: score gap ~0.16
        let strict = CullConfig.make(strictness: 1, keepersPerBurst: 0, gapSensitivity: 0.5)
        let lenient = CullConfig.make(strictness: 0, keepersPerBurst: 0, gapSensitivity: 0.5)
        // Strict sets it aside; at 80% of the pick that is within the measure's spread, so it is "looks like
        // the pick", not "soft" (see `CullRanker.softnessCheck`).
        XCTAssertEqual(rank(values, config: strict)[id(1)]?.suggestion, .nearDuplicate)
        XCTAssertEqual(rank(values, config: strict)[id(1)]?.suggestion.suggestedDecision, .reject)
        XCTAssertEqual(rank(values, config: lenient)[id(1)]?.suggestion, .keep)
    }

    func testMotionBlurPenalty() {
        // Equal sharpness; frame 2 is much more anisotropic than the burst median.
        let ranks = rank([analysis(10, anisotropy: 0.1), analysis(10, anisotropy: 0.12), analysis(10, anisotropy: 0.6)])
        XCTAssertLessThan(ranks[id(2)]?.score ?? 1, ranks[id(0)]?.score ?? 0)
        XCTAssertTrue(ranks[id(2)]?.reasons.contains("Possible motion blur") ?? false)
        XCTAssertNotEqual(ranks[id(2)]?.suggestion, .best)
    }

    func testCutOffAndBackgroundPenalties() {
        var cut = analysis(10)
        cut.subjectTouchesEdge = true
        var background = analysis(10)
        background.subjectAtFrameScale = 1
        background.backgroundSharpness = 2
        let ranks = rank([analysis(10), cut, background])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertLessThan(ranks[id(1)]?.score ?? 1, ranks[id(0)]?.score ?? 0)
        XCTAssertLessThan(ranks[id(2)]?.score ?? 1, ranks[id(0)]?.score ?? 0)
        XCTAssertTrue(ranks[id(2)]?.reasons.contains("Background sharper than the subject") ?? false)
    }

    func testSecondPickMustNotBeFarBehind() {
        // 6 frames want 2 picks, but the runner-up is at 20% of the best.
        let ranks = rank([analysis(10), analysis(2), analysis(1.9), analysis(1.8), analysis(1.7), analysis(1.6)])
        XCTAssertEqual(ranks.values.filter { $0.suggestion == .best }.count, 1)
    }

    func testSinglesAndAbsoluteFloor() {
        XCTAssertEqual(rank([analysis(0.5)])[id(0)]?.suggestion, .best)
        XCTAssertEqual(rank([analysis(0.001)])[id(0)]?.suggestion, .unusable)
        var dark = analysis(10)
        dark.meanLuma = 0.01
        XCTAssertEqual(rank([dark])[id(0)]?.suggestion, .unusable)
    }

    func testPendingAndFailedFrames() {
        let ranks = rank([analysis(10), nil, nil], failed: [2])
        XCTAssertEqual(ranks[id(0)]?.suggestion, .best)
        XCTAssertEqual(ranks[id(1)]?.suggestion, .pending)
        XCTAssertEqual(ranks[id(2)]?.suggestion, .failed)
        XCTAssertEqual(CullSuggestion.pending.suggestedDecision, .undecided)
        XCTAssertEqual(CullSuggestion.best.suggestedDecision, .keep)
        XCTAssertEqual(CullSuggestion.keep.suggestedDecision, .keep)
        XCTAssertEqual(CullSuggestion.soft.suggestedDecision, .reject)
        XCTAssertEqual(CullSuggestion.nearDuplicate.suggestedDecision, .reject)
    }
}
