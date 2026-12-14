import XCTest
@testable import CameraTransfer

/// Your taste: the example store, the fitter, merging, guard rails when applied, and the text.
final class TasteTests: XCTestCase {
    private let sep = TasteFeature.separation.rawValue
    private let sharp = TasteFeature.sharpness.rawValue

    /// A synthetic user who prefers the smoother background (separation) whatever the sharpness, while
    /// the app's score prefers the sharper frame.
    private func syntheticExamples(_ count: Int, kind: SubjectKind = .plant, seed: UInt64 = 11) -> [TasteExample] {
        var rng = CullTestSupport.LCG(state: seed)
        var result: [TasteExample] = []
        for index in 0..<count {
            let dSep = rng.normal(sigma: 1)
            let dSharp = rng.normal(sigma: 0.5)
            // The chosen frame is the one with more separation.
            let sign: Double = dSep >= 0 ? 1 : -1
            let chosen = [sep: 1 + sign * dSep / 2, sharp: -3 + sign * dSharp / 2]
            let passed = [sep: 1 - sign * dSep / 2, sharp: -3 - sign * dSharp / 2]
            result.append(.pair(kind: kind, decision: .keptOverPick, chosen: chosen, passed: passed,
                                scoreDifference: 0.25 * sign * dSharp, date: Date(timeIntervalSince1970: 1_800_000_000),
                                id: "ex\(seed)-\(index)"))
        }
        return result
    }

    private var now: Date { Date(timeIntervalSince1970: 1_800_000_000) }

    func testFitterRecoversThePreference() throws {
        let model = TasteFitter.fit(syntheticExamples(80), now: now)
        let plant = try XCTUnwrap(model.kinds[.plant])
        XCTAssertGreaterThan(plant.coefficients[sep] ?? 0, 0.5, "\(plant.coefficients)")
        XCTAssertLessThan(plant.coefficients[sharp] ?? 0, 0, "the user discounts sharpness compared with the app")
        XCTAssertEqual(model.counts[.plant], 80)
        XCTAssertNil(model.kinds[.landscape], "other kinds unchanged")
        XCTAssertEqual(TasteFitter.fit(syntheticExamples(80), now: now), model, "deterministic")
    }

    func testNothingChangesBelowTheMinimum() {
        let model = TasteFitter.fit(syntheticExamples(29), now: now)
        XCTAssertTrue(model.isEmpty)
        XCTAssertEqual(model.counts[.plant], 29)
    }

    func testCoefficientsAreBounded() throws {
        var config = TasteConfig()
        config.regularisation = 0.001
        let plant = try XCTUnwrap(TasteFitter.fit(syntheticExamples(200), now: now, config: config).kinds[.plant])
        for value in plant.coefficients.values {
            XCTAssertLessThanOrEqual(abs(value), config.maxCoefficient + 1e-9)
        }
    }

    func testSharpnessGateRelaxesOnlyWithConsistentSofterChoices() throws {
        let fitted = try XCTUnwrap(TasteFitter.fit(syntheticExamples(80), now: now).kinds[.plant])
        // About half the synthetic choices were softer, down to well below 75%: the gate relaxes to its floor.
        XCTAssertGreaterThanOrEqual(fitted.sharpnessGate, TasteConfig().lowestGate)
        XCTAssertLessThanOrEqual(fitted.sharpnessGate, TasteConfig().defaultGate)
        var sharpOnly = syntheticExamples(40)
        for index in sharpOnly.indices { sharpOnly[index].sharpnessRatio = 1.2 }
        let strict = try XCTUnwrap(TasteFitter.fit(sharpOnly, now: now).kinds[.plant])
        XCTAssertEqual(strict.sharpnessGate, TasteConfig().defaultGate)
        XCTAssertFalse(strict.gateLearned)
    }

    // MARK: Store

    func testStoreRoundTripDeduplicatesAndResetsPerKind() {
        let directory = CullTestSupport.temporaryDirectory()
        let store = TasteStore(directory: directory)
        let plants = syntheticExamples(5)
        let scenes = syntheticExamples(3, kind: .landscape, seed: 99)
        store.append(plants)
        store.append(scenes)
        store.append(plants[0])  // same id: ignored
        XCTAssertEqual(TasteStore(directory: directory).examples.count, 8, "read back from the file")
        store.reset(kind: .plant)
        XCTAssertEqual(TasteStore(directory: directory).examples.map(\.kind), [.landscape, .landscape, .landscape])
        store.reset()
        XCTAssertEqual(TasteStore(directory: directory).examples.count, 0)
    }

    func testUnreadableFileIsMovedAsideNotOverwritten() throws {
        let directory = CullTestSupport.temporaryDirectory()
        let garbage = Data("not a taste file\n{]".utf8)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try garbage.write(to: directory.appendingPathComponent("taste.jsonl"))
        let store = TasteStore(directory: directory)
        XCTAssertEqual(store.examples.count, 0)
        let aside = try XCTUnwrap(store.movedAside)
        XCTAssertEqual(try Data(contentsOf: aside), garbage, "the unreadable file is kept as it was")
        store.append(syntheticExamples(2))
        XCTAssertEqual(TasteStore(directory: directory).examples.count, 2)
    }

