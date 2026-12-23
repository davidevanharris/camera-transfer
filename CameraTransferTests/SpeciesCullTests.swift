import XCTest
@testable import CameraTransfer

/// Cull with species: the only burst of a species gets a note and is never rejected whole by Accept Suggestions,
/// the wildlife filter narrows by kind or species, and nothing changes when identification is off. Synthetic data.
final class SpeciesCullTests: XCTestCase {
    private func id(_ name: String) -> CullContentID { CullContentID(rawValue: name) }

    private func evidence(_ rank: SpeciesRank?, _ name: String) -> SpeciesEvidence {
        SpeciesEvidence(embedding: Data(), rank: rank, name: name, probability: 0.8, speciesProbability: 0.8,
                        model: SpeciesEvidence.currentModelTag, text: "t", matrix: .animals)
    }

    func testKeysAreSpeciesOrGenusOnly() {
        XCTAssertEqual(RareSighting.key(evidence(.species, "Ardea alba")), "species|Ardea alba")
        XCTAssertEqual(RareSighting.key(evidence(.genus, "Larus")), "genus|Larus")
        XCTAssertNil(RareSighting.key(evidence(.family, "Ardeidae")))
        XCTAssertNil(RareSighting.key(evidence(nil, "")))
        XCTAssertNil(RareSighting.key(nil))
    }

    func testOnlyBurstsWhoseSpeciesNoOtherBurstHasAreLone() {
        let keys = [id("a"): "species|Ardea alba", id("b"): "species|Ardea alba", id("c"): "genus|Larus", id("d"): "species|Ramphastos sulfuratus"]
        XCTAssertEqual(RareSighting.lone(keys), [id("c"), id("d")])
        XCTAssertEqual(RareSighting.lone([:]), [])
    }

    func testSuggestionsNeverRejectAllOfALoneBurstButThePersonStillCan() {
        let frames = [id("1"), id("2"), id("3")]
        let allReject: [CullContentID: CullDecision] = [id("1"): .reject, id("2"): .reject, id("3"): .reject]
        let guarded = RareSighting.guarded(allReject, frameIDs: frames, decisions: [:], best: id("2"))
        XCTAssertNil(guarded[id("2")], "the best frame is left for the person")
        XCTAssertEqual(guarded[id("1")], .reject)
        // A keeper among them: nothing to guard.
        let someKept: [CullContentID: CullDecision] = [id("1"): .keep, id("2"): .reject, id("3"): .reject]
        XCTAssertEqual(RareSighting.guarded(someKept, frameIDs: frames, decisions: [:], best: id("2")), someKept)
        // The person rejected the best frame themselves: their choice stands.
        let rest: [CullContentID: CullDecision] = [id("1"): .reject, id("3"): .reject]
        XCTAssertEqual(RareSighting.guarded(rest, frameIDs: frames, decisions: [id("2"): .reject], best: id("2")), rest)
    }

    func testFinishLine() {
        XCTAssertNil(RareSighting.finishLine(count: 0))
        XCTAssertEqual(RareSighting.finishLine(count: 1), "1 burst you rejected is the only one of its species in this cull.")
        XCTAssertEqual(RareSighting.finishLine(count: 2), "2 bursts you rejected are the only ones of their species in this cull.")
    }

    func testNarrowingChoicesAreKindsThenSpeciesMostSeenFirst() {
        let heron = (key: "species|Ardea herodias", name: "Great blue heron")
        let gull = (key: "genus|Larus", name: "Gull (genus Larus)")
        let choices = CullWildlifeNarrow.choices([(kind: .bird, species: heron), (kind: .bird, species: heron), (kind: .bird, species: gull),
                                                 (kind: .mammal, species: nil), (kind: nil, species: nil), (kind: .unclear, species: nil)])
        XCTAssertEqual(choices.map(\.choice.title), ["Birds", "Mammals", "Great blue heron", "Gull (genus Larus)"])
        XCTAssertEqual(choices.map(\.count), [3, 1, 2, 1])
        XCTAssertTrue(CullWildlifeNarrow.kind(.bird).matches(kind: .bird, speciesKey: nil))
        XCTAssertFalse(CullWildlifeNarrow.kind(.bird).matches(kind: .mammal, speciesKey: heron.key))
        XCTAssertTrue(CullWildlifeNarrow.species(key: heron.key, name: heron.name).matches(kind: nil, speciesKey: heron.key))
        XCTAssertFalse(CullWildlifeNarrow.species(key: heron.key, name: heron.name).matches(kind: .bird, speciesKey: gull.key))
        XCTAssertEqual(CullWildlifeNarrow.choices([(kind: .bird, species: heron)], limit: 0).count, 1)
    }
}
