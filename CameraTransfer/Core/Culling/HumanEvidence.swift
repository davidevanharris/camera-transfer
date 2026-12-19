import Foundation

// People are not animals. Apple Vision's cat / dog detector and the image classifier can answer "animal" for a
// bare hand, foot or leg, and the species model scores a human limb as class Mammalia. This file decides, from
// what is already measured on the device (faces, human rectangles, the classifier's labels) plus two cheap
// extra requests (hand pose, body pose), whether the subject of a photo is a person or part of one, so the
// photo is left out of animal lists and the species pass never runs on it. Detection only: nobody is
// identified. Pure and unit-tested; the Vision calls are in `HumanProbe`.

/// The box around the confident joints of one hand or body pose, and how many joints there were.
struct HumanPoseBox: Codable, Hashable, Sendable {
    var box: NormRect
    var joints: Int
}

/// Hand and body poses found in a frame. Optional on `FrameAnalysis` (nil in photos analysed before it existed),
/// so `FrameAnalysis.currentVersion` does not change and old saved results still decode.
struct HumanEvidence: Codable, Hashable, Sendable {
    var hands: [HumanPoseBox] = []
    var bodies: [HumanPoseBox] = []
}

enum PersonGuard {
    struct Config: Sendable {
        /// A human rectangle must be at least this confident.
        var bodyMinConfidence = 0.5
        /// The subject box and a human rectangle overlap this much (intersection over union) = the subject is that person.
        var bodyMinIoU = 0.6
        /// With no cat / dog detection, a subject inside a human rectangle by this share is part of the person.
        var bodyContainsSubject = 0.8
        /// A face centred in the subject box, at least this share of it (more when a cat / dog was detected).
        var faceMinShare = 0.05
        var faceMinShareWithAnimal = 0.15
        /// A hand or body pose inside the subject box: at least this many joints, this share of the subject, this much inside it.
        var poseMinJoints = 3
        var poseMinShare = 0.15
        var poseMinInside = 0.6
        /// A people or body-part label at least this confident, and stronger than any animal label.
        var labelMin = 0.4
        /// A cat / dog detection this confident is not overruled by a pose or a label (a person holding a pet).
        var strongAnimal = 0.85
    }

    /// Why a subject was judged to be a person. Words for logs and tests only; nothing is shown about people's bodies.
    enum Reason: String, Sendable { case kind, face, body, limb, label }

    /// Whole identifiers that name a body part (matched whole, so "body_of_water" or "hand_tool" never match).
    /// Not verified against Vision's taxonomy (`testPeopleWordsInTaxonomy` logs which exist on a test machine).
    static let bodyPartLabels: Set<String> = ["hand", "hands", "finger", "fingers", "foot", "feet", "toe", "toes",
                                              "leg", "legs", "arm", "arms", "skin", "human", "human_body"]

    /// Words the existing classifier table already treats as people ("people", "person", "adult", "child", ...).
    static var peopleWords: Set<String> { Set((SubjectKindClassifier.words[.person] ?? [:]).keys) }

    /// The strongest people or body-part label confidence.
    static func personLabelScore(_ labels: [SubjectLabel]) -> Double {
        var best = 0.0
        for label in labels {
            let id = label.identifier.lowercased()
            if bodyPartLabels.contains(id) { best = max(best, label.confidence); continue }
            let tokens = id.split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" }).map { SubjectKindClassifier.singular(String($0)) }
            if tokens.contains(where: { peopleWords.contains($0) }) { best = max(best, label.confidence) }
        }
        return best
    }

    /// Words that name "an animal" without saying which: not enough evidence on their own.
    static let genericAnimalWords: Set<String> = ["animal", "mammal", "wildlife", "pet", "creature", "organism"]

    /// The strongest label that names a specific animal (a kind or a species word, not a generic one).
    static func specificAnimalLabelScore(_ labels: [SubjectLabel]) -> Double {
        let animalWords = (SubjectKindClassifier.words[.animal] ?? [:]).keys.filter { !genericAnimalWords.contains($0) }
        var best = 0.0
        for label in labels {
            let tokens = label.identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" })
                .map { SubjectKindClassifier.singular(String($0)) }
            if tokens.contains(where: { animalWords.contains($0) }) { best = max(best, label.confidence) }
        }
        return best
    }

