import XCTest
@testable import CameraTransfer

/// Synthetic embeddings only: no model, no photos. (Written without a compiler: first run is on the Mac build.)
final class SpeciesScoringTests: XCTestCase {
    private let dim = 8

    private func unit(_ axis: Int, _ other: Int? = nil, mix: Float = 0) -> [Float] {
        var v = [Float](repeating: 0, count: dim)
        v[axis] = 1
        if let other { v[other] = mix }
        return SpeciesMath.normalised(v)!
    }

    /// Four rows: two eagles (same genus), one duck (other family, same class), one fox (other class).
    private func index() -> SpeciesIndex {
        let rows: [(String, String, String)] = [
            ("Aves|Accipitriformes|Accipitridae|Haliaeetus|Haliaeetus leucocephalus", "bald eagle", "0"),
            ("Aves|Accipitriformes|Accipitridae|Haliaeetus|Haliaeetus albicilla", "white-tailed eagle", "1"),
            ("Aves|Anseriformes|Anatidae|Anas|Anas platyrhynchos", "mallard", "2"),
            ("Mammalia|Carnivora|Canidae|Vulpes|Vulpes vulpes", "red fox", "3")
        ]
        var labels: [SpeciesLabel] = []
        var matrix: [Float] = []
        for (path, common, axis) in rows {
            let p = path.split(separator: "|").map(String.init)
            let kingdom = "Animalia", phylum = "Chordata"
            labels.append(SpeciesLabel(ranks: [kingdom, phylum] + p, common: common))
            // Eagles are close to each other (shared component on axis 4), others orthogonal.
            var v = unit(Int(axis)!)
            if axis == "0" || axis == "1" { v = SpeciesMath.normalised(zip(v, unit(4)).map { $0 + 0.5 * $1 })! }
            matrix += v
        }
        return SpeciesIndex(labels: labels, matrix: matrix, dim: dim, logitScale: 50)
    }

    func testHalfToFloat() {
        XCTAssertEqual(SpeciesMath.halfToFloat(0x3C00), 1)
        XCTAssertEqual(SpeciesMath.halfToFloat(0xC000), -2)
        XCTAssertEqual(SpeciesMath.halfToFloat(0x3800), 0.5)
        XCTAssertEqual(SpeciesMath.halfToFloat(0x0000), 0)
        XCTAssertTrue(SpeciesMath.halfToFloat(0x7C00).isInfinite)
        XCTAssertEqual(SpeciesMath.halfToFloat(0x0001), Float(sign: .plus, exponent: -24, significand: 1), accuracy: 1e-12)
        let data = Data([0x00, 0x3C, 0x00, 0xC0])
        XCTAssertEqual(SpeciesMath.floats(fromHalfData: data), [1, -2])
    }

    func testLabelParsing() {
        let line = "Animalia\tChordata\tAves\tAnseriformes\tAnatidae\tAnas\tAnas platyrhynchos\tmallard"
        let label = SpeciesLabel.parse(line: Substring(line))
        XCTAssertEqual(label?.common, "mallard")
        XCTAssertEqual(label?.name(at: .family), "Anatidae")
        XCTAssertNil(SpeciesLabel.parse(line: Substring("too\tfew")))
        let noCommon = SpeciesLabel.parse(line: Substring("Animalia\tChordata\tAves\tA\tB\tC\tC d\t"))
        XCTAssertEqual(noCommon?.common, "")
    }

    func testProbabilitiesSumToOneAndRankTheNearestRowFirst() throws {
        let probabilities = try XCTUnwrap(SpeciesMath.probabilities(embedding: unit(3), index: index()))
        XCTAssertEqual(probabilities.reduce(0, +), 1, accuracy: 1e-4)
        XCTAssertEqual(SpeciesClassifier.topIndices(probabilities.map(Double.init), k: 1), [3])
    }

    func testClearPhotoGivesSpeciesWithCommonName() throws {
        let prediction = try XCTUnwrap(SpeciesClassifier.predict(embedding: unit(3), index: index(), minimumSimilarity: 0))
        XCTAssertEqual(prediction.rank, .species)
        XCTAssertEqual(prediction.best?.name, "Vulpes vulpes")
        XCTAssertEqual(prediction.best?.common, "red fox")
        XCTAssertEqual(prediction.certainty, .probably)
        XCTAssertEqual(SpeciesWording.text(prediction), "Probably a red fox (Vulpes vulpes)")
    }

