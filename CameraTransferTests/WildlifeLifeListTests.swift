import XCTest
@testable import CameraTransfer

/// The Wildlife Log's life list: keys, firsts, outings, probable estimates, the Cull badge hook and the ledger file.
/// Synthetic data only.
final class WildlifeLifeListTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_765_000_000)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func day(_ n: Double, hour: Double = 8) -> Date { base.addingTimeInterval(n * 86_400 + hour * 3600) }

    private func taxon(_ rank: SpeciesRank, _ name: String, common: String = "", noun: String? = nil,
                       candidates: [SpeciesEvidence.Candidate] = []) -> WildlifeTaxon {
        WildlifeTaxon(text: "Probably \(name)", rank: rank, name: name, common: common, groupNoun: noun, probability: 0.9,
                      kind: .bird, candidates: candidates)
    }

    private func entry(_ id: String, _ date: Date, taxon: WildlifeTaxon? = nil, bursts: [String]? = nil) -> WildlifeEntry {
        let ids = bursts ?? [id]
        return WildlifeEntry(bursts: ids.map { WildlifeBurst(id: $0, date: date, frames: 10, kept: 1, kind: .bird, bestFrame: "P|\($0)",
                                                            species: taxon?.text, taxon: taxon) }, kind: .bird)
    }

    private func sighting(_ id: String, _ name: String, _ date: Date, taxon: WildlifeTaxon? = nil) -> WildlifeSighting {
        WildlifeLifeList.sighting(entry(id, date, taxon: taxon), note: WildlifeNote(species: name))!
    }

    // MARK: Keys

    func testKeysFromTheNamesPeopleGive() {
        XCTAssertEqual(WildlifeLifeList.key(named: "Great blue heron (Ardea herodias)", taxon: nil), "species|Ardea herodias")
        XCTAssertEqual(WildlifeLifeList.key(named: "  great  blue heron (ardea HERODIAS) ", taxon: nil), "species|Ardea herodias")
        XCTAssertEqual(WildlifeLifeList.key(named: "Gull (genus Larus)", taxon: nil), "genus|Larus")
        XCTAssertEqual(WildlifeLifeList.key(named: "Larus sp.", taxon: nil), "genus|Larus")
        XCTAssertEqual(WildlifeLifeList.key(named: "Northern cardinal (Cardinalis cardinalis cardinalis)", taxon: nil), "species|Cardinalis cardinalis")
        XCTAssertEqual(WildlifeLifeList.key(named: "Egret", taxon: nil), "name|egret")
        // A common name the model offered joins its Latin name, matching WildlifeTaxon.key.
        let model = taxon(.species, "Ardea alba", common: "great egret",
                          candidates: [SpeciesEvidence.Candidate(name: "Ardea alba", common: "great egret", probability: 0.8)])
        XCTAssertEqual(WildlifeLifeList.key(named: "Great Egret", taxon: model), "species|Ardea alba")
        XCTAssertEqual(WildlifeLifeList.key(named: "Great Egret", taxon: model), model.key)
        let gull = taxon(.genus, "Larus", noun: "gull")
        XCTAssertEqual(WildlifeLifeList.key(named: "gull", taxon: gull), gull.key)
    }

    func testSameSpeciesUnderTwoNamesIsOneRow() {
        let file = WildlifeLifeListFile(sightings: [
            sighting("a", "Great blue heron (Ardea herodias)", day(0)),
            sighting("b", "Ardea herodias", day(3)),
            sighting("c", "great blue heron", day(5))
        ])
        let rows = WildlifeLifeList.rows(file, calendar: utc)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.name, "Great blue heron (Ardea herodias)")
        XCTAssertEqual(rows.first?.firstEntryID, "a")
        XCTAssertEqual(rows.first?.outings, 3)
    }

    func testGenusAndSpeciesAreSeparateAndOnlyTheSpeciesCounts() {
        let file = WildlifeLifeListFile(sightings: [
            sighting("a", "Gull (genus Larus)", day(0)),
            sighting("b", "Herring gull (Larus argentatus)", day(1))
        ])
        let rows = WildlifeLifeList.rows(file, calendar: utc)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(WildlifeLifeList.speciesLine(rows), "1 species")
        XCTAssertNil(WildlifeLifeList.badge(entryID: "a", ledger: file.ledger))
        XCTAssertEqual(WildlifeLifeList.badge(entryID: "b", ledger: file.ledger), "First sighting")
        XCTAssertTrue(rows.first { $0.key == "genus|Larus" }!.detail(calendar: utc).hasSuffix("genus only"))
    }

    // MARK: Firsts

    func testOnlyNamedEntriesCountAndEstimatesAreProbable() {
        let heron = taxon(.species, "Ardea herodias", common: "great blue heron")
        let duck = taxon(.species, "Anas platyrhynchos", common: "mallard")
        let entries = [entry("a", day(0), taxon: heron), entry("b", day(0, hour: 9), taxon: duck)]
        var notes: [String: WildlifeNote] = [:]
        var file = WildlifeLifeList.reconcile(WildlifeLifeListFile(), entries: entries, notes: notes)
        XCTAssertTrue(file.ledger.isEmpty)
        XCTAssertEqual(WildlifeLifeList.probable(entries, notes: notes, file: file).map(\.name), ["Great blue heron", "Mallard"])
        XCTAssertTrue(WildlifeLifeList.newSpecies(in: entries, ledger: file.ledger).isEmpty)

        // Later confirmed: now a first, and no longer probable.
        notes["a"] = WildlifeNote(species: "Great blue heron (Ardea herodias)")
        file = WildlifeLifeList.reconcile(file, entries: entries, notes: notes)
        XCTAssertEqual(file.ledger.keys.sorted(), ["species|Ardea herodias"])
        XCTAssertEqual(WildlifeLifeList.probable(entries, notes: notes, file: file).map(\.name), ["Mallard"])
        XCTAssertEqual(WildlifeLifeList.badge(entryID: "a", ledger: file.ledger), "First sighting")
    }

    func testANewOutingShowsItsNewSpecies() {
        var file = WildlifeLifeListFile(sightings: [sighting("old", "Mallard (Anas platyrhynchos)", day(0))])
        let outing = [entry("n1", day(10)), entry("n2", day(10, hour: 9)), entry("n3", day(10, hour: 10))]
        let notes = ["n1": WildlifeNote(species: "Mallard (Anas platyrhynchos)"),
                     "n2": WildlifeNote(species: "Great egret (Ardea alba)"),
                     "n3": WildlifeNote(species: "Green heron (Butorides virescens)")]
        file = WildlifeLifeList.reconcile(file, entries: outing, notes: notes)
        let new = WildlifeLifeList.newSpecies(in: outing, ledger: file.ledger)
        XCTAssertEqual(new.map(\.entryID), ["n2", "n3"])
        XCTAssertEqual(WildlifeLifeList.newSpeciesLine(new.count), "2 new species")
        XCTAssertNil(WildlifeLifeList.newSpeciesLine(0))
        XCTAssertNil(WildlifeLifeList.badge(entryID: "n1", ledger: file.ledger))
        // These dates: three species, the mallard's first was earlier.
        let rows = WildlifeLifeList.rows(file, dates: day(10, hour: 0)..<day(11, hour: 0), calendar: utc)
        XCTAssertEqual(rows.count, 3)
        XCTAssertFalse(rows.first { $0.key == "species|Anas platyrhynchos" }!.firstInDates)
        XCTAssertEqual(rows.filter(\.firstInDates).count, 2)
    }

    func testClockMovedBackwardsDoesNotChangeFirsts() {
        // Named in this order on the device, but the photos' capture dates decide; the device clock plays no part.
        let late = sighting("late", "Mallard (Anas platyrhynchos)", day(20))
        let early = sighting("early", "Mallard (Anas platyrhynchos)", day(2))
        var forward = WildlifeLifeListFile()
        forward.record(late)
        forward.record(early)
        var backward = WildlifeLifeListFile()
        backward.record(early)
        backward.record(late)
        XCTAssertEqual(forward.ledger, backward.ledger)
        XCTAssertEqual(forward.ledger["species|Anas platyrhynchos"]?.entryID, "early")
        // A camera clock set wrong can put a photo before 1970 or in the future: still ordered by its date.
        var odd = forward
        odd.record(sighting("future", "Mallard (Anas platyrhynchos)", Date(timeIntervalSince1970: 4_000_000_000)))
        XCTAssertEqual(odd.ledger["species|Anas platyrhynchos"]?.entryID, "early")
        odd.record(sighting("past", "Mallard (Anas platyrhynchos)", Date(timeIntervalSince1970: -1000)))
        XCTAssertEqual(odd.ledger["species|Anas platyrhynchos"]?.entryID, "past")
    }

    func testRemovingAConfirmationMovesOrDropsTheFirst() {
        let a = entry("a", day(0)), b = entry("b", day(4))
        var file = WildlifeLifeListFile()
        file = WildlifeLifeList.updating(file, entry: a, note: WildlifeNote(species: "Mallard (Anas platyrhynchos)"))
        file = WildlifeLifeList.updating(file, entry: b, note: WildlifeNote(species: "Mallard"))
        XCTAssertEqual(file.ledger["species|Anas platyrhynchos"]?.entryID, "a")
        // The name taken away from the first: the next sighting is the first.
        file = WildlifeLifeList.updating(file, entry: a, note: WildlifeNote(species: ""))
        XCTAssertEqual(file.ledger.count, 1)
        XCTAssertEqual(file.ledger.values.first?.entryID, "b")
        // Not an animal: gone.
        file = WildlifeLifeList.updating(file, entry: b, note: WildlifeNote(notAnimal: true, species: "Mallard"))
        XCTAssertTrue(file.ledger.isEmpty)
        XCTAssertTrue(file.allSightings.isEmpty)
    }

    func testRebuildingGivesTheSameLedger() {
        var file = WildlifeLifeListFile()
        let names = ["Mallard (Anas platyrhynchos)", "Mallard", "Gull (genus Larus)", "Great egret (Ardea alba)", "Ardea alba"]
        for (i, name) in names.enumerated() {
            file.record(sighting("e\(i)", name, day(Double(10 - i))))
        }
        file.remove(entryID: "e2")
        XCTAssertEqual(file.ledger, WildlifeLifeList.ledger(file.allSightings))
        XCTAssertEqual(file.ledger, WildlifeLifeListFile(sightings: file.allSightings.reversed()).ledger)
    }

    // MARK: Cull hook

    func testABurstIsBadgedWhenItsEntryIsAFirst() {
        let first = entry("x1", day(0), bursts: ["x1", "x2"])
        let file = WildlifeLifeList.updating(WildlifeLifeListFile(), entry: first, note: WildlifeNote(species: "Mallard (Anas platyrhynchos)"))
        XCTAssertEqual(WildlifeLifeList.firstSighting(burstID: "x2", ledger: file.ledger)?.name, "Mallard (Anas platyrhynchos)")
        XCTAssertNil(WildlifeLifeList.firstSighting(burstID: "y", ledger: file.ledger))
    }

    // MARK: File

    func testFileRoundTripsAndToleratesBadParts() throws {
        let file = WildlifeLifeListFile(sightings: [sighting("a", "Mallard (Anas platyrhynchos)", day(0)),
                                                    sighting("b", "Égret blanc (Ardea alba)", day(1))])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let data = try encoder.encode(file)
        XCTAssertEqual(try decoder.decode(WildlifeLifeListFile.self, from: data), file)

        // One sighting unreadable, its first still in the ledger: the first is kept. Unknown keys are ignored.
        let json = """
        {"version": 2, "extra": true,
         "sightings": [{"entryID": "a", "key": "species|Anas platyrhynchos", "name": "Mallard", "date": \(day(0).timeIntervalSince1970), "burstIDs": ["a"]},
                       {"entryID": "b", "nonsense": 1}],
         "ledger": [{"key": "species|Ardea alba", "name": "Great egret", "date": \(day(1).timeIntervalSince1970), "entryID": "b", "burstIDs": ["b"]},
                    {"broken": true}]}
        """
        let tolerant = try decoder.decode(WildlifeLifeListFile.self, from: Data(json.utf8))
        XCTAssertEqual(tolerant.ledger.keys.sorted(), ["species|Anas platyrhynchos", "species|Ardea alba"])
        XCTAssertEqual(try decoder.decode(WildlifeLifeListFile.self, from: Data("{}".utf8)).allSightings.count, 0)
    }

    func testStoreSavesAndLoadsOffTheMainThread() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LifeList-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WildlifeLifeListStore(directory: directory)
        let empty = await store.load()
        XCTAssertTrue(empty.allSightings.isEmpty)
        let file = WildlifeLifeListFile(sightings: [sighting("a", "Mallard (Anas platyrhynchos)", day(0))])
        store.save(file)
        let loaded = await store.load()
        XCTAssertEqual(loaded, file)
        // An unreadable file is set aside, not lost.
        try Data("not json".utf8).write(to: store.url)
        let fallback = await store.load()
        XCTAssertTrue(fallback.allSightings.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("WildlifeLifeList.unreadable.json").path))
    }
}
