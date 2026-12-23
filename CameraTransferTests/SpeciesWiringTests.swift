import XCTest
@testable import CameraTransfer

/// Everything pure about species identification wiring: no model, no photos, no bundle files. (Written without
/// a compiler: first run is on the Mac build.)
final class SpeciesWiringTests: XCTestCase {
    private let dim = 8

    private func unit(_ axis: Int, _ other: Int? = nil, mix: Float = 0) -> [Float] {
        var v = [Float](repeating: 0, count: dim)
        v[axis] = 1
        if let other { v[other] = mix }
        return SpeciesMath.normalised(v)!
    }

    private func animalIndex() -> SpeciesIndex {
        let labels = [
            SpeciesLabel(ranks: ["Animalia", "Chordata", "Aves", "Anseriformes", "Anatidae", "Anas", "Anas platyrhynchos"], common: "mallard"),
            SpeciesLabel(ranks: ["Animalia", "Chordata", "Mammalia", "Carnivora", "Canidae", "Vulpes", "Vulpes vulpes"], common: "red fox")
        ]
        return SpeciesIndex(labels: labels, matrix: unit(0) + unit(1), dim: dim, logitScale: 50)
    }

    private func plantIndex() -> SpeciesIndex {
        let labels = [
            SpeciesLabel(ranks: ["Plantae", "Tracheophyta", "Magnoliopsida", "Rosales", "Rosaceae", "Rosa", ""], common: ""),
            SpeciesLabel(ranks: ["Plantae", "Tracheophyta", "Magnoliopsida", "Fabales", "Fabaceae", "Lupinus", ""], common: "")
        ]
        return SpeciesIndex(labels: labels, matrix: unit(2) + unit(3), dim: dim, logitScale: 50, finestRank: .genus)
    }

    // MARK: Two matrices

    func testPlantKindUsesOnlyThePlantMatrixAndNeverNamesASpecies() throws {
        let answer = try XCTUnwrap(SpeciesPlan.answer(embedding: unit(2), kind: .plant, animals: animalIndex(), plants: plantIndex()))
        XCTAssertEqual(answer.matrix, .plants)
        XCTAssertEqual(answer.prediction.rank, .genus)
        XCTAssertEqual(answer.prediction.best?.name, "Rosa")
        XCTAssertEqual(SpeciesWording.text(answer.prediction), "Probably a plant of the genus Rosa")
    }

    func testAnimalKindNeverConsultsThePlantMatrix() throws {
        XCTAssertFalse(SpeciesPlan.consultsPlantsAfterAnimals(kind: .animal, animal: nil))
        // A photo that matches a plant row exactly but is called an animal stays with the animal matrix.
        let answer = try XCTUnwrap(SpeciesPlan.answer(embedding: unit(2), kind: .animal, animals: animalIndex(), plants: plantIndex(), minimumSimilarity: 0))
        XCTAssertEqual(answer.matrix, .animals)
    }

    func testUnknownKindFallsBackToPlantsOnlyWhenTheAnimalAnswerIsUnsure() throws {
        // Sure animal answer: plants are not consulted.
        let sure = try XCTUnwrap(SpeciesPlan.answer(embedding: unit(1), kind: .unknown, animals: animalIndex(), plants: plantIndex()))
        XCTAssertEqual(sure.matrix, .animals)
        XCTAssertEqual(sure.prediction.best?.name, "Vulpes vulpes")
        // A rose: far from every animal row (guard says "not in the list"), so the plant matrix answers.
        let rose = try XCTUnwrap(SpeciesPlan.answer(embedding: unit(2), kind: nil, animals: animalIndex(), plants: plantIndex()))
        XCTAssertEqual(rose.matrix, .plants)
        XCTAssertEqual(rose.prediction.best?.name, "Rosa")
    }

