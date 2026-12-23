import XCTest
@testable import CameraTransfer

/// Species in the Wildlife Log, pure parts: the kind from the model's taxonomy, names, the summary, the default
/// setting and when the species pass may run. Synthetic data only.
final class WildlifeSpeciesTests: XCTestCase {
    private let gib: UInt64 = 1_073_741_824

    private func lineage(_ cls: String, _ order: String = "O", kingdom: String = "Animalia") -> [String] {
        [kingdom, "Chordata", cls, order, "F", "G", "G s"]
    }

    private func taxon(_ rank: SpeciesRank?, _ name: String, common: String = "", noun: String? = nil, p: Double = 0.9,
                       kind: WildlifeKind? = .bird, candidates: [SpeciesEvidence.Candidate] = []) -> WildlifeTaxon {
        let evidence = SpeciesEvidence(embedding: Data(), rank: rank, name: name, probability: p, speciesProbability: p,
                                       model: SpeciesEvidence.currentModelTag, text: "words for \(name)", matrix: .animals,
                                       lineage: nil, common: common, candidates: candidates, groupNoun: noun)
        var made = WildlifeTaxon(evidence: evidence)!
        made.kind = kind
        return made
    }

    private func burst(_ id: String, _ minutes: Double, _ kind: WildlifeKind, taxon: WildlifeTaxon? = nil) -> WildlifeBurst {
        WildlifeBurst(id: id, date: Date(timeIntervalSince1970: 1_765_000_000 + minutes * 60), frames: 10, kept: 1, kind: kind,
                      bestFrame: "P|\(id)", species: taxon?.text, taxon: taxon)
    }

    // MARK: Kind from the taxonomy

