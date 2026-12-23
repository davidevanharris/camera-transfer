import XCTest
@testable import CameraTransfer

/// Cull's "Group by species" order (CullSpeciesOrder.swift), pure parts. Synthetic ids and names only.
final class CullSpeciesOrderTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_750_000_000)

    private func item(_ id: String, _ key: BestSpeciesKey?, name: String? = nil, minutes: Double?) -> CullSpeciesOrder.Item {
        CullSpeciesOrder.Item(id: CullContentID(rawValue: id), key: key, name: name, time: minutes.map { t0.addingTimeInterval($0 * 60) })
    }

    private let heron = BestSpeciesKey(rank: .species, name: "Ardea herodias")
    private let gulls = BestSpeciesKey(rank: .genus, name: "Larus")
    private let ducks = BestSpeciesKey(rank: .family, name: "Anatidae")

    func testOfferedOnlyWithSpeciesInUseAndTwoNames() {
        XCTAssertFalse(CullSpeciesOrder.isOffered(speciesInUse: false, keys: [heron, gulls]))
        XCTAssertFalse(CullSpeciesOrder.isOffered(speciesInUse: true, keys: [heron, heron, nil]))
        XCTAssertFalse(CullSpeciesOrder.isOffered(speciesInUse: true, keys: [nil, nil]))
        XCTAssertTrue(CullSpeciesOrder.isOffered(speciesInUse: true, keys: [heron, nil, gulls]))
    }

    func testGroupsByNameThenTimeAndUnnamedLastInTheirOrder() {
        let items = [item("n1", nil, minutes: 0),
                     item("h2", heron, name: "Great blue heron", minutes: 30),
                     item("g1", gulls, name: "Gull (genus Larus)", minutes: 10),
                     item("n2", nil, minutes: 5),
                     item("h1", heron, name: "Great blue heron", minutes: 20),
                     item("d1", ducks, name: "Family Anatidae", minutes: 40)]
        let sections = CullSpeciesOrder.sections(items)
        XCTAssertEqual(sections.map(\.title), ["Family Anatidae", "Great blue heron", "Gull (genus Larus)", CullSpeciesOrder.unnamedTitle])
        XCTAssertEqual(CullSpeciesOrder.ordered(items).map(\.rawValue), ["d1", "h1", "h2", "g1", "n1", "n2"])
    }

    func testTheOrderIsStable() {
        // Same name and no time: the order given; undated after dated within a group.
        let items = [item("a", heron, name: "Heron", minutes: nil), item("b", heron, name: "Heron", minutes: nil),
                     item("c", heron, name: "Heron", minutes: 3), item("d", gulls, name: "Gull", minutes: 1)]
        let once = CullSpeciesOrder.ordered(items).map(\.rawValue)
        XCTAssertEqual(once, ["d", "c", "a", "b"])
        XCTAssertEqual(CullSpeciesOrder.ordered(items).map(\.rawValue), once)
        XCTAssertEqual(CullSpeciesOrder.ordered(items.reversed()).map(\.rawValue), ["d", "c", "b", "a"])
    }

    func testNoNamesLeavesTheOrderAsGiven() {
        let items = [item("x", nil, minutes: 9), item("y", nil, minutes: 1), item("z", nil, minutes: nil)]
        XCTAssertEqual(CullSpeciesOrder.ordered(items).map(\.rawValue), ["x", "y", "z"])
    }

    func testHeaderWordsUseTheCommonNameOrTheGroup() {
        func evidence(_ rank: SpeciesRank, _ name: String, common: String? = nil, noun: String? = nil) -> SpeciesEvidence {
            SpeciesEvidence(embedding: Data(), rank: rank, name: name, probability: 0.8, speciesProbability: 0.5,
                            model: SpeciesEvidence.currentModelTag, text: "words", matrix: .animals, common: common, groupNoun: noun)
        }
        XCTAssertEqual(CullSpeciesOrder.name(evidence(.species, "Ardea herodias", common: "great blue heron")), "Great blue heron")
        XCTAssertEqual(CullSpeciesOrder.name(evidence(.species, "Ardea herodias", common: "")), "Ardea herodias")
        XCTAssertEqual(CullSpeciesOrder.name(evidence(.genus, "Larus", noun: "gull")), "Gull (genus Larus)")
        XCTAssertEqual(CullSpeciesOrder.name(evidence(.family, "Anatidae", noun: "duck")), "Duck (family Anatidae)")
        XCTAssertEqual(CullSpeciesOrder.name(evidence(.family, "Anatidae")), "Family Anatidae")
        XCTAssertNil(CullSpeciesOrder.name(evidence(.order, "Anseriformes")), "an order is too broad to group by")
    }
}