    func testChoiceLogicIsPure() {
        XCTAssertEqual(SpeciesPlan.firstPass(kind: .plant), .plants)
        XCTAssertEqual(SpeciesPlan.firstPass(kind: .animal), .animals)
        XCTAssertEqual(SpeciesPlan.firstPass(kind: nil), .animals)
        XCTAssertTrue(SpeciesPlan.isUnsure(nil))
        let unsure = SpeciesPrediction(rank: .order, top: [SpeciesCandidate(name: "X", common: "", probability: 0.6)], kingdom: "Animalia",
                                       taxClass: "Aves", speciesProbability: 0.1, bestSimilarity: 0.7)
        let sure = SpeciesPrediction(rank: .genus, top: [SpeciesCandidate(name: "Rosa", common: "", probability: 0.9)], kingdom: "Plantae",
                                     taxClass: "Magnoliopsida", speciesProbability: 0.9, bestSimilarity: 0.7)
        XCTAssertTrue(SpeciesPlan.isUnsure(unsure))
        XCTAssertFalse(SpeciesPlan.isUnsure(sure))
        XCTAssertEqual(SpeciesPlan.choose(kind: nil, animal: unsure, plant: sure)?.matrix, .plants)
        XCTAssertEqual(SpeciesPlan.choose(kind: .animal, animal: unsure, plant: sure)?.matrix, .animals)
        XCTAssertEqual(SpeciesPlan.choose(kind: .plant, animal: sure, plant: unsure)?.matrix, .plants)
        XCTAssertEqual(SpeciesPlan.choose(kind: .plant, animal: sure, plant: nil)?.matrix, .animals)
        XCTAssertNil(SpeciesPlan.choose(kind: nil, animal: nil, plant: nil))
    }

    // MARK: Out-of-list guard

    func testMinimumSimilarityIsAStoredProvisionalConstant() {
        XCTAssertEqual(SpeciesConfig.minimumSimilarity, 0.66, accuracy: 1e-6)
    }

    func testPhotoFarFromEveryRowIsNotNamed() throws {
        // Axis 5 is orthogonal to every animal row: best similarity 0, below the guard.
        let guarded = try XCTUnwrap(SpeciesClassifier.predict(embedding: unit(5), index: animalIndex()))
        XCTAssertNil(guarded.rank)
        XCTAssertEqual(SpeciesWording.text(guarded), "Species unclear")
        let unguarded = try XCTUnwrap(SpeciesClassifier.predict(embedding: unit(5), index: animalIndex(), minimumSimilarity: 0))
        XCTAssertEqual(unguarded.bestSimilarity, 0, accuracy: 1e-6)
    }

    // MARK: int8 rows

