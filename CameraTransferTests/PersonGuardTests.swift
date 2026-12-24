import XCTest
import Vision
@testable import CameraTransfer

/// People are not animals: the person guard and the animal gate (synthetic frames only).
final class PersonGuardTests: XCTestCase {
    private let subject = NormRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)

    private func frame(source: SubjectKindSource = .animalDetector, confidence: Double = 0.6, labels: [SubjectLabel] = [],
                       kind: SubjectKind = .animal, subject box: NormRect? = nil) -> FrameAnalysis {
        var analysis = FrameAnalysis()
        analysis.subjectBox = box ?? subject
        analysis.subjectMethod = .foregroundMask
        analysis.kind = SubjectKindEvidence(kind: kind, confidence: confidence, source: source, labels: labels)
        return analysis
    }

    private func pose(_ box: NormRect, joints: Int = 5) -> HumanPoseBox { HumanPoseBox(box: box, joints: joints) }

    private func species(_ rank: SpeciesRank?, text: String = "Possibly a member of the class Mammalia") -> SpeciesEvidence {
        SpeciesEvidence(embedding: Data(), rank: rank, name: "x", probability: 0.7, speciesProbability: 0.3,
                        model: SpeciesEvidence.currentModelTag, text: text)
    }

    // MARK: Person with a face

    func testFrameJudgedPersonIsAPerson() {
        XCTAssertEqual(PersonGuard.verdict(frame(source: .face, kind: .person)), .kind)
    }

    func testFaceInTheSubjectWithoutAnimalDetectionIsAPerson() {
        var analysis = frame(source: .classifier, confidence: 0.5)
        analysis.faces = [CullFace(box: NormRect(x: 0.45, y: 0.4, width: 0.1, height: 0.12))]
        XCTAssertEqual(PersonGuard.verdict(analysis), .face)
    }

    func testFaceOutsideTheSubjectIsNotTheSubject() {
        var analysis = frame(source: .classifier, confidence: 0.5)
        analysis.faces = [CullFace(box: NormRect(x: 0.05, y: 0.05, width: 0.1, height: 0.12))]
        XCTAssertNil(PersonGuard.verdict(analysis))
    }

    // MARK: Bare limbs

    func testBareLimbWithPoseJointsInTheSubjectIsAPerson() {
        var analysis = frame()
        analysis.human = HumanEvidence(hands: [], bodies: [pose(NormRect(x: 0.32, y: 0.35, width: 0.3, height: 0.3))])
        XCTAssertEqual(PersonGuard.verdict(analysis), .limb)
        var hand = frame()
        hand.human = HumanEvidence(hands: [pose(NormRect(x: 0.35, y: 0.35, width: 0.25, height: 0.25), joints: 12)], bodies: [])
        XCTAssertEqual(PersonGuard.verdict(hand), .limb)
    }

    func testFewJointsOrASmallPoseDoNotCount() {
        var few = frame()
        few.human = HumanEvidence(hands: [], bodies: [pose(NormRect(x: 0.32, y: 0.35, width: 0.3, height: 0.3), joints: 2)])
        XCTAssertNil(PersonGuard.verdict(few))
        var small = frame()
        small.human = HumanEvidence(hands: [pose(NormRect(x: 0.4, y: 0.4, width: 0.05, height: 0.05))], bodies: [])
        XCTAssertNil(PersonGuard.verdict(small))
    }

    func testPeopleOrBodyPartLabelWithNoStrongAnimalIsAPerson() {
        XCTAssertEqual(PersonGuard.verdict(frame(source: .classifier, confidence: 0.5, labels: [SubjectLabel(identifier: "people", confidence: 0.6)])), .label)
        XCTAssertEqual(PersonGuard.verdict(frame(labels: [SubjectLabel(identifier: "foot", confidence: 0.5)])), .label)
    }

    func testBodyOfWaterAndHandToolAreNotPeopleLabels() {
        XCTAssertEqual(PersonGuard.personLabelScore([SubjectLabel(identifier: "body_of_water", confidence: 0.9),
                                                     SubjectLabel(identifier: "hand_tool", confidence: 0.9)]), 0)
    }

    func testPersonLabelDoesNotBeatAStrongerAnimalLabel() {
        let labels = [SubjectLabel(identifier: "people", confidence: 0.45), SubjectLabel(identifier: "dog", confidence: 0.7)]
        XCTAssertNil(PersonGuard.verdict(frame(source: .classifier, confidence: 0.7, labels: labels)))
    }

    func testHumanRectangleThatIsTheSubjectIsAPerson() {
        var analysis = frame(source: .classifier, confidence: 0.5)
        analysis.humanBodies = [CullBody(box: NormRect(x: 0.28, y: 0.28, width: 0.45, height: 0.45), confidence: 0.8)]
        XCTAssertEqual(PersonGuard.verdict(analysis), .body)
    }

    // MARK: Animals stay

    func testPersonHoldingADogKeepsTheDog() {
        var analysis = frame(confidence: 0.95, labels: [SubjectLabel(identifier: "dog", confidence: 0.8), SubjectLabel(identifier: "people", confidence: 0.5)],
                             subject: NormRect(x: 0.5, y: 0.5, width: 0.2, height: 0.2))
        analysis.faces = [CullFace(box: NormRect(x: 0.2, y: 0.1, width: 0.1, height: 0.12))]
        analysis.humanBodies = [CullBody(box: NormRect(x: 0.1, y: 0.05, width: 0.7, height: 0.9), confidence: 0.9)]
        analysis.human = HumanEvidence(hands: [pose(NormRect(x: 0.5, y: 0.55, width: 0.1, height: 0.1))], bodies: [])
        XCTAssertNil(PersonGuard.verdict(analysis))
        XCTAssertTrue(AnimalGate.isAnimal(frames: [analysis], species: nil))
    }

    func testMonkeyWithAVisionDetectionStays() {
        let analysis = frame(confidence: 0.9, labels: [SubjectLabel(identifier: "monkey", confidence: 0.7)])
        XCTAssertNil(PersonGuard.verdict(analysis))
        XCTAssertTrue(AnimalGate.isAnimal(frames: [analysis], species: species(.taxClass)))
    }

    func testPlantAndHandsKeepThePlant() {
        var analysis = frame(source: .classifier, confidence: 0.7, kind: .plant)
        analysis.human = HumanEvidence(hands: [pose(NormRect(x: 0.35, y: 0.35, width: 0.25, height: 0.25))], bodies: [])
        XCTAssertNil(PersonGuard.verdict(analysis))
    }

    // MARK: The animal gate

    func testClassOnlyMammalWithNoDetectionIsLeftOut() {
        let analysis = frame(source: .classifier, confidence: 0.6, labels: [SubjectLabel(identifier: "mammal", confidence: 0.6)])
        XCTAssertFalse(AnimalGate.isAnimal(frames: [analysis], species: species(.taxClass)))
        XCTAssertFalse(AnimalGate.isAnimal(frames: [analysis], species: nil))
    }

    func testFinerSpeciesResultOrASpecificLabelOrDetectionKeepsIt() {
        let weak = frame(source: .classifier, confidence: 0.6, labels: [SubjectLabel(identifier: "animal", confidence: 0.6)])
        XCTAssertTrue(AnimalGate.isAnimal(frames: [weak], species: species(.family)))
        let specific = frame(source: .classifier, confidence: 0.6, labels: [SubjectLabel(identifier: "fox", confidence: 0.6)])
        XCTAssertTrue(AnimalGate.isAnimal(frames: [specific], species: nil))
        XCTAssertTrue(AnimalGate.isAnimal(frames: [frame()], species: nil))
    }

    func testMostlyPersonFramesLeaveTheBurstOut() {
        var person = frame()
        person.human = HumanEvidence(hands: [], bodies: [pose(NormRect(x: 0.32, y: 0.35, width: 0.3, height: 0.3))])
        XCTAssertFalse(AnimalGate.isAnimal(frames: [person, person, frame()], species: nil))
        XCTAssertTrue(AnimalGate.isAnimal(frames: [person, frame(), frame()], species: nil))
    }

    // MARK: Old saved results

    func testOldAnalysisWithoutTheNewFieldDecodesAndKeepsTheVersion() throws {
        let data = try JSONEncoder().encode(frame())
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(text.contains("\"human\""))
        let decoded = try JSONDecoder().decode(FrameAnalysis.self, from: data)
        XCTAssertNil(decoded.human)
        XCTAssertEqual(FrameAnalysis.currentVersion, 7)
        XCTAssertEqual(decoded.version, FrameAnalysis.currentVersion)
    }

    func testOldAnalysisWithAFaceIsStillCaughtWithoutPoseData() {
        var analysis = frame(source: .classifier, confidence: 0.5)
        analysis.faces = [CullFace(box: NormRect(x: 0.45, y: 0.4, width: 0.1, height: 0.12))]
        XCTAssertNil(analysis.human)
        XCTAssertFalse(AnimalGate.isAnimal(frames: [analysis], species: nil))
    }

    func testRefreshSelectsOnlyAnimalFramesWithoutPoseEvidence() {
        var done = frame()
        done.human = HumanEvidence()
        let entries: [(id: CullContentID, analysis: FrameAnalysis)] = [
            (CullContentID(rawValue: "a"), frame()), (CullContentID(rawValue: "b"), done),
            (CullContentID(rawValue: "c"), frame(kind: .plant)), (CullContentID(rawValue: "d"), frame(source: .you))]
        XCTAssertEqual(HumanRefresh.select(entries).map(\.rawValue), ["a"])
        let merged = HumanRefresh.merge(entries[0].analysis, human: HumanEvidence())
        XCTAssertNotNil(merged.human)
        var expected = entries[0].analysis
        expected.human = HumanEvidence()
        XCTAssertEqual(merged, expected)
    }

    // MARK: The species pass

    func testSpeciesPassIsSkippedForAPersonSubject() {
        var person = frame()
        person.human = HumanEvidence(hands: [], bodies: [pose(NormRect(x: 0.32, y: 0.35, width: 0.3, height: 0.3))])
        XCTAssertFalse(AnimalGate.allowsSpeciesPass(kind: .animal, frames: [person]))
        XCTAssertNil(AnimalGate.speciesText(species(.species, text: "Probably a red fox (Vulpes vulpes)"), kind: .animal, frames: [person]))
        XCTAssertTrue(AnimalGate.allowsSpeciesPass(kind: .animal, frames: [frame()]))
        XCTAssertTrue(AnimalGate.allowsSpeciesPass(kind: .plant, frames: [person]))
    }

    func testClassLevelWordsAreHiddenWithoutADetection() {
        let classifier = frame(source: .classifier, confidence: 0.6, labels: [SubjectLabel(identifier: "fox", confidence: 0.6)])
        XCTAssertNil(AnimalGate.speciesText(species(.taxClass), kind: .animal, frames: [classifier]))
        XCTAssertNotNil(AnimalGate.speciesText(species(.taxClass), kind: .animal, frames: [frame()]))
        XCTAssertNotNil(AnimalGate.speciesText(species(.family, text: "Possibly a member of the family Canidae"), kind: .animal, frames: [classifier]))
        XCTAssertNotNil(AnimalGate.speciesText(species(.taxClass, text: "Possibly a plant"), kind: .plant, frames: [classifier]))
    }

    func testBurstKindKeepsItsLabels() {
        let one = SubjectKindEvidence(kind: .animal, confidence: 0.6, source: .classifier, labels: [SubjectLabel(identifier: "fox", confidence: 0.4)])
        let two = SubjectKindEvidence(kind: .animal, confidence: 0.7, source: .classifier, labels: [SubjectLabel(identifier: "fox", confidence: 0.6)])
        let burst = SubjectKindClassifier.burstKind([one, two])
        XCTAssertEqual(burst?.labels, [SubjectLabel(identifier: "fox", confidence: 0.6)])
    }

    /// Prints which people and body-part words exist in Vision's taxonomy on the test machine (no assertion).
    func testPeopleWordsInTaxonomy() {
        guard let identifiers = try? VNClassifyImageRequest().supportedIdentifiers() else {
            print("PERSON-GUARD: classifier taxonomy unavailable here")
            return
        }
        let all = Set(identifiers.map { $0.lowercased() })
        print("PERSON-GUARD: body-part identifiers present: \(PersonGuard.bodyPartLabels.filter { all.contains($0) }.sorted().joined(separator: " "))")
        print("PERSON-GUARD: people words present: \(PersonGuard.peopleWords.filter { all.contains($0) }.sorted().joined(separator: " "))")
    }
}
