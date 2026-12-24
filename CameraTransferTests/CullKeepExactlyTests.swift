import XCTest
@testable import CameraTransfer

/// Keep exactly N: the allocator spreads keeps over species, days and bursts, never sets aside the owner's
/// keeps or favourites, and counts them toward N. Synthetic candidates only.
final class CullKeepExactlyTests: XCTestCase {
    private typealias C = CullKeepExactly.Candidate

    private func id(_ s: String) -> CullContentID { CullContentID(rawValue: s) }
    private let day1 = Date(timeIntervalSince1970: 1_000_000)
    private let day2 = Date(timeIntervalSince1970: 1_000_000 + 86_400)

    private func c(_ name: String, burst: String, rank: Int = 0, score: Double, species: String? = nil, day: Date? = nil,
                   decision: CullDecision = .undecided, favorite: Bool = false,
                   standing: CullKeepExactly.Standing = .usable) -> C {
        C(id: id(name), burstID: id(burst), burstRank: rank, score: score, species: species, day: day,
          decision: decision, favorite: favorite, standing: standing)
    }

    private func kept(_ plan: CullKeepExactly.Plan) -> [String] { plan.kept.map(\.rawValue).sorted() }

    func testKeepsExactlyNAndSetsTheRestAside() {
        let all = (0..<10).map { c("f\($0)", burst: "b\($0)", score: Double($0) / 10) }
        let plan = CullKeepExactly.plan(all, target: 3)
        XCTAssertEqual(plan.keepCount, 3)
        XCTAssertEqual(kept(plan), ["f7", "f8", "f9"])
        XCTAssertEqual(plan.setAsideCount, 7)
        XCTAssertEqual(plan.changes.values.filter { $0 == .keep }.count, 3)
        XCTAssertEqual(plan.changes.values.filter { $0 == .reject }.count, 7)
        XCTAssertFalse(plan.isShort)
    }

    func testEverySpeciesBeforeASecondOfTheSameSpecies() {
        // Three great heron photos (different bursts) and one weaker photo each of two other species.
        let all = [c("h1", burst: "b1", score: 0.95, species: "heron", day: day1),
                   c("h2", burst: "b2", score: 0.94, species: "heron", day: day1),
                   c("h3", burst: "b3", score: 0.93, species: "heron", day: day1),
                   c("k1", burst: "b4", score: 0.40, species: "kingfisher", day: day1),
                   c("e1", burst: "b5", score: 0.30, species: "egret", day: day1)]
        let plan = CullKeepExactly.plan(all, target: 3)
        XCTAssertEqual(kept(plan), ["e1", "h1", "k1"])
        XCTAssertEqual(plan.speciesCount, 3)
    }

    func testEachSpeciesOnAnotherDayBeforeRepeatsOnTheSameDay() {
        let all = [c("h1", burst: "b1", score: 0.9, species: "heron", day: day1),
                   c("h2", burst: "b2", score: 0.8, species: "heron", day: day1),
                   c("h3", burst: "b3", score: 0.2, species: "heron", day: day2),
                   c("k1", burst: "b4", score: 0.7, species: "kingfisher", day: day1),
                   c("k2", burst: "b5", score: 0.1, species: "kingfisher", day: day2)]
        let plan = CullKeepExactly.plan(all, target: 4)
        // One per species, then each species' second day (round-robin), before h2 on a day already covered.
        XCTAssertEqual(kept(plan), ["h1", "h3", "k1", "k2"])
    }

    func testRoundRobinOverSpeciesForFurtherDays() {
        let day3 = day2.addingTimeInterval(86_400)
        let all = [c("h1", burst: "b1", score: 0.9, species: "heron", day: day1),
                   c("h2", burst: "b2", score: 0.8, species: "heron", day: day2),
                   c("h3", burst: "b3", score: 0.7, species: "heron", day: day3),
                   c("k1", burst: "b4", score: 0.5, species: "kingfisher", day: day1),
                   c("k2", burst: "b5", score: 0.1, species: "kingfisher", day: day2)]
        let plan = CullKeepExactly.plan(all, target: 4)
        // After h1 and k1, the heron's second day and the kingfisher's second day come before the heron's third.
        XCTAssertEqual(kept(plan), ["h1", "h2", "k1", "k2"])
    }