    func testInt8MatrixGivesTheSameSimilaritiesAsFloats() throws {
        let rows: [[Float]] = [unit(0, 1, mix: 0.3), unit(2, 4, mix: 0.5), unit(3)]
        var bytes: [UInt8] = []
        var scales: [Float] = []
        for row in rows {
            let scale = (row.map { abs($0) }.max() ?? 1) / 127
            scales.append(scale)
            bytes += row.map { UInt8(bitPattern: Int8(($0 / scale).rounded())) }
        }
        var data = Data(bytes)
        // Scales are stored as float16: 0x3C00 etc. are not needed here; the index takes them as Floats.
        data.append(Data(count: rows.count * 2))
        let labels = (0..<3).map { SpeciesLabel(ranks: ["Animalia", "Chordata", "Aves", "O", "F", "G", "G s\($0)"], common: "") }
        let quantised = SpeciesIndex(labels: labels, matrix: [], dim: dim, logitScale: 50, quantized: data, rowScales: scales)
        let floats = SpeciesIndex(labels: labels, matrix: rows.flatMap { $0 }, dim: dim, logitScale: 50)
        XCTAssertTrue(quantised.isConsistent)
        let query = unit(0, 2, mix: 0.4)
        let a = try XCTUnwrap(SpeciesMath.similarities(embedding: query, index: quantised))
        let b = try XCTUnwrap(SpeciesMath.similarities(embedding: query, index: floats))
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: 0.01) }
        var short = quantised
        short.rowScales.removeLast()
        XCTAssertFalse(short.isConsistent)
    }

    // MARK: Model container

    func testPackRoundTripAndTamperDetection() throws {
        let files: [(path: String, data: Data)] = [("Manifest.json", Data("{}".utf8)), ("Data/weights/weight.bin", Data((0..<5000).map { UInt8($0 % 251) }))]
        let pack = SpeciesPack.make(files: files)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pack-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let packURL = folder.appendingPathComponent("p.pack")
        try pack.write(to: packURL)
        let header = try SpeciesPack.unpack(at: packURL, to: folder.appendingPathComponent("out"))
        XCTAssertEqual(header.entries.map(\.path), ["Data/weights/weight.bin", "Manifest.json"])
        XCTAssertEqual(try SpeciesPack.id(of: packURL), header.id)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("out/Data/weights/weight.bin")), files[1].data)
        // The same files always give the same bytes (so the same id).
        XCTAssertEqual(SpeciesPack.make(files: Array(files.reversed())), pack)
        // A flipped byte in the payload is refused.
        var bad = pack
        bad[bad.count - 1] ^= 0xFF
        let badURL = folder.appendingPathComponent("bad.pack")
        try bad.write(to: badURL)
        XCTAssertThrowsError(try SpeciesPack.unpack(at: badURL, to: folder.appendingPathComponent("out2")))
        // Not a pack at all.
        let junk = folder.appendingPathComponent("junk.pack")
        try Data("hello".utf8).write(to: junk)
        XCTAssertThrowsError(try SpeciesPack.id(of: junk))
    }

    func testPackRefusesPathsOutsideItsFolder() throws {
        let pack = SpeciesPack.make(files: [("../escape.txt", Data("x".utf8))])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pack-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("p.pack")
        try pack.write(to: url)
        XCTAssertThrowsError(try SpeciesPack.unpack(at: url, to: folder.appendingPathComponent("out"))) { error in
            XCTAssertEqual(error as? SpeciesPackError, .unsafePath("../escape.txt"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("escape.txt").path))
    }

    func testCompiledFolderChangesWithPackIDAndOS() {
        let base = URL(fileURLWithPath: "/tmp/x")
        let a = SpeciesModelStore.folder(packID: String(repeating: "a", count: 64), os: "Version 27.0 (Build 1)", base: base)
        let b = SpeciesModelStore.folder(packID: String(repeating: "b", count: 64), os: "Version 27.0 (Build 1)", base: base)
        let c = SpeciesModelStore.folder(packID: String(repeating: "a", count: 64), os: "Version 27.1 (Build 2)", base: base)
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(a, SpeciesModelStore.folder(packID: String(repeating: "a", count: 64), os: "Version 27.0 (Build 1)", base: base))
        XCTAssertFalse(a.lastPathComponent.contains(" "))
    }

    // MARK: Evidence kept with a frame

    func testOldFrameAnalysisJSONStillDecodesAndTheVersionIsUnchanged() throws {
        XCTAssertEqual(FrameAnalysis.currentVersion, 6)
        let encoded = try JSONEncoder().encode(FrameAnalysis())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["species"], "a frame without a result writes no species key")
        object.removeValue(forKey: "species")
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(FrameAnalysis.self, from: old)
        XCTAssertNil(decoded.species)
        XCTAssertEqual(decoded.version, FrameAnalysis.currentVersion)
    }

    func testEvidenceSurvivesTheCacheEncoding() throws {
        let prediction = SpeciesPrediction(rank: .species, top: [SpeciesCandidate(name: "Vulpes vulpes", common: "red fox", probability: 0.9)],
                                           kingdom: "Animalia", taxClass: "Mammalia", speciesProbability: 0.9, bestSimilarity: 0.8)
        let evidence = SpeciesEvidence.make(embedding: unit(1), answer: SpeciesAnswer(prediction: prediction, matrix: .animals), modelTag: "tag")
        XCTAssertEqual(evidence.embedding.count, dim)
        XCTAssertEqual(evidence.text, "Probably a red fox (Vulpes vulpes)")
        var analysis = FrameAnalysis()
        analysis.species = evidence
        let back = try JSONDecoder().decode(FrameAnalysis.self, from: JSONEncoder().encode(analysis))
        XCTAssertEqual(back.species, evidence)
    }

    private func evidence(_ rank: SpeciesRank?, _ p: Double, text: String, model: String = SpeciesEvidence.currentModelTag) -> SpeciesEvidence {
        SpeciesEvidence(embedding: Data(), rank: rank, name: "n", probability: p, speciesProbability: p, model: model, text: text, matrix: .animals)
    }

    func testBurstShowsTheClearestResultOfItsCurrentModelOnly() {
        let fine = evidence(.species, 0.9, text: "Probably a red fox (Vulpes vulpes)")
        let coarse = evidence(.family, 0.6, text: "Possibly a member of the family Canidae")
        let stale = evidence(.species, 0.99, text: "old", model: "older-model")
        XCTAssertEqual(SpeciesPass.best(of: [coarse, nil, fine])?.text, fine.text)
        XCTAssertEqual(SpeciesPass.best(of: [stale, coarse])?.text, coarse.text)
        XCTAssertNil(SpeciesPass.best(of: [stale, nil]))
        XCTAssertNil(SpeciesPass.best(of: []))
    }

    // MARK: Which frames get identified

    func testOnlyAnimalAndPlantBurstsWithoutAResultAreIdentified() {
        let mine = SpeciesEvidence.currentModelTag
        XCTAssertTrue(SpeciesPass.needsIdentifying(kind: .animal, existing: [nil, nil]))
        XCTAssertTrue(SpeciesPass.needsIdentifying(kind: .plant, existing: []))
        XCTAssertFalse(SpeciesPass.needsIdentifying(kind: .person, existing: []))
        XCTAssertFalse(SpeciesPass.needsIdentifying(kind: .landscape, existing: []))
        XCTAssertFalse(SpeciesPass.needsIdentifying(kind: nil, existing: []))
        XCTAssertFalse(SpeciesPass.needsIdentifying(kind: .animal, existing: [nil, evidence(.genus, 0.7, text: "t")], modelTag: mine))
        XCTAssertTrue(SpeciesPass.needsIdentifying(kind: .animal, existing: [evidence(.genus, 0.7, text: "t", model: "old")]))
    }

    func testBestOneOrTwoFramesByScore() {
        let id = { CullContentID(rawValue: $0) }
        XCTAssertEqual(SpeciesPass.framesPerBurst(frameCount: 1), 1)
        XCTAssertEqual(SpeciesPass.framesPerBurst(frameCount: 2), 1)
        XCTAssertEqual(SpeciesPass.framesPerBurst(frameCount: 3), 2)
        XCTAssertEqual(SpeciesPass.framesPerBurst(frameCount: 40), 2)
        let picked = SpeciesPass.frames(scores: [(id("a"), 0.5), (id("b"), 0.9), (id("c"), 0.7)])
        XCTAssertEqual(picked.map(\.rawValue), ["b", "c"])
        XCTAssertEqual(SpeciesPass.frames(scores: [(id("a"), 0.5), (id("b"), 0.9)]).map(\.rawValue), ["b"])
    }

    // MARK: Settings

    func testSettingsAreOffByDefaultWithoutTheModelOrOnASmallDevice() {
        let defaults = UserDefaults(suiteName: "species-wiring-\(UUID().uuidString)")!
        let gib: UInt64 = 1_073_741_824
        XCTAssertFalse(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 8 * gib, modelAvailable: false))
        XCTAssertFalse(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 4 * gib, modelAvailable: true))
        XCTAssertFalse(SpeciesSettings.experimentalBurstHelpers(defaults: defaults))
        defaults.set(true, forKey: SpeciesSettings.enabledKey)
        XCTAssertTrue(SpeciesSettings.isEnabled(defaults: defaults, physicalMemory: 4 * gib, modelAvailable: true))
        XCTAssertNotEqual(SpeciesSettings.enabledKey, SpeciesSettings.experimentalKey)
        XCTAssertEqual(SpeciesSettings.modelMissingLine, "Species model is not in this build.")
    }

    // MARK: Wildlife Log

    private func burst(_ id: String, kind: WildlifeKind = .mammal, species: String?) -> WildlifeBurst {
        WildlifeBurst(id: id, date: Date(timeIntervalSince1970: 1_765_000_000), frames: 5, kept: 1, kind: kind, bestFrame: "P|\(id)", species: species)
    }

    func testLogExportKeepsTheHedgeWords() {
        let bursts = [burst("a", species: "Probably a red fox (Vulpes vulpes)")]
        let entries = WildlifeLog.entries(bursts)
        let text = WildlifeLog.text(entries, notes: [:])
        XCTAssertTrue(text.contains("Possible mammal; Probably a red fox (Vulpes vulpes)"))
        XCTAssertTrue(text.hasSuffix("Kinds and species are estimated on this device and can be wrong, except names marked as yours."))
        // No species: the old footer, unchanged.
        let plain = WildlifeLog.text(WildlifeLog.entries([burst("b", species: nil)]), notes: [:])
        XCTAssertTrue(plain.hasSuffix("Kinds are estimates and general; species are not identified."))
        XCTAssertFalse(plain.contains(";  "))
    }

    func testThePersonsOwnKindWinsOverTheSpeciesLine() {
        let entries = WildlifeLog.entries([burst("a", kind: .mammal, species: "Possibly a mammal of the genus Canis")])
        let entry = entries[0]
        XCTAssertEqual(WildlifeLog.speciesLine(entry, note: nil), "Possibly a mammal of the genus Canis")
        var changed = WildlifeNote()
        changed.kind = .bird
        XCTAssertNil(WildlifeLog.speciesLine(entry, note: changed))
        var confirmed = WildlifeNote()
        confirmed.kind = .mammal
        XCTAssertNotNil(WildlifeLog.speciesLine(entry, note: confirmed))
        var notAnimal = WildlifeNote()
        notAnimal.notAnimal = true
        XCTAssertNil(WildlifeLog.speciesLine(entry, note: notAnimal))
    }

    // MARK: Benchmark and samples

    func testBenchmarkSummary() throws {
        XCTAssertNil(SpeciesBenchmark.summarize([]))
        let odd = try XCTUnwrap(SpeciesBenchmark.summarize([30, 10, 20]))
        XCTAssertEqual(odd.median, 20)
        XCTAssertEqual(odd.p95, 30)
        let many = try XCTUnwrap(SpeciesBenchmark.summarize((1...20).map(Double.init)))
        XCTAssertEqual(many.median, 10.5)
        XCTAssertEqual(many.p95, 19)
        XCTAssertEqual(SpeciesBenchmark.thermalName(.nominal), "nominal")
    }

    func testBenchmarkWithoutAModelSaysSo() {
        let result = SpeciesBenchmarkResult(loadSeconds: nil, computeUnits: nil, runs: [], medianMillis: nil, p95Millis: nil, memoryBeforeMB: nil,
                                            memoryAfterMB: nil, memoryPeakMB: nil, thermal: "nominal", failure: SpeciesSettings.modelMissingLine)
        XCTAssertEqual(result.lines, ["Benchmark could not run: Species model is not in this build."])
    }

    func testSampleLinesAreStableAndUseTheHedgeWords() {
        for kind in [SubjectKind.animal, .plant] {
            let first = SpeciesSample.line(kind: kind, wildlife: nil, seed: "burst-1")
            XCTAssertEqual(first, SpeciesSample.line(kind: kind, wildlife: nil, seed: "burst-1"))
            XCTAssertFalse(first.contains(" is "))
            XCTAssertTrue(first.hasPrefix("Probably") || first.hasPrefix("Possibly") || first == "Species unclear")
        }
        XCTAssertTrue(SpeciesSample.line(kind: .plant, wildlife: nil, seed: "x").contains("plant") || SpeciesSample.line(kind: .plant, wildlife: nil, seed: "x") == "Species unclear")
    }
}