    func testTwoCloseEaglesFallBackToGenus() throws {
        // Halfway between the two eagles: neither species reaches 0.6, the genus does.
        let both = try XCTUnwrap(SpeciesMath.normalised(zip(unit(0), unit(1)).map { $0 + $1 }))
        let prediction = try XCTUnwrap(SpeciesClassifier.predict(embedding: both, index: index(), minimumSimilarity: 0))
        XCTAssertEqual(prediction.rank, .genus)
        XCTAssertEqual(prediction.best?.name, "Haliaeetus")
        // Both eagles are called "... eagle": the genus gets that plain word.
        XCTAssertEqual(prediction.groupNoun, "eagle")
        XCTAssertEqual(SpeciesWording.text(prediction), "Probably a kind of eagle (genus Haliaeetus)")
        XCTAssertEqual(prediction.lineage[2], "Aves")
        XCTAssertEqual(prediction.speciesTop.count, 4, "the five likeliest species are kept whatever rank is reported")
    }

    func testBetweenFamiliesFallsBackToOrderOrClassAndNeverClaimsSpecies() throws {
        // Between an eagle and a duck: same class (Aves) only.
        // Weights chosen so the eagle row and the duck row score equally; a low scale keeps them near 0.5 each.
        let mix = try XCTUnwrap(SpeciesMath.normalised(zip(unit(0), unit(2)).map { $0 + 0.894 * $1 }))
        var soft = index()
        soft.logitScale = 10
        let prediction = try XCTUnwrap(SpeciesClassifier.predict(embedding: mix, index: soft, minimumSimilarity: 0))
        // The eagles (one order) hold half of the probability, the duck the other half: order or class, never finer.
        XCTAssertTrue(prediction.rank == .order || prediction.rank == .taxClass)
        XCTAssertTrue(["Accipitriformes", "Aves"].contains(prediction.best?.name ?? ""))
        // Plain words: "a kind of eagle (order ...)", "a bird of the order ..." or just "a bird", never a species.
        let text = SpeciesWording.text(prediction)
        XCTAssertTrue(text.contains("order Accipitriformes") || text.hasSuffix(" a bird"), text)
        XCTAssertFalse(text.contains("member of"), text)
    }

    func testRankWithAnEmptyNameIsSkipped() throws {
        // In the source taxonomy lizards and snakes have no order name: a group called "" must never be reported.
        let rows = [["Animalia", "Chordata", "Squamata", "", "Iguanidae", "Iguana", "Iguana iguana"],
                    ["Animalia", "Chordata", "Squamata", "", "Corytophanidae", "Basiliscus", "Basiliscus plumifrons"]]
        var matrix: [Float] = []
        for axis in 0..<2 { matrix += unit(axis) }
        let labels = rows.map { SpeciesLabel(ranks: $0, common: "") }
        let squamates = SpeciesIndex(labels: labels, matrix: matrix, dim: dim, logitScale: 50)
        let both = try XCTUnwrap(SpeciesMath.normalised(zip(unit(0), unit(1)).map { $0 + $1 }))
        let prediction = try XCTUnwrap(SpeciesClassifier.predict(embedding: both, index: squamates, minimumSimilarity: 0))
        XCTAssertEqual(prediction.rank, .taxClass)
        XCTAssertEqual(prediction.best?.name, "Squamata")
    }

    func testFlatScoresAreUnclear() throws {
        // Far from every row with a tiny scale: probabilities are flat across classes.
        var flat = index()
        flat.logitScale = 0.01
        let strict: [(SpeciesRank, Double)] = [SpeciesRank.species, .genus, .family, .order, .taxClass].map { ($0, 0.99) }
        let prediction = try XCTUnwrap(SpeciesClassifier.predict(embedding: unit(6), index: flat, minimum: strict, minimumSimilarity: 0))
        XCTAssertNil(prediction.rank)
        XCTAssertEqual(prediction.certainty, .unclear)
        XCTAssertEqual(SpeciesWording.text(prediction), "Species unclear")
    }

