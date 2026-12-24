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
                                        setAside: Set((0..<1172).map { id("s\($0)") }), untouched: 0,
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
}
