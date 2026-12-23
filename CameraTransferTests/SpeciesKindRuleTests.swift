import XCTest
@testable import CameraTransfer

/// A stored species result as evidence for a burst's kind (`SpeciesKindRule`), and that nothing changes when
/// identification is off. Synthetic frames and results only.
final class SpeciesKindRuleTests: XCTestCase {
    private let weakAnimal = SubjectKindEvidence(kind: .animal, confidence: 0.35, source: .classifier,
                                                 labels: [SubjectLabel(identifier: "bird", confidence: 0.35)])

    private func frame(_ kind: SubjectKindEvidence?, eye: Bool = true) -> FrameAnalysis {
        var a = FrameAnalysis()
        a.subjectMethod = .foregroundMask
        a.subjectBox = NormRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        a.subjectSharpness = 0.05
        a.kind = kind
        if eye {
            let blob = EyeBlob(centre: NormPoint(x: 0.5, y: 0.5), inSubject: NormPoint(x: 0.5, y: 0.5), radius: 0.03,
                               contrast: 0.7, roundness: 0.9, highlight: 0.5)
            a.eye = EyeObservation(source: .blob, location: blob.centre, blobs: [blob])
            a.regions = CullRegionSharpness(headBox: NormRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1), headSource: .eyeSpot,
                                            head: 0.05, rest: 0.03, headAnisotropy: 0.1, restAnisotropy: 0.2, backgroundAnisotropy: 0.1)
        }
        a.areaRegions = CullRegionSharpness(headBox: NormRect(x: 0.3, y: 0.3, width: 0.13, height: 0.13), headSource: .sharpestPatch,
                                            head: 0.05, rest: 0.04, headAnisotropy: 0.1, restAnisotropy: 0.1, backgroundAnisotropy: 0.1)
        return a
    }

    private func species(_ rank: SpeciesRank?, matrix: SpeciesMatrixKind? = .animals,
                         model: String = SpeciesEvidence.currentModelTag) -> SpeciesEvidence {
        SpeciesEvidence(embedding: Data(), rank: rank, name: "Ardea herodias", probability: 0.7, speciesProbability: 0.7,
                        model: model, text: "Probably a great blue heron (Ardea herodias)", matrix: matrix)
    }

    // MARK: The rule

    func testAnAnimalNamedAtOrderOrFinerConfirmsAWeakAnimalBurst() {
        for rank in [SpeciesRank.order, .family, .genus, .species] {
            let result = SpeciesKindRule.apply(detected: weakAnimal, frames: [frame(weakAnimal)], species: species(rank))
            XCTAssertEqual(result?.kind, .animal)
            XCTAssertEqual(result?.confidence, 0.8)
            XCTAssertEqual(result?.source, .classifier, "where the kind came from is not rewritten")
            XCTAssertEqual(result?.labels, weakAnimal.labels)
            XCTAssertTrue(SubjectKindClassifier.allowsAnimalHead(result, config: SubjectKindConfig()), "\(rank): animal rules apply")
        }
        XCTAssertFalse(SubjectKindClassifier.allowsAnimalHead(weakAnimal, config: SubjectKindConfig()), "without it they do not")
    }

    func testWeakOrMissingResultsChangeNothing() {
        let frames = [frame(weakAnimal)]
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: frames, species: nil), weakAnimal)
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: frames, species: species(nil)), weakAnimal, "not in the list")
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: frames, species: species(.taxClass)), weakAnimal,
                       "a bare class (a human limb scores as Mammalia) is not enough")
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: frames, species: species(.species, model: "old-model")),
                       weakAnimal, "another model's result is ignored")
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: frames, species: species(.species, matrix: nil)),
                       weakAnimal, "a result that does not say which list answered")
        XCTAssertNil(SpeciesKindRule.apply(detected: nil, frames: [], species: species(.species)))
    }

    func testAConfidentAnimalIsNotLowered() {
        let strong = SubjectKindEvidence(kind: .animal, confidence: 0.95, source: .animalDetector)
        XCTAssertEqual(SpeciesKindRule.apply(detected: strong, frames: [frame(strong)], species: species(.species)), strong)
    }

    func testPeopleAndOtherKindsAreNeverMadeAnimals() {
        for kind in SubjectKind.allCases where kind != .animal {
            let detected = SubjectKindEvidence(kind: kind, confidence: 0.4, source: .classifier)
            XCTAssertEqual(SpeciesKindRule.apply(detected: detected, frames: [frame(detected)], species: species(.species)), detected,
                           "\(kind) stays \(kind)")
        }
    }

    func testABurstThatLooksLikeAPersonIsNotConfirmedAsAnAnimal() {
        var person = frame(weakAnimal)
        person.faces = [CullFace(box: NormRect(x: 0.45, y: 0.4, width: 0.1, height: 0.12))]
        XCTAssertTrue(PersonGuard.isLikelyPerson(person))
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: [person], species: species(.species)), weakAnimal)
    }

    func testThePersonsOwnChoiceAlwaysWins() {
        let frames = [frame(weakAnimal)]
        for choice in SubjectKind.allCases {
            let kind = CullRanker.effectiveKind(frames, override: choice, species: species(.species))
            XCTAssertEqual(kind?.kind, choice)
            XCTAssertEqual(kind?.source, .you)
            XCTAssertEqual(kind?.confidence, 1)
        }
        let chosen = SubjectKindEvidence(kind: .plant, confidence: 1, source: .you)
        XCTAssertEqual(SpeciesKindRule.apply(detected: chosen, frames: frames, species: species(.species)), chosen)
    }

    func testAPlantAnswerTurnsAKeywordAnimalIntoAPlantButNotADetectedOne() {
        let plant = SpeciesKindRule.apply(detected: weakAnimal, frames: [frame(weakAnimal)], species: species(.family, matrix: .plants))
        XCTAssertEqual(plant?.kind, .plant)
        XCTAssertFalse(SubjectKindClassifier.allowsAnimalHead(plant, config: SubjectKindConfig()))
        XCTAssertEqual(SpeciesKindRule.apply(detected: weakAnimal, frames: [frame(weakAnimal)], species: species(.order, matrix: .plants)),
                       weakAnimal, "an order of plants is too coarse to overrule Vision")
        let cat = SubjectKindEvidence(kind: .animal, confidence: 0.6, source: .animalDetector)
        XCTAssertEqual(SpeciesKindRule.apply(detected: cat, frames: [frame(cat)], species: species(.genus, matrix: .plants)), cat,
                       "a cat / dog detection is not overruled")
    }

    // MARK: Ranking

    func testTheEyeOfAWeakAnimalBurstCountsOnlyWithTheSpeciesResult() {
        let frames = [frame(weakAnimal)]
        let off = CullRanker.effectiveKind(frames, override: nil)
        XCTAssertNil(frames[0].gated(for: off, config: SubjectKindConfig()).eye)
        let on = CullRanker.effectiveKind(frames, override: nil, species: species(.genus))
        XCTAssertEqual(frames[0].gated(for: on, config: SubjectKindConfig()).eye?.source, .blob)
        XCTAssertEqual(frames[0].gated(for: on, config: SubjectKindConfig()).regions?.headSource, .eyeSpot)
    }

    // MARK: Identification off: nothing changes

    private func input(storeSpecies: Bool, useSpecies: Bool) -> CullRegroupInput {
        var items: [CullItem] = []
        var analyses: [CullContentID: FrameAnalysis] = [:]
        for index in 0..<4 {
            let item = CullTestSupport.item("H\(index)", time: 1_700_000_000 + Double(index) * 0.2)
            items.append(item)
            var a = frame(weakAnimal)
            a.subjectSharpness = 0.03 + 0.01 * Double(index)
            if storeSpecies, index == 0 { a.species = species(.species) }
            analyses[item.id] = a
        }
        var input = CullRegroupInput(items: items, analyses: analyses, failed: [], burstEdits: BurstEdits(),
                                     config: CullConfig(), taste: nil, defaultStackOption: .keepAll)
        input.useSpecies = useSpecies
        return input
    }

    func testWithIdentificationOffStoredResultsChangeNothing() {
        let without = CullRegrouper.compute(input(storeSpecies: false, useSpecies: false))
        let stored = CullRegrouper.compute(input(storeSpecies: true, useSpecies: false))
        XCTAssertEqual(stored.map(\.kind), without.map(\.kind))
        XCTAssertEqual(stored.map(\.ranks), without.map(\.ranks))
        XCTAssertEqual(without.first?.kind?.confidence, 0.35)
        let noResult = CullRegrouper.compute(input(storeSpecies: false, useSpecies: true))
        XCTAssertEqual(noResult.map(\.kind), without.map(\.kind), "on, but nothing identified yet")
        XCTAssertEqual(noResult.map(\.ranks), without.map(\.ranks))
    }

    func testWithIdentificationOnTheBurstIsAConfidentAnimal() {
        let on = CullRegrouper.compute(input(storeSpecies: true, useSpecies: true))
        XCTAssertEqual(on.count, 1)
        XCTAssertEqual(on.first?.kind?.kind, .animal)
        XCTAssertEqual(on.first?.kind?.confidence, 0.8)
    }

    @MainActor
    func testTheSessionUsesSpeciesOnlyWhenOnAndTheModelIsThere() {
        struct Stub: SpeciesIdentifying {
            var isAvailable: Bool
            func evidenceInBackground(_ image: CGImage, subject: NormRect?, kind: SubjectKind?) async -> SpeciesEvidence? { nil }
        }
        let cases: [(enabled: Bool, available: Bool, expected: Bool)] = [(false, false, false), (false, true, false),
                                                                          (true, false, false), (true, true, true)]
        for entry in cases {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("species-kind-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let model = CullSessionModel(cache: CullAnalysisCache(directory: folder),
                                         decisionStore: CullDecisionStore(directory: folder),
                                         burstEditStore: CullBurstEditStore(directory: folder),
                                         cameraFilterStore: CullCameraFilterStore(defaults: UserDefaults(suiteName: "species-kind-\(UUID().uuidString)")!),
                                         favoriteStore: CullFavoriteStore(directory: folder))
            model.speciesEnabled = { entry.enabled }
            model.speciesIdentifier = Stub(isAvailable: entry.available)
            XCTAssertEqual(model.speciesKindEvidenceInUse, entry.expected, "\(entry)")
        }
    }
}