    func testWordingNeverStatesCertaintyAndHandlesArticles() {
        XCTAssertEqual(SpeciesWording.article(for: "owl"), "an")
        XCTAssertEqual(SpeciesWording.article(for: "toucan"), "a")
        XCTAssertEqual(SpeciesWording.noun(kingdom: "Plantae", taxClass: "Magnoliopsida"), "plant")
        XCTAssertEqual(SpeciesWording.noun(kingdom: "Animalia", taxClass: "Aves"), "bird")
        let p = SpeciesPrediction(rank: .species, top: [SpeciesCandidate(name: "Ramphastos sulfuratus", common: "", probability: 0.7)],
                                  kingdom: "Animalia", taxClass: "Aves", speciesProbability: 0.7, bestSimilarity: 0.3)
        XCTAssertEqual(SpeciesWording.text(p), "Possibly Ramphastos sulfuratus")
        for candidate in [p] { XCTAssertFalse(SpeciesWording.text(candidate).contains(" is ")) }
    }

    func testInconsistentIndexIsRefused() {
        var broken = index()
        broken.matrix.removeLast()
        XCTAssertNil(SpeciesMath.probabilities(embedding: unit(0), index: broken))
        XCTAssertNil(SpeciesMath.probabilities(embedding: [1, 0], index: index()))
    }

    // MARK: Burst helpers

    private func prediction(_ rank: SpeciesRank?, _ name: String, _ p: Double) -> SpeciesPrediction {
        SpeciesPrediction(rank: rank, top: rank == nil ? [] : [SpeciesCandidate(name: name, common: "", probability: p)],
                          kingdom: "Animalia", taxClass: "Aves", speciesProbability: p, bestSimilarity: 0.3)
    }

    private func frame(_ n: Int, score: Double = 1, embedding: [Float]? = nil, prediction: SpeciesPrediction? = nil) -> SpeciesFrameEvidence {
        SpeciesFrameEvidence(id: CullContentID(rawValue: "f\(n)"), score: score, embedding: embedding, prediction: prediction)
    }

    func testCosineDistance() {
        XCTAssertEqual(SpeciesMath.cosineDistance(unit(0), unit(0)) ?? 9, 0, accuracy: 1e-6)
        XCTAssertEqual(SpeciesMath.cosineDistance(unit(0), unit(1)) ?? 9, 1, accuracy: 1e-6)
        XCTAssertNil(SpeciesMath.cosineDistance([0, 0], [1, 0]))
        XCTAssertNil(SpeciesMath.cosineDistance([1], [1, 0]))
    }

    func testSameSubjectByDistanceAndByConfidentDifferentNames() {
        let a = frame(1, embedding: unit(0))
        let near = frame(2, embedding: unit(0, 1, mix: 0.05))
        let far = frame(3, embedding: unit(1))
        XCTAssertEqual(SpeciesBurst.sameSubject(a, near), true)
        XCTAssertEqual(SpeciesBurst.sameSubject(a, far), false)
        XCTAssertNil(SpeciesBurst.sameSubject(a, frame(4)))
        // Close embeddings but two confident, different species: different subjects.
        let x = frame(5, embedding: unit(0), prediction: prediction(.species, "Anas platyrhynchos", 0.9))
        let y = frame(6, embedding: unit(0), prediction: prediction(.species, "Anas acuta", 0.9))
        XCTAssertEqual(SpeciesBurst.sameSubject(x, y), false)
    }

    func testSplitBySubject() {
        let frames = [frame(0, embedding: unit(0)), frame(1, embedding: unit(0, 1, mix: 0.05)),
                      frame(2, embedding: unit(1)), frame(3, embedding: nil), frame(4, embedding: unit(1, 0, mix: 0.05))]
        XCTAssertEqual(SpeciesBurst.splitBySubject(frames), [[0, 1], [2, 3, 4]])
    }