    static func intersection(_ a: NormRect, _ b: NormRect) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        return w > 0 && h > 0 ? w * h : 0
    }

    static func iou(_ a: NormRect, _ b: NormRect) -> Double {
        let inter = intersection(a, b)
        let union = a.area + b.area - inter
        return union > 0 ? inter / union : 0
    }

    /// Cat / dog detection confidence of this frame (nil when the kind did not come from the detector).
    static func animalDetection(_ analysis: FrameAnalysis) -> Double? {
        guard let kind = analysis.kind, kind.kind == .animal, kind.source == .animalDetector else { return nil }
        return kind.confidence
    }

    /// Whether this frame's subject is a person or part of one. Only frames judged "animal" are asked: a
    /// plant held in a hand stays a plant. nil: not a person (or nothing to say).
    static func verdict(_ analysis: FrameAnalysis, config: Config = Config()) -> Reason? {
        guard let kind = analysis.kind else { return nil }
        if kind.kind == .person { return .kind }
        guard kind.kind == .animal, kind.source != .you else { return nil }
        let subject = analysis.subjectBox
        guard subject.area > 0 else { return nil }
        let detection = animalDetection(analysis)
        let strong = (detection ?? 0) >= config.strongAnimal

        // A face in the subject.
        let faceShare = detection == nil ? config.faceMinShare : config.faceMinShareWithAnimal
        for face in analysis.faces ?? [] {
            let inside = face.box.midX >= subject.x && face.box.midX <= subject.x + subject.width
                && face.box.midY >= subject.y && face.box.midY <= subject.y + subject.height
            if inside, face.box.area / subject.area >= faceShare { return .face }
        }
        // A human rectangle that is the subject, or (no cat / dog) that holds it.
        for body in analysis.humanBodies ?? [] where body.confidence >= config.bodyMinConfidence {
            if iou(subject, body.box) >= config.bodyMinIoU { return .body }
            if detection == nil, intersection(subject, body.box) / subject.area >= config.bodyContainsSubject { return .body }
        }
        // A bare limb: a hand or body pose that fills the subject box.
        if !strong, let human = analysis.human {
            for pose in human.hands + human.bodies where pose.joints >= config.poseMinJoints && pose.box.area > 0 {
                let inside = intersection(subject, pose.box) / pose.box.area
                if inside >= config.poseMinInside, pose.box.area / subject.area >= config.poseMinShare { return .limb }
            }
        }
        // The classifier says people or a body part, and says it more strongly than any animal.
        if !strong {
            let person = personLabelScore(kind.labels)
            if person >= config.labelMin, person > specificAnimalLabelScore(kind.labels) { return .label }
        }
        return nil
    }

    static func isLikelyPerson(_ analysis: FrameAnalysis, config: Config = Config()) -> Bool {
        verdict(analysis, config: config) != nil
    }
}

/// What gets into the animal lists (Wildlife Log, the wildlife filter) and the species pass.
enum AnimalGate {
    /// Species results must name at least an order to count as evidence on their own.
    static let minimumSpeciesRank = SpeciesRank.order

    /// Whether a burst of frames (animal kind) counts as an animal: not a person, and with real evidence:
    /// a cat / dog detection, a classifier label that names a specific animal, a species result finer than the
    /// class, or the person's own "Treat as animal". `species` is the burst's best stored species result.
    static func isAnimal(frames: [FrameAnalysis], species: SpeciesEvidence?, config: PersonGuard.Config = PersonGuard.Config()) -> Bool {
        let animalFrames = frames.filter { $0.kind?.kind == .animal }
        guard !animalFrames.isEmpty else { return false }
        if animalFrames.contains(where: { $0.kind?.source == .you }) { return true }
        let persons = animalFrames.filter { PersonGuard.isLikelyPerson($0, config: config) }.count
        if persons * 2 >= animalFrames.count { return false }
        let kept = animalFrames.filter { !PersonGuard.isLikelyPerson($0, config: config) }
        if kept.contains(where: { PersonGuard.animalDetection($0) != nil }) { return true }
        if kept.contains(where: { PersonGuard.specificAnimalLabelScore($0.kind?.labels ?? []) >= 0.4 }) { return true }
        if let rank = species?.rank, rank >= minimumSpeciesRank { return true }
        return false
    }

    /// Whether the species pass may run on a burst of this kind.
    static func allowsSpeciesPass(kind: SubjectKind?, frames: [FrameAnalysis]) -> Bool {
        guard kind == .animal else { return true }
        let animalFrames = frames.filter { $0.kind?.kind == .animal }
        guard !animalFrames.isEmpty else { return true }
        return animalFrames.filter { PersonGuard.isLikelyPerson($0) }.count * 2 < animalFrames.count
    }

    /// The species words of a burst, or nil: nothing for a person, and a bare class-level answer ("a member of
    /// the class Mammalia") is not shown when no cat / dog was detected, because it is too weak to mean anything.
    static func speciesText(_ evidence: SpeciesEvidence?, kind: SubjectKind?, frames: [FrameAnalysis]) -> String? {
        guard let evidence, let text = evidence.text else { return nil }
        guard kind == .animal else { return text }
        if !allowsSpeciesPass(kind: kind, frames: frames) { return nil }
        let detected = frames.contains { PersonGuard.animalDetection($0) != nil }
        if let rank = evidence.rank, rank <= .taxClass, !detected { return nil }
        return text
    }
}