    func testOneFromEachBurstBeforeSecondFrames() {
        let all = [c("a1", burst: "A", rank: 0, score: 0.9), c("a2", burst: "A", rank: 1, score: 0.85),
                   c("a3", burst: "A", rank: 2, score: 0.8),
                   c("b1", burst: "B", rank: 0, score: 0.3), c("b2", burst: "B", rank: 1, score: 0.2)]
        XCTAssertEqual(kept(CullKeepExactly.plan(all, target: 2)), ["a1", "b1"])
        // Then every burst's second frame before any third.
        XCTAssertEqual(kept(CullKeepExactly.plan(all, target: 4)), ["a1", "a2", "b1", "b2"])
    }

    func testNoSpeciesDataFallsBackToBurstsThenRank() {
        let all = [c("a1", burst: "A", rank: 0, score: 0.6), c("a2", burst: "A", rank: 1, score: 0.5),
                   c("b1", burst: "B", rank: 0, score: 0.4), c("c1", burst: "C", rank: 0, score: 0.1)]
        let plan = CullKeepExactly.plan(all, target: 3)
        XCTAssertEqual(kept(plan), ["a1", "b1", "c1"])
        XCTAssertEqual(plan.speciesCount, 0)
        XCTAssertFalse(CullKeepExactlyWording.preview(plan).contains("species"))
    }

    func testNLargerThanAvailableKeepsEveryUsablePhoto() {
        let all = [c("a", burst: "A", score: 0.5), c("b", burst: "B", score: 0.4),
                   c("u", burst: "C", score: 0.9, standing: .unusable),
                   c("r", burst: "D", score: 0.8, decision: .reject)]
        let plan = CullKeepExactly.plan(all, target: 40)
        XCTAssertEqual(kept(plan), ["a", "b"])
        XCTAssertTrue(plan.isShort)
        XCTAssertEqual(plan.setAside, [id("u"), id("r")])
        // The owner's reject is already a reject: no change recorded for it.
        XCTAssertNil(plan.changes[id("r")])
        XCTAssertEqual(plan.changes[id("u")], .reject)
        XCTAssertTrue(CullKeepExactlyWording.notes(plan).contains { $0.hasPrefix("Only 2 can be kept") })
    }

    func testTiesAreBrokenTheSameWayWhateverTheInputOrder() {
        let all = [c("z", burst: "Z", score: 0.5), c("m", burst: "M", score: 0.5), c("a", burst: "A", score: 0.5)]
        let forward = CullKeepExactly.plan(all, target: 2)
        let backward = CullKeepExactly.plan(Array(all.reversed()), target: 2)
        XCTAssertEqual(forward, backward)
        XCTAssertEqual(kept(forward), ["a", "m"])
    }

    func testAlreadyKeptAndFavoritesCountTowardN() {
        let all = [c("mine", burst: "A", score: 0.1, decision: .keep),
                   c("heart", burst: "B", score: 0.05, favorite: true),
                   c("best", burst: "C", score: 0.9), c("next", burst: "D", score: 0.8)]
        let plan = CullKeepExactly.plan(all, target: 3)
        XCTAssertEqual(kept(plan), ["best", "heart", "mine"])
        XCTAssertEqual(plan.protectedCount, 2)
        XCTAssertNil(plan.changes[id("mine")])
        // A favourite that was not marked Keep is marked now (never rejected).
        XCTAssertEqual(plan.changes[id("heart")], .keep)
        XCTAssertEqual(plan.changes[id("next")], .reject)
    }