    func testPoseClustersAndDistinctKeepers() {
        // Two poses (axis 0 and axis 1); the best frame of each is kept, a clearly worse pose is not.
        let frames = [frame(0, score: 1.0, embedding: unit(0)), frame(1, score: 0.9, embedding: unit(0, 5, mix: 0.02)),
                      frame(2, score: 0.95, embedding: unit(1)), frame(3, score: 0.2, embedding: unit(2))]
        let clusters = SpeciesBurst.poseClusters(frames, distance: 0.1)
        XCTAssertEqual(clusters.map { $0.map { frames[$0].id.rawValue } }, [["f0", "f1"], ["f2"], ["f3"]])
        XCTAssertEqual(SpeciesBurst.distinctKeepers(frames, limit: 3).map(\.rawValue), ["f0", "f2"])
        XCTAssertEqual(SpeciesBurst.distinctKeepers(frames, limit: 1).map(\.rawValue), ["f0"])
        XCTAssertEqual(SpeciesBurst.distinctKeepers([], limit: 3), [])
    }

    func testConfidenceFactorIsOffByDefaultSmallAndRelative() {
        XCTAssertFalse(SpeciesCullSettings.isEnabled(defaults: UserDefaults(suiteName: "species-test-\(UUID().uuidString)")!))
        let e = unit(0)
        let frames = [frame(0, embedding: e, prediction: prediction(.species, "A b", 0.95)),
                      frame(1, embedding: e, prediction: prediction(.species, "A b", 0.9)),
                      frame(2, embedding: e, prediction: prediction(.family, "Fam", 0.6))]
        XCTAssertEqual(SpeciesBurst.speciesConfidenceFactors(frames, enabled: false), [:])
        let factors = SpeciesBurst.speciesConfidenceFactors(frames, enabled: true)
        let limit = SpeciesBurstConfig().maxFactor
        XCTAssertEqual(factors.count, 3)
        XCTAssertTrue(factors.values.allSatisfy { abs($0) <= limit + 1e-12 })
        XCTAssertGreaterThan(factors[frames[0].id] ?? 0, 0)
        XCTAssertLessThan(factors[frames[2].id] ?? 0, 0)
    }

    func testRareSpeciesBurstGetsNoFactor() {
        // Every frame only reaches family: nothing differs, nobody is punished.
        let e = unit(0)
        let frames = (0..<3).map { frame($0, embedding: e, prediction: prediction(.family, "Fam", 0.6)) }
        let factors = SpeciesBurst.speciesConfidenceFactors(frames, enabled: true)
        XCTAssertTrue(factors.values.allSatisfy { $0 == 0 })
    }

    func testMixedSubjectBurstOrSingleResultGetsNoFactor() {
        let mixed = [frame(0, embedding: unit(0), prediction: prediction(.species, "A b", 0.9)),
                     frame(1, embedding: unit(1), prediction: prediction(.species, "C d", 0.9))]
        XCTAssertEqual(SpeciesBurst.speciesConfidenceFactors(mixed, enabled: true), [:])
        XCTAssertEqual(SpeciesBurst.speciesConfidenceFactors([mixed[0]], enabled: true), [:])
    }

    func testFramesToIdentifyAndCropRect() {
        let id = { CullContentID(rawValue: $0) }
        let picked = SpeciesBurst.framesToIdentify(scores: [(id("a"), 0.5, true), (id("b"), 0.9, true), (id("c"), 1.0, false), (id("d"), 0.7, true)],
                                                   perBurst: 2)
        XCTAssertEqual(picked.map(\.rawValue), ["b", "d"])
        let rect = SpeciesBurst.cropRect(subject: NormRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), imageWidth: 1000, imageHeight: 500)
        XCTAssertEqual(rect.minX, 370, accuracy: 1)
        XCTAssertEqual(rect.minY, 185, accuracy: 1)
        XCTAssertEqual(rect.width, 260, accuracy: 2)
        XCTAssertEqual(rect.height, 130, accuracy: 2)
        let edge = SpeciesBurst.cropRect(subject: NormRect(x: 0.9, y: 0.9, width: 0.2, height: 0.2), imageWidth: 100, imageHeight: 100)
        XCTAssertLessThanOrEqual(edge.maxX, 100)
        XCTAssertLessThanOrEqual(edge.maxY, 100)
    }
}