    func testKindComesFromTheClassAndTheReptileGroupsWithoutAReptileClass() {
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Aves")), .bird)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Mammalia")), .mammal)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Amphibia")), .amphibian)
        // The source has no class Reptilia: lizards and snakes are the class Squamata (order empty), turtles Testudines.
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Squamata", "")), .reptile)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Testudines", "")), .reptile)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Crocodylia", "")), .reptile)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Insecta", "Lepidoptera")), .insect)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("Actinopterygii")), .fish)
        XCTAssertEqual(WildlifeKind.from(lineage: lineage("", "Odonata")), .insect)
        XCTAssertNil(WildlifeKind.from(lineage: lineage("Magnoliopsida", kingdom: "Plantae")))
        XCTAssertNil(WildlifeKind.from(lineage: lineage("Arachnida")))
        XCTAssertNil(WildlifeKind.from(lineage: []))
    }

    func testTaxonKindNeedsAnAnswerAndIsNeverGivenToAPlant() {
        func evidence(rank: SpeciesRank?, matrix: SpeciesMatrixKind) -> SpeciesEvidence {
            SpeciesEvidence(embedding: Data(), rank: rank, name: "x", probability: 0.7, speciesProbability: 0.7,
                            model: SpeciesEvidence.currentModelTag, text: "t", matrix: matrix, lineage: lineage("Aves"))
        }
        XCTAssertEqual(WildlifeTaxon(evidence: evidence(rank: .taxClass, matrix: .animals))?.kind, .bird)
        XCTAssertNil(WildlifeTaxon(evidence: evidence(rank: nil, matrix: .animals))?.kind, "species unclear: no kind from it")
        XCTAssertNil(WildlifeTaxon(evidence: evidence(rank: .genus, matrix: .plants))?.kind)
        XCTAssertNil(WildlifeTaxon(evidence: nil))
    }

    func testTheModelsKindWinsOverVisionWordsAndThePersonsKindWinsOverBoth() {
        let lizard = taxon(.species, "Iguana iguana", kind: .reptile)
        XCTAssertEqual(WildlifeLog.kind(taxon: lizard, labels: .mammal), .reptile)
        XCTAssertEqual(WildlifeLog.kind(taxon: nil, labels: .mammal), .mammal, "no result: Vision's words")
        XCTAssertEqual(WildlifeLog.kind(taxon: taxon(nil, "", kind: nil), labels: .bird), .bird)
        let entries = WildlifeLog.entries([burst("a", 0, .reptile, taxon: lizard)], notes: ["a": WildlifeNote(kind: .amphibian)])
        XCTAssertEqual(entries.first?.kind, .amphibian)
    }

    // MARK: Entries and names

    func testDifferentSpeciesCloseInTimeAreSeparateEntries() {
        let toucan = taxon(.species, "Ramphastos sulfuratus")
        let aracari = taxon(.species, "Pteroglossus torquatus")
        let family = taxon(.family, "Ramphastidae")
        let entries = WildlifeLog.entries([burst("a", 0, .bird, taxon: toucan), burst("b", 3, .bird, taxon: toucan),
                                           burst("c", 6, .bird, taxon: aracari), burst("d", 8, .bird, taxon: family),
                                           burst("e", 9, .bird)])
        XCTAssertEqual(entries.map { $0.bursts.map(\.id) }, [["a", "b"], ["c", "d", "e"]],
                       "a family or no result is not a different animal")
    }

    func testANameOfTheirsHasNoHedgeWordsAndIsMarkedAsTheirs() {
        let entry = WildlifeLog.entries([burst("a", 0, .bird, taxon: taxon(.species, "Ardea herodias"))])[0]
        XCTAssertEqual(WildlifeLog.speciesLine(entry, note: nil), "words for Ardea herodias")
        let named = WildlifeNote(species: "  Great egret (Ardea alba) ")
        XCTAssertEqual(WildlifeLog.speciesLine(entry, note: named), "Great egret (Ardea alba) \u{2713} Named by you")
        XCTAssertEqual(WildlifeLog.speciesLine(entry, note: WildlifeNote(species: "   ")), "words for Ardea herodias")
    }

    func testChoicesAreTheFiveLikeliestOfTheClearestBurst() {
        let candidates = [SpeciesEvidence.Candidate(name: "Ardea herodias", common: "great blue heron", probability: 0.6),
                          SpeciesEvidence.Candidate(name: "Ardea cinerea", common: "", probability: 0.3)]
        let clear = taxon(.species, "Ardea herodias", candidates: candidates)
        let vague = taxon(.family, "Ardeidae", candidates: [SpeciesEvidence.Candidate(name: "X y", common: "", probability: 0.1)])
        let entry = WildlifeLog.entries([burst("a", 0, .bird, taxon: vague), burst("b", 1, .bird, taxon: clear)])[0]
        XCTAssertEqual(WildlifeLog.choices(entry, note: nil), ["Great blue heron (Ardea herodias)", "Ardea cinerea"])
        XCTAssertEqual(WildlifeLog.speciesLine(entry, note: nil), clear.text, "the clearest burst speaks for the entry")
    }

    func testOldNotesWithoutASpeciesStillDecode() throws {
        let old = Data(#"{"kind":"bird","notAnimal":false,"notes":"by the lake"}"#.utf8)
        let note = try JSONDecoder().decode(WildlifeNote.self, from: old)
        XCTAssertEqual(note.kind, .bird)
        XCTAssertNil(note.species)
    }

    // MARK: Summary and export

    func testSummaryKeepsNamesAndEstimatesApartAndCountsSpeciesAndGeneraOnly() {
        let heron = taxon(.species, "Ardea herodias", common: "great blue heron")
        let gull = taxon(.genus, "Larus", noun: "gull")
        let bare = taxon(.genus, "Anas")
        let family = taxon(.family, "Anatidae")
        let bursts = [burst("a", 0, .bird, taxon: heron), burst("b", 60, .bird, taxon: heron), burst("c", 120, .bird, taxon: gull),
                      burst("d", 180, .bird, taxon: bare), burst("e", 240, .bird, taxon: family), burst("f", 300, .mammal, taxon: heron)]
        let notes = ["f": WildlifeNote(species: "Red fox")]
        let entries = WildlifeLog.entries(bursts, notes: notes)
        let summary = WildlifeLog.speciesSummary(entries, notes: notes)
        XCTAssertEqual(summary.named.map(\.name), ["Red fox"])
        XCTAssertEqual(summary.estimated.map(\.name), ["Great blue heron", "Genus Anas", "Gull (genus Larus)"])
        XCTAssertEqual(summary.estimated.first?.count, 2)
        XCTAssertEqual(WildlifeLog.summaryLine(summary.estimated), "Great blue heron 2 \u{00B7} Genus Anas 1 \u{00B7} Gull (genus Larus) 1")
        let text = WildlifeLog.text(entries, notes: notes)
        XCTAssertTrue(text.contains("\nSpecies named by you: Red fox (1)\n"))
        XCTAssertTrue(text.contains("\nSpecies estimated: Great blue heron (2), Genus Anas (1), Gull (genus Larus) (1)\n"))
    }

    func testAnEntryMarkedNotAnAnimalIsNotCounted() {
        let entries = WildlifeLog.entries([burst("a", 0, .bird, taxon: taxon(.species, "Ardea herodias"))])
        let summary = WildlifeLog.speciesSummary(entries, notes: ["a": WildlifeNote(notAnimal: true)])
        XCTAssertTrue(summary.named.isEmpty && summary.estimated.isEmpty)
    }

    // MARK: Heading agrees with the species line

    private func worded(_ rank: SpeciesRank, _ name: String, _ text: String, kind: WildlifeKind? = .bird) -> WildlifeTaxon {
        var made = taxon(rank, name, kind: kind)
        made.text = text
        return made
    }

    func testAProbablyLineFromTheModelsKindDropsPossibleAtAnyRankWithoutTheTick() {
        let toucan = worded(.species, "Ramphastos sulfuratus", "Probably a keel-billed toucan (Ramphastos sulfuratus)")
        let gull = worded(.genus, "Larus", "Probably a kind of gull (genus Larus)")
        let family = worded(.family, "Ramphastidae", "Probably a bird of the family Ramphastidae")
        for (id, t) in [("a", toucan), ("b", gull), ("c", family)] {
            let entry = WildlifeLog.entries([burst(id, 0, .bird, taxon: t)])[0]
            XCTAssertEqual(WildlifeLog.wording(entry, note: nil), "Bird", "\(t.text)")
            XCTAssertEqual(WildlifeLog.speciesLine(entry, note: nil), t.text)
        }
    }

    func testAPossiblyLineOrNoLineKeepsPossible() {
        let possibly = worded(.family, "Ramphastidae", "Possibly a bird of the family Ramphastidae")
        XCTAssertEqual(WildlifeLog.wording(WildlifeLog.entries([burst("a", 0, .bird, taxon: possibly)])[0], note: nil), "Possible bird")
        XCTAssertEqual(WildlifeLog.wording(WildlifeLog.entries([burst("b", 0, .bird)])[0], note: nil), "Possible bird")
    }

    func testProbablyOnlyCountsWhenTheModelGaveTheKindAndThePersonHasNotSpoken() {
        // Vision said bird, the model's taxonomy said nothing about the kind: the heading still hedges.
        let noKind = worded(.species, "Ramphastos sulfuratus", "Probably a keel-billed toucan (Ramphastos sulfuratus)", kind: nil)
        XCTAssertEqual(WildlifeLog.wording(WildlifeLog.entries([burst("a", 0, .bird, taxon: noKind)])[0], note: nil), "Possible bird")
        let toucan = worded(.species, "Ramphastos sulfuratus", "Probably a keel-billed toucan (Ramphastos sulfuratus)")
        let entry = WildlifeLog.entries([burst("b", 0, .bird, taxon: toucan)])[0]
        XCTAssertEqual(WildlifeLog.wording(entry, note: WildlifeNote(kind: .bird)), "Bird \u{2713} Confirmed by you")
        XCTAssertEqual(WildlifeLog.wording(entry, note: WildlifeNote(species: "Toco toucan")), "Possible bird",
                       "their own name is not the model's Probably")
    }

    func testTheExportedTextFollowsTheSameHeading() {
        let toucan = worded(.species, "Ramphastos sulfuratus", "Probably a keel-billed toucan (Ramphastos sulfuratus)")
        let possibly = worded(.genus, "Larus", "Possibly a kind of gull (genus Larus)")
        let entries = WildlifeLog.entries([burst("a", 0, .bird, taxon: toucan), burst("b", 60, .bird, taxon: possibly)])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        let lines = WildlifeLog.text(entries, notes: [:], calendar: calendar).components(separatedBy: "\n")
        XCTAssertTrue(lines[1].contains(": Bird; Probably a keel-billed toucan"), lines[1])
        XCTAssertTrue(lines[2].contains(": Possible bird; Possibly a kind of gull"), lines[2])
    }

    func testWordingOfTheLogStates() {
        XCTAssertEqual(WildlifeLog.identifyingLine(done: 3, total: 20), "Identifying species: 3 of 20")
        XCTAssertEqual(WildlifeLog.identifyingLine(done: 30, total: 20), "Identifying species: 20 of 20")
        XCTAssertTrue(WildlifeLog.footer(species: false, modelInBuild: false).contains(SpeciesSettings.modelMissingLine))
        XCTAssertFalse(WildlifeLog.footer(species: false, modelInBuild: true).contains("species"))
        XCTAssertTrue(WildlifeLog.footer(species: true, modelInBuild: true).hasPrefix("Kinds and species are estimated"))
    }

    // MARK: Default setting

    func testOnByDefaultOnlyWithEightGigabytesAndTheModelAndTheirChoiceAlwaysWins() {
        let defaults = UserDefaults(suiteName: "wildlife-species-\(UUID().uuidString)")!
        // Phones sold with 8 GB report a little under 8 GiB; 6 GB phones a little under 6 GiB.
        XCTAssertTrue(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 7_800_000_000, modelAvailable: true))
        XCTAssertFalse(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 5_900_000_000, modelAvailable: true))
        XCTAssertFalse(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 3_900_000_000, modelAvailable: true))
        XCTAssertFalse(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 16 * gib, modelAvailable: false))
        XCTAssertNil(SpeciesSettings.explicitChoice(defaults: defaults))
        SpeciesSettings.setEnabled(false, defaults: defaults)
        XCTAssertFalse(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 16 * gib, modelAvailable: true), "off by them stays off")
        SpeciesSettings.setEnabled(true, defaults: defaults)
        XCTAssertTrue(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 3 * gib, modelAvailable: true), "Identify Species")
    }

    func testTooLittleMemoryLeftHoldsThePassWhateverTheSetting() {
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: false, importRunning: false, secondsSinceMemoryWarning: nil,
                                           availableMemory: 900_000_000), .memory)
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: false, importRunning: false, secondsSinceMemoryWarning: nil,
                                           availableMemory: 2_000_000_000), .none)
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: false, importRunning: false, secondsSinceMemoryWarning: nil,
                                           availableMemory: nil), .none, "unknown (Simulator) does not hold")
    }

    func testHeatStopsAndSlowsLikePhotoAnalysis() {
        XCTAssertEqual(SpeciesRunGate.heat(.nominal, lowPower: false), .go)
        XCTAssertEqual(SpeciesRunGate.heat(.nominal, lowPower: true), .slow)
        XCTAssertEqual(SpeciesRunGate.heat(.fair, lowPower: false), .slow)
        XCTAssertEqual(SpeciesRunGate.heat(.serious, lowPower: false), .stop)
        XCTAssertEqual(SpeciesRunGate.heat(.critical, lowPower: true), .stop)
        XCTAssertNotNil(SpeciesRunGate.Hold.heat.line)
        XCTAssertEqual(SpeciesRunGate.Hold.unavailable("x").line, "x")
    }

    func testPreparingNeedsAboutOneAndAHalfGigabytesFree() {
        XCTAssertTrue(SpeciesModelStore.hasRoom(available: 2_000_000_000))
        XCTAssertFalse(SpeciesModelStore.hasRoom(available: 1_000_000_000))
        XCTAssertTrue(SpeciesModelStore.hasRoom(available: nil))
        XCTAssertEqual(SpeciesModelStore.spaceNeeded, 1_500_000_000)
    }

    func testNoSpaceStopsBeforeAnythingIsWritten() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("species-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let pack = base.appendingPathComponent("p.pack")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try Data("not a pack".utf8).write(to: pack)
        // An unreadable pack fails at once; a readable one with no room would throw notEnoughSpace before unpacking.
        XCTAssertThrowsError(try SpeciesModelStore.compiledModel(packURL: pack, base: base, available: 10))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SpeciesModelStore.root(base: base).path))
    }

    func testOnePhotoIsClaimedByOneScreenAtATime() {
        var pending = SpeciesCoalescer()
        XCTAssertTrue(pending.claim("a"))
        XCTAssertFalse(pending.claim("a"))
        XCTAssertTrue(pending.claim("b"))
        pending.release("a")
        XCTAssertTrue(pending.claim("a"))
        XCTAssertEqual(pending.count, 2)
    }

    func testIntegerGroupsGiveTheSameRanksAsNames() {
        let labels = (0..<30).map { i in
            SpeciesLabel(ranks: ["Animalia", "Chordata", i % 2 == 0 ? "Aves" : "Mammalia", "O\(i % 3)", "F\(i % 5)", "G\(i % 7)", "G\(i % 7) s\(i)"],
                         common: "")
        }
        let p: [Float] = (0..<30).map { Float(($0 * 37) % 11 + 1) }
        let total = p.reduce(0, +)
        let probabilities = p.map { $0 / total }
        var index = SpeciesIndex(labels: labels, matrix: [Float](repeating: 0, count: 30), dim: 1, logitScale: 1)
        let plain = SpeciesClassifier.ranked(probabilities, index: index, rank: .family, k: 5)
        index.buildGroups()
        let grouped = SpeciesClassifier.ranked(probabilities, index: index, rank: .family, k: 5)
        XCTAssertEqual(plain.map(\.name), grouped.map(\.name))
        XCTAssertEqual(plain.map(\.probability), grouped.map(\.probability))
        // Sum by hand for the first family (a group is the whole lineage up to the family, not the name alone).
        let key = labels[grouped[0].row].key(upTo: .family)
        let expected = zip(labels, probabilities).filter { $0.0.key(upTo: .family) == key }.reduce(0.0) { $0 + Double($1.1) }
        XCTAssertEqual(grouped[0].probability, expected, accuracy: 1e-6)
        XCTAssertEqual(SpeciesClassifier.topIndices([1, 5, 5, 3, 0], k: 3), [1, 2, 3])
        XCTAssertEqual(SpeciesClassifier.topIndices([2], k: 3), [0])
    }

    // MARK: When the pass may run

    func testThePassWaitsForMemoryThenAnImportThenAnotherAnalysis() {
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: false, importRunning: false, secondsSinceMemoryWarning: nil), .none)
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: true, importRunning: false, secondsSinceMemoryWarning: nil), .otherAnalysis)
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: true, importRunning: true, secondsSinceMemoryWarning: nil), .importRunning)
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: true, importRunning: true, secondsSinceMemoryWarning: 5), .memory)
        XCTAssertEqual(SpeciesRunGate.hold(otherAnalysisRunning: false, importRunning: false,
                                           secondsSinceMemoryWarning: SpeciesRunGate.memoryQuietSeconds + 1), .none)
        XCTAssertNil(SpeciesRunGate.Hold.none.line)
        XCTAssertNotNil(SpeciesRunGate.Hold.memory.line)
        XCTAssertTrue(SpeciesRunGate.importKinds.contains(.cardImport))
        XCTAssertFalse(SpeciesRunGate.importKinds.contains(.cullAnalysis))
    }

    func testAMemoryWarningDuringThePassStopsIt() {
        XCTAssertTrue(SpeciesRunGate.mayContinue(runningFor: 30, secondsSinceMemoryWarning: nil))
        XCTAssertTrue(SpeciesRunGate.mayContinue(runningFor: 30, secondsSinceMemoryWarning: 31), "the warning came before the pass")
        XCTAssertFalse(SpeciesRunGate.mayContinue(runningFor: 30, secondsSinceMemoryWarning: 2))
    }

    // MARK: Words for a group

    func testAGroupGetsAPlainWordOnlyWhenMostOfItSharesIt() {
        let dim = 4
        func row(_ axis: Int) -> [Float] { (0..<dim).map { $0 == axis ? 1 : 0 } }
        let labels = [
            SpeciesLabel(ranks: ["Animalia", "Chordata", "Aves", "Charadriiformes", "Laridae", "Larus", "Larus argentatus"], common: "Herring Gull"),
            SpeciesLabel(ranks: ["Animalia", "Chordata", "Aves", "Charadriiformes", "Laridae", "Larus", "Larus delawarensis"], common: "ring-billed gull"),
            SpeciesLabel(ranks: ["Animalia", "Chordata", "Aves", "Anseriformes", "Anatidae", "Anas", "Anas platyrhynchos"], common: "mallard"),
            SpeciesLabel(ranks: ["Animalia", "Chordata", "Aves", "Anseriformes", "Anatidae", "Anas", "Anas crecca"], common: "")
        ]
        let index = SpeciesIndex(labels: labels, matrix: row(0) + row(1) + row(2) + row(3), dim: dim, logitScale: 10)
        let even: [Float] = [0.25, 0.25, 0.25, 0.25]
        XCTAssertEqual(SpeciesClassifier.groupNoun(even, index: index, rank: .genus, key: labels[0].key(upTo: .genus)), "gull")
        // Half of Anas has no common name, the other half is "mallard": no word is better than a wrong one.
        XCTAssertNil(SpeciesClassifier.groupNoun(even, index: index, rank: .genus, key: labels[2].key(upTo: .genus)))
        XCTAssertEqual(SpeciesClassifier.lastWord("Ring-billed Gull"), "gull")
        XCTAssertNil(SpeciesClassifier.lastWord(""))
        let gulls = SpeciesPrediction(rank: .genus, top: [SpeciesCandidate(name: "Larus", common: "", probability: 0.85)], kingdom: "Animalia",
                                      taxClass: "Aves", speciesProbability: 0.4, bestSimilarity: 0.8, groupNoun: "gull")
        XCTAssertEqual(SpeciesWording.text(gulls), "Probably a kind of gull (genus Larus)")
        var family = gulls
        family.rank = .family
        family.top = [SpeciesCandidate(name: "Laridae", common: "", probability: 0.6)]
        family.groupNoun = nil
        XCTAssertEqual(SpeciesWording.text(family), "Possibly a bird of the family Laridae")
        var bird = family
        bird.rank = .taxClass
        bird.top = [SpeciesCandidate(name: "Aves", common: "", probability: 0.7)]
        XCTAssertEqual(SpeciesWording.text(bird), "Possibly a bird")
    }

    func testEvidenceKeepsTheTaxonomyAndTheLikeliestSpecies() throws {
        let prediction = SpeciesPrediction(rank: .species, top: [SpeciesCandidate(name: "Vulpes vulpes", common: "red fox", probability: 0.9)],
                                           kingdom: "Animalia", taxClass: "Mammalia", speciesProbability: 0.9, bestSimilarity: 0.8,
                                           lineage: lineage("Mammalia"),
                                           speciesTop: [SpeciesCandidate(name: "Vulpes vulpes", common: "red fox", probability: 0.9)])
        let evidence = SpeciesEvidence.make(embedding: [1, 0], answer: SpeciesAnswer(prediction: prediction, matrix: .animals), modelTag: "t")
        XCTAssertEqual(evidence.lineage?[2], "Mammalia")
        XCTAssertEqual(evidence.common, "red fox")
        XCTAssertEqual(evidence.candidates?.first?.name, "Vulpes vulpes")
        XCTAssertEqual(WildlifeTaxon(evidence: evidence)?.kind, .mammal)
        XCTAssertNotEqual(SpeciesEvidence.currentModelTag, SpeciesIdentifier.modelTag, "results without the taxonomy are identified again")
    }
}