    func testNeverRejectsTheOwnersKeepsEvenWhenTheyExceedN() {
        let all = [c("k1", burst: "A", score: 0.1, decision: .keep), c("k2", burst: "B", score: 0.1, decision: .keep),
                   c("f1", burst: "C", score: 0.1, decision: .reject, favorite: true),
                   c("other", burst: "D", score: 0.9)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertEqual(kept(plan), ["f1", "k1", "k2"])
        XCTAssertTrue(plan.protectedExceedsTarget)
        XCTAssertEqual(plan.changes[id("other")], .reject)
        XCTAssertEqual(plan.changes[id("f1")], .keep)
        XCTAssertNil(plan.changes[id("k1")])
        XCTAssertTrue(CullKeepExactlyWording.notes(plan).first?.contains("Nothing you kept is set aside") ?? false)
    }

    func testOwnersKeepsCoverTheirSpecies() {
        let all = [c("mine", burst: "A", score: 0.1, species: "heron", day: day1, decision: .keep),
                   c("h2", burst: "B", score: 0.9, species: "heron", day: day1),
                   c("k1", burst: "C", score: 0.2, species: "kingfisher", day: day1)]
        XCTAssertEqual(kept(CullKeepExactly.plan(all, target: 2)), ["k1", "mine"])
    }

    func testUnrankedFramesAreLeftAlone() {
        let all = [c("a", burst: "A", score: 0.5), c("p", burst: "B", score: -10, standing: .unranked),
                   c("b", burst: "C", score: 0.4)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertEqual(kept(plan), ["a"])
        XCTAssertEqual(plan.untouched, 1)
        XCTAssertNil(plan.changes[id("p")])
        XCTAssertEqual(plan.setAside, [id("b")])
    }

    func testZeroAndNegativeTargets() {
        let all = [c("a", burst: "A", score: 0.5), c("b", burst: "B", score: 0.4)]
        XCTAssertEqual(CullKeepExactly.plan(all, target: 0).keepCount, 0)
        XCTAssertEqual(CullKeepExactly.plan(all, target: -3).target, 0)
        XCTAssertEqual(CullKeepExactly.plan([], target: 5).keepCount, 0)
    }

    func testPreviewAndUndoWording() {
        let en = Locale(identifier: "en_US")
        let plan = CullKeepExactly.Plan(target: 40, total: 1212, kept: Set((0..<40).map { id("k\($0)") }),
                                        setAside: Set((0..<1172).map { id("s\($0)") }), keepCount: 40,
                                        setAsideCount: 1172, untouched: 0,
                                        protectedCount: 0, speciesCount: 6, changes: [:])
        XCTAssertEqual(CullKeepExactlyWording.preview(plan, locale: en), "Keeps 40 of 1,212 \u{00B7} sets 1,172 aside \u{00B7} 6 species")
        XCTAssertEqual(CullKeepExactlyWording.done(plan, locale: en), "Kept 40, set 1,172 aside")
        XCTAssertEqual(CullKeepExactlyWording.applyTitle(plan, locale: en), "Keep 40")
    }

    func testStandingFromSuggestion() {
        XCTAssertEqual(CullSessionModel.keepExactlyStanding(.best), .usable)
        XCTAssertEqual(CullSessionModel.keepExactlyStanding(.soft), .usable)
        XCTAssertEqual(CullSessionModel.keepExactlyStanding(.unusable), .unusable)
        XCTAssertEqual(CullSessionModel.keepExactlyStanding(.pending), .unranked)
        XCTAssertEqual(CullSessionModel.keepExactlyStanding(.failed), .unranked)
        XCTAssertEqual(CullSessionModel.keepExactlyStanding(nil), .unranked)
    }

    // MARK: Inside a burst its own ranking decides

    func testTheBurstsOwnRankingPicksTheFrameThatStandsForIt() {
        // a2 has the higher cross-burst score, but the burst's ranking put a1 first: a1 stands for the burst.
        let all = [c("a1", burst: "A", rank: 0, score: 0.4, species: "heron"),
                   c("a2", burst: "A", rank: 1, score: 0.9, species: "heron")]
        XCTAssertEqual(kept(CullKeepExactly.plan(all, target: 1)), ["a1"])
    }

    func testCrossBurstScoreFromAesthetics() {
        XCTAssertEqual(CullSessionModel.keepExactlyScore(aesthetics: nil), 0.5)
        XCTAssertEqual(CullSessionModel.keepExactlyScore(aesthetics: 1), 1)
        XCTAssertEqual(CullSessionModel.keepExactlyScore(aesthetics: -1), 0)
        XCTAssertEqual(CullSessionModel.keepExactlyScore(aesthetics: 0), 0.5)
        XCTAssertEqual(CullSessionModel.keepExactlyScore(aesthetics: .nan), 0.5)
        XCTAssertEqual(CullSessionModel.keepExactlyScore(aesthetics: 3), 1)
        // A NaN score never reaches the sort.
        XCTAssertEqual(C(id: id("n"), burstID: id("n"), score: .nan).score, 0)
    }

    // MARK: Focus stacks and brackets are one unit

    private func stack(score: Double, decisions: [CullDecision] = [.undecided, .undecided, .undecided],
                       standings: [CullKeepExactly.Standing] = [.usable, .usable, .usable]) -> [C] {
        (0..<3).map { i in
            C(id: id("s\(i + 1)"), burstID: id("S"), burstRank: i, score: score - Double(i) / 100,
              decision: decisions[i], standing: standings[i], unitID: id("S"))
        }
    }

    private let stackIDs = ["s1", "s2", "s3"]

    func testAFocusStackIsKeptWholeAndCountsOnce() {
        let all = stack(score: 0.9) + [c("x", burst: "X", score: 0.8), c("y", burst: "Y", score: 0.7)]
        let plan = CullKeepExactly.plan(all, target: 2)
        XCTAssertEqual(kept(plan), ["s1", "s2", "s3", "x"])
        XCTAssertEqual(plan.keepCount, 2)
        XCTAssertEqual(plan.total, 3)
        XCTAssertEqual(plan.keptGroups, 1)
        XCTAssertEqual(plan.setAsideCount, 1)
        for name in stackIDs { XCTAssertEqual(plan.changes[id(name)], .keep) }
        XCTAssertTrue(CullKeepExactlyWording.notes(plan).contains("1 focus stack is kept whole and counts as one photo."))
    }

    func testAFocusStackIsSetAsideWhole() {
        let all = stack(score: 0.3) + [c("x", burst: "X", score: 0.8), c("y", burst: "Y", score: 0.7)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertEqual(kept(plan), ["x"])
        for name in stackIDs { XCTAssertEqual(plan.changes[id(name)], .reject) }
        XCTAssertEqual(plan.setAsideCount, 2)
    }

    func testNeverKeepsOneStackFrameAndSetsItsSiblingsAside() {
        // Whatever N, every stack frame lands on the same side.
        let all = stack(score: 0.5) + (0..<5).map { c("f\($0)", burst: "F\($0)", score: Double($0) / 10) }
        for target in 0...7 {
            let plan = CullKeepExactly.plan(all, target: target)
            let inKept = stackIDs.filter { plan.kept.contains(id($0)) }.count
            XCTAssertTrue(inKept == 0 || inKept == 3, "target \(target): \(inKept) of 3 stack frames kept")
            XCTAssertEqual(plan.keepCount, min(target, 6))
        }
    }

    func testYourKeepOfOneStackFrameKeepsTheWholeStack() {
        let all = stack(score: 0.1, decisions: [.undecided, .keep, .undecided]) + [c("x", burst: "X", score: 0.8)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertEqual(kept(plan), ["s1", "s2", "s3"])
        XCTAssertEqual(plan.protectedCount, 1)
        XCTAssertEqual(plan.changes[id("s1")], .keep)
        XCTAssertNil(plan.changes[id("s2")])
        XCTAssertEqual(plan.changes[id("x")], .reject)
    }

    func testAStackWithAFrameNotAnalyzedYetIsLeftAlone() {
        let all = stack(score: 0.1, standings: [.usable, .usable, .unranked]) + [c("x", burst: "X", score: 0.8)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertEqual(kept(plan), ["x"])
        XCTAssertEqual(plan.untouched, 1)
        for name in stackIDs { XCTAssertNil(plan.changes[id(name)]) }
    }

    // MARK: The only burst of a rare species

    func testTheOnlyBurstOfASpeciesIsNeverRejectedWhole() {
        let all = [c("h1", burst: "B1", score: 0.9, species: "heron"),
                   c("h2", burst: "B2", score: 0.8, species: "heron"),
                   C(id: id("r1"), burstID: id("R"), burstRank: 0, score: 0.1, species: "owl", rareSighting: true),
                   C(id: id("r2"), burstID: id("R"), burstRank: 1, score: 0.05, species: "owl", rareSighting: true)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertEqual(kept(plan), ["h1"])
        XCTAssertNil(plan.changes[id("r1")], "its best frame is left for you to decide")
        XCTAssertFalse(plan.setAside.contains(id("r1")))
        XCTAssertEqual(plan.changes[id("r2")], .reject)
        XCTAssertEqual(plan.guardedCount, 1)
        XCTAssertEqual(plan.setAsideCount, 2)
        XCTAssertTrue(CullKeepExactlyWording.notes(plan).contains("1 photo is the only one of its species and is left for you to decide."))
    }

    func testARareSpeciesChosenNeedsNoGuard() {
        let all = [c("h1", burst: "B1", score: 0.9, species: "heron"),
                   C(id: id("r1"), burstID: id("R"), score: 0.1, species: "owl", rareSighting: true)]
        let plan = CullKeepExactly.plan(all, target: 2)
        XCTAssertEqual(kept(plan), ["h1", "r1"])
        XCTAssertEqual(plan.guardedCount, 0)
    }

    func testYourOwnRejectOfARareBurstStays() {
        let all = [c("h1", burst: "B1", score: 0.9, species: "heron"),
                   C(id: id("r1"), burstID: id("R"), score: 0.1, species: "owl", decision: .reject, rareSighting: true)]
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertNil(plan.changes[id("r1")])
        XCTAssertTrue(plan.setAside.contains(id("r1")))
        XCTAssertEqual(plan.guardedCount, 0)
    }

    func testARareFocusStackIsLeftUndecidedWhole() {
        let rare = (0..<2).map { i in
            C(id: id("r\(i + 1)"), burstID: id("R"), burstRank: i, score: 0.1, species: "owl", unitID: id("R"),
              rareSighting: true)
        }
        let all = [c("h1", burst: "B1", score: 0.9, species: "heron")] + rare
        let plan = CullKeepExactly.plan(all, target: 1)
        XCTAssertNil(plan.changes[id("r1")])
        XCTAssertNil(plan.changes[id("r2")])
        XCTAssertEqual(plan.guardedCount, 1)
        XCTAssertEqual(plan.setAsideCount, 0)
    }
}

/// Keep Exactly on a real session model: one step, and the shell's Undo takes all of it back.
@MainActor
final class CullKeepExactlySessionTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("keep-exactly-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func id(_ value: String) -> CullContentID { CullContentID(rawValue: value) }

    private func rank(_ suggestion: CullSuggestion, _ score: Double) -> FrameRank {
        FrameRank(score: score, relativeSharpness: 1, sharpnessRank: 1, suggestion: suggestion)
    }

    private func makeModel() -> CullSessionModel {
        let defaults = UserDefaults(suiteName: "keep-exactly-\(UUID().uuidString)")!
        let model = CullSessionModel(decisionStore: CullDecisionStore(directory: folder),
                                     burstEditStore: CullBurstEditStore(directory: folder),
                                     cameraFilterStore: CullCameraFilterStore(defaults: defaults),
                                     favoriteStore: CullFavoriteStore(directory: folder))
        model.speciesEnabled = { false }
        let a = [id("a1"), id("a2"), id("a3")]
        let b = [id("b1"), id("b2")]
        model.bursts = [
            CullBurstState(burst: Burst(frameIDs: a, startTime: 0, cameraKey: "c"),
                           ranks: [a[0]: rank(.best, 1), a[1]: rank(.keep, 0.8), a[2]: rank(.soft, 0.5)], isReady: true),
            CullBurstState(burst: Burst(frameIDs: b, startTime: 100, cameraKey: "c"),
                           ranks: [b[0]: rank(.best, 1), b[1]: rank(.nearDuplicate, 0.9)], isReady: true),
        ]
        return model
    }

    private func makeCenter() -> UndoCenter {
        let center = UndoCenter()
        center.announce = { _ in }
        center.duration = { 0 }
        return center
    }

    func testApplyIsOneStepAndUndoRestoresEveryDecision() {
        let model = makeModel()
        let center = makeCenter()
        model.setDecisions([id("b2"): .keep])                        // your own keep, made earlier

        XCTAssertTrue(model.applyKeepExactly(2, center: center))
        XCTAssertEqual(model.decision(id("b2")), .keep, "your keep counts toward the 2 and stays")
        XCTAssertEqual(model.decision(id("a1")), .keep)
        XCTAssertEqual(model.decision(id("a2")), .reject)
        XCTAssertEqual(model.decision(id("a3")), .reject)
        XCTAssertEqual(model.decision(id("b1")), .reject)
        XCTAssertEqual(center.current?.title, "Kept 2, set 3 aside")

        XCTAssertFalse(model.applyKeepExactly(2, center: center), "applying again changes nothing")

        center.undoCurrent()
        for name in ["a1", "a2", "a3", "b1"] {
            XCTAssertEqual(model.decision(id(name)), .undecided, "\(name) is back as it was")
        }
        XCTAssertEqual(model.decision(id("b2")), .keep, "the earlier change is not undone")
    }

    func testTheShownPlanIsTheOneApplied() {
        let model = makeModel()
        let center = makeCenter()
        let plan = CullKeepExactly.plan(model.keepExactlyCandidates(), target: 1)
        XCTAssertEqual(plan.keepCount, 1)
        XCTAssertTrue(model.applyKeepExactly(plan, center: center))
        XCTAssertEqual(Set(model.decisions.filter { $0.value == .keep }.keys), plan.kept)
        model.undo()
        XCTAssertTrue(model.decisions.isEmpty)
    }
}