    func testABrokenLineIsSkipped() throws {
        let directory = CullTestSupport.temporaryDirectory()
        var data = TasteStore.serialise(syntheticExamples(3))
        data.append(Data("{\"torn\": tru".utf8))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("taste.jsonl"))
        XCTAssertEqual(TasteStore(directory: directory).examples.count, 3)
    }

    func testMergingTwoFilesAddsTheirExamples() throws {
        let phone = TasteStore(directory: CullTestSupport.temporaryDirectory())
        let pad = TasteStore(directory: CullTestSupport.temporaryDirectory())
        phone.append(syntheticExamples(4))
        pad.append(syntheticExamples(3, seed: 5))
        pad.append(syntheticExamples(4)[0])  // one shared choice
        let exported = CullTestSupport.temporaryDirectory().appendingPathComponent("taste.jsonl")
        try pad.exportData().write(to: exported)
        XCTAssertEqual(try phone.merge(contentsOf: exported), 3)
        XCTAssertEqual(phone.examples.count, 7)
        let notTaste = CullTestSupport.temporaryDirectory().appendingPathComponent("x.txt")
        try Data("hello".utf8).write(to: notTaste)
        XCTAssertThrowsError(try phone.merge(contentsOf: notTaste))
        XCTAssertEqual(phone.examples.count, 7, "nothing changed")
    }

    // MARK: Guard rails

    private func rank(_ score: Double, _ suggestion: CullSuggestion) -> FrameRank {
        FrameRank(score: score, relativeSharpness: 1, sharpnessRank: 1, suggestion: suggestion)
    }

    func testLearningOnlyReordersKeepersAndRespectsTheGate() {
        let ids = ["a", "b", "c", "soft", "bad"].map { CullContentID(rawValue: "F|\($0)") }
        let ranks: [CullContentID: FrameRank] = [
            ids[0]: rank(1.0, .best), ids[1]: rank(0.97, .keep), ids[2]: rank(0.95, .keep),
            ids[3]: rank(0.6, .soft), ids[4]: rank(-1, .unusable)
        ]
        // The user loves separation; b and c have much more of it, the soft and unusable frames the most.
        let features: [CullContentID: [String: Double]] = [
            ids[0]: [sep: 0], ids[1]: [sep: 3], ids[2]: [sep: 3.5], ids[3]: [sep: 9], ids[4]: [sep: 9]
        ]
        let sharpness: [CullContentID: Double] = [ids[0]: 1, ids[1]: 0.95, ids[2]: 0.6, ids[3]: 0.5, ids[4]: 0.1]
        let model = TasteKindModel(examples: 50, coefficients: [sep: 1.5], scales: [sep: 1], sharpnessGate: 0.9, gateLearned: false)
        let applied = TasteRanking.apply(ranks, features: features, sharpness: sharpness, kind: .plant, model: model)
        XCTAssertEqual(applied.ranks[ids[1]]?.suggestion, .best, "b (95% as sharp) is promoted")
        XCTAssertEqual(applied.ranks[ids[0]]?.suggestion, .keep)
        XCTAssertEqual(applied.ranks[ids[2]]?.suggestion, .keep, "c is below the 90% gate: never promoted over frames that pass it")
        XCTAssertEqual(applied.ranks[ids[3]]?.suggestion, .soft, "never changes what is left out")
        XCTAssertEqual(applied.ranks[ids[4]]?.suggestion, .unusable)
        XCTAssertEqual(applied.unlearnedPick, ids[0])
        XCTAssertEqual(applied.ranks[ids[1]]?.why.taste, CullTasteWhy(kind: .plant, overSharper: true))
        XCTAssertGreaterThan(applied.ranks[ids[1]]!.score, applied.ranks[ids[0]]!.score, "picks order follows the learned order")
        let text = CullExplainer.caption(why: applied.ranks[ids[1]]!.why, suggestion: .best, decision: .undecided) ?? ""
        XCTAssertTrue(text.contains("Chosen over a slightly sharper frame because of what you usually choose for plants and macro."), text)
    }

    func testBoundedAdjustment() {
        let ids = ["a", "b"].map { CullContentID(rawValue: "F|\($0)") }
        let model = TasteKindModel(examples: 50, coefficients: [sep: 1.5], scales: [sep: 0.01], sharpnessGate: 0.9, gateLearned: false)
        let values = TasteRanking.adjustments([ids[0]: [sep: 0], ids[1]: [sep: 100]], model: model, config: TasteConfig(), limit: 0.12)
        XCTAssertEqual(values[ids[1]] ?? 0, 0.12, accuracy: 1e-9)
        XCTAssertEqual(values[ids[0]] ?? 0, -0.12, accuracy: 1e-9)
    }

    func testPlainSentencesWithCounts() throws {
        let plant = try XCTUnwrap(TasteFitter.fit(syntheticExamples(80), now: now).kinds[.plant])
        let sentences = TasteText.sentences(.plant, model: plant)
        XCTAssertTrue(sentences.contains { $0.hasPrefix("For plants and macro you favour a smoother, more separated background more than the app's defaults do (80 choices).") },
                      sentences.joined(separator: " | "))
    }
}
