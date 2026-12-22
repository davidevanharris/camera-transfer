import Foundation

// What a photo shows, decided from real detections BEFORE any head / eye logic runs:
// 1. people: Vision face rectangles (a face of a useful size) or a clear human body;
// 2. cats and dogs: Vision's animal recogniser or animal body pose;
// 3. everything else: Vision's built-in image classifier (`VNClassifyImageRequest`), whose labels are
//    mapped to a small set of kinds below.
// Head, eye, face, neck and wing wording, the dark-blob eye heuristic and head-region sharpness are only
// used for people and for animals recognised with adequate confidence. Pure and unit-tested; the Vision
// calls live in `VisionFrameAnalyzer`.

/// The kind of photo, as far as the app can tell.
enum SubjectKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case person
    /// Any animal: mammals, birds, insects, reptiles, fish.
    case animal
    /// Plants and flowers, including macro.
    case plant
    /// Landscape and other nature scenes without a single subject.
    case landscape
    /// Buildings, streets, interiors.
    case architecture
    /// Food, vehicles and other things.
    case object
    /// Not enough evidence for any of the above.
    case unknown

    var id: String { rawValue }

    /// "Looks like: plant / macro".
    var label: String {
        switch self {
        case .person: return "person"
        case .animal: return "animal"
        case .plant: return "plant / macro"
        case .landscape: return "landscape / nature"
        case .architecture: return "architecture / city"
        case .object: return "object"
        case .unknown: return "not sure"
        }
    }

    /// Menu title for "Treat as: …".
    var menuTitle: String {
        switch self {
        case .person: return "Person"
        case .animal: return "Animal (bird, pet, wildlife)"
        case .plant: return "Plant, flower or macro"
        case .landscape: return "Landscape or nature"
        case .architecture: return "Architecture or city"
        case .object: return "Object"
        case .unknown: return "Something else"
        }
    }

    /// Scenes are judged across the whole frame, not on one subject.
    var isScene: Bool { self == .landscape || self == .architecture }
}

/// Where the decision came from.
enum SubjectKindSource: String, Codable, Hashable, Sendable {
    case face
    case body
    case animalDetector
    case classifier
    /// Vision's image classifier on the chosen subject region (a small bird in a large scene).
    case region
    /// Nothing ran or nothing was found.
    case none
    /// You chose "Treat as" for the group.
    case you

    var label: String {
        switch self {
        case .face: return "a face (Vision)"
        case .body: return "a person's body (Vision)"
        case .animalDetector: return "cat / dog detector (Vision)"
        case .classifier: return "image classifier (Vision)"
        case .region: return "image classifier on the subject's region (Vision)"
        case .none: return "no detection"
        case .you: return "your choice"
        }
    }
}

/// One classifier label and its confidence (0...1).
struct SubjectLabel: Codable, Hashable, Sendable {
    var identifier: String
    var confidence: Double
}

/// The per-frame decision, cached with the analysis.
struct SubjectKindEvidence: Codable, Hashable, Sendable {
    var kind: SubjectKind
    /// 0...1.
    var confidence: Double
    var source: SubjectKindSource
    /// Plants: "flower" when flower labels lead, else "plant". Animals found by region: "bird" or "animal".
    var noun: String?
    /// The strongest classifier labels (for Details).
    var labels: [SubjectLabel] = []
}

/// Thresholds (first guesses; see `SubjectKindClassifier`).
struct SubjectKindConfig: Codable, Equatable, Sendable {
    /// A face at least this big (fraction of the frame) makes it a photo of people.
    var personMinFaceArea = 0.0015
    /// A body (no face, e.g. from behind) at least this big and this confident.
    var bodyMinArea = 0.03
    var bodyMinConfidence = 0.6
    /// Cat / dog recogniser or pose confidence.
    var animalDetectorMinConfidence = 0.5
    /// Below this the classifier's best kind is "not sure".
    var classifierMinConfidence = 0.3
    /// The best kind must lead the second by this much, or the result is "not sure" ...
    var classifierMinMargin = 0.05
    /// ... except that animals win whenever the classifier is this confident about an animal (a bird in
    /// a tree is still a bird).
    var animalPriorityConfidence = 0.5
    /// Head / eye logic (blob eye, head region) for animals only from this confidence.
    var headLogicMinConfidence = 0.5

    // MARK: Ranking weights per kind (small, named, tunable)

    /// Plant / macro: the frame with the cleanest background blur (highest subject / background ratio).
    var separationBonus = 0.04
    /// Plant / macro: the sharpest area is somewhere else than in most frames of the burst (focus missed).
    var focusShiftPenalty = 0.06
    /// Landscape / architecture: horizon or verticals tilted beyond `tiltTolerance` degrees.
    var tiltTolerance = 0.7
    var tiltPenaltyPerDegree = 0.03
    var maxTiltPenalty = 0.15
    /// Architecture: converging verticals (keystoning) beyond this many degrees.
    var convergenceTolerance = 1.5
    var convergencePenaltyPerDegree = 0.02
    var maxConvergencePenalty = 0.12
    /// Landscape: clipped sky (share of the top third clipped white) beyond this.
    var skyClipTolerance = 0.01
    var skyClipPenalty = 0.12
    /// Landscape: the frame with the most contrast (least haze) in the burst.
    var contrastBonus = 0.02
    /// Landscape sharpness = whole-frame detail × (1 − w + w × min(1, corners / centre)).
    var cornerWeight = 0.5
}

/// What the analyser found that bears on the kind.
struct SubjectKindInputs: Sendable {
    /// Face areas as fractions of the frame.
    var faceAreas: [Double] = []
    /// People's bodies: area fraction and confidence.
    var bodies: [(area: Double, confidence: Double)] = []
    /// Best cat / dog confidence (recogniser or pose); nil when none.
    var animalDetector: Double?
    /// Classifier labels (any order).
    var labels: [SubjectLabel] = []
    /// Whether the classifier ran at all (false: unavailable, e.g. in the Simulator).
    var classifierRan = true
    /// The chosen subject region was classified as a creature (see `SubjectChooser`); nil otherwise.
    var regionCreature: SubjectCreature?
}

enum SubjectKindClassifier {
    /// Classifier label words per kind, with a weight (1 = this label means the kind). Vision's
    /// identifiers are lowercase words joined with "_" ("sunset_sunrise", "hot_air_balloon"); a label
    /// counts for a kind when one of its words is listed. `testKnownLabels` (CI log) prints which of
    /// these words occur in Vision's actual taxonomy on the test machine.
    static let words: [SubjectKind: [String: Double]] = [
        .animal: ["animal": 1, "mammal": 1, "bird": 1, "insect": 1, "butterfly": 1, "moth": 1, "bee": 1,
                  "dragonfly": 1, "ladybug": 1, "beetle": 1, "spider": 1, "arachnid": 1, "reptile": 1, "lizard": 1,
                  "snake": 1, "turtle": 1, "tortoise": 1, "amphibian": 1, "frog": 1, "toad": 1, "fish": 1,
                  "cat": 1, "dog": 1, "horse": 1, "cattle": 1, "cow": 1, "sheep": 1, "goat": 1, "deer": 1,
                  "bear": 1, "squirrel": 1, "rabbit": 1, "fox": 1, "wolf": 1, "monkey": 1, "primate": 1,
                  "duck": 1, "goose": 1, "swan": 1, "owl": 1, "eagle": 1, "hawk": 1, "raptor": 1, "heron": 1,
                  "parrot": 1, "penguin": 1, "gull": 1, "seagull": 1, "hummingbird": 1, "songbird": 1,
                  "pigeon": 1, "crow": 1, "seal": 1, "whale": 1, "dolphin": 1, "elephant": 1, "giraffe": 1,
                  "zebra": 1, "lion": 1, "tiger": 1, "pet": 0.8, "wildlife": 1, "crustacean": 1, "crab": 1],
        .plant: ["plant": 1, "flower": 1, "blossom": 1, "petal": 1, "bloom": 1, "rose": 1, "tulip": 1,
                 "daisy": 1, "sunflower": 1, "orchid": 1, "lily": 1, "lavender": 1, "dandelion": 1, "poppy": 1,
                 "wildflower": 1, "cactus": 1, "succulent": 1, "fern": 1, "moss": 1, "mushroom": 1,
                 "fungus": 1, "leaf": 1, "foliage": 0.8, "houseplant": 1, "bonsai": 1, "herb": 0.8,
                 "bouquet": 1, "tree": 0.6, "macro": 1, "berry": 0.8],
        .landscape: ["landscape": 1, "mountain": 1, "hill": 1, "sky": 0.7, "cloud": 0.7, "cloudy": 0.7,
                     "sunset": 1, "sunrise": 1, "beach": 1, "shore": 1, "coast": 1, "ocean": 1, "sea": 1,
                     "lake": 1, "river": 1, "waterfall": 1, "forest": 1, "desert": 1, "canyon": 1, "valley": 1,
                     "field": 0.8, "meadow": 1, "snow": 0.8, "glacier": 1, "volcano": 1, "horizon": 1,
                     "aurora": 1, "rainbow": 1, "island": 1, "cliff": 1, "seascape": 1, "waterscape": 1,
                     "outdoor": 0.5, "nature": 0.6, "grassland": 1, "wetland": 1, "jungle": 1, "rock": 0.6],
        .architecture: ["structure": 0.8, "building": 1, "architecture": 1, "skyscraper": 1, "tower": 1,
                        "bridge": 1, "church": 1, "cathedral": 1, "temple": 1, "mosque": 1, "castle": 1,
                        "palace": 1, "house": 0.8, "city": 1, "cityscape": 1, "street": 0.8, "monument": 1,
                        "arch": 1, "facade": 1, "ruins": 1, "dome": 1, "interior": 0.8, "room": 0.6,
                        "staircase": 1, "lighthouse": 1, "skyline": 1, "museum": 1],
        .person: ["people": 1, "person": 1, "adult": 1, "child": 1, "baby": 1, "portrait": 1, "crowd": 1,
                  "selfie": 1, "teen": 1, "toddler": 1],
        .object: ["food": 1, "vehicle": 1, "car": 1, "bicycle": 1, "motorcycle": 1, "train": 0.8,
                  "aircraft": 1, "airplane": 1, "boat": 0.6, "toy": 1, "furniture": 1, "document": 1,
                  "text": 0.8, "screenshot": 1, "drink": 1, "dessert": 1, "tool": 1, "computer": 1,
                  "phone": 1, "clothing": 0.8, "shoe": 1]
    ]

    /// Each kind's score: the highest (confidence × word weight) over the labels that name it.
    static func scores(_ labels: [SubjectLabel]) -> [SubjectKind: Double] {
        var result: [SubjectKind: Double] = [:]
        for label in labels {
            let parts = label.identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" }).map(String.init)
            for (kind, table) in words {
                let weight = parts.compactMap { table[$0] ?? table[singular($0)] }.max() ?? 0
                guard weight > 0 else { continue }
                result[kind] = max(result[kind] ?? 0, label.confidence * weight)
            }
        }
        return result
    }

    /// "flowers" → "flower", "leaves" → "leaf" (only what the tables need).
    static func singular(_ word: String) -> String {
        if word == "leaves" { return "leaf" }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("s") && !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    static func decide(_ input: SubjectKindInputs, config: SubjectKindConfig = SubjectKindConfig()) -> SubjectKindEvidence {
        let top = Array(input.labels.sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.identifier < $1.identifier }.prefix(5))
        if let face = input.faceAreas.max(), face >= config.personMinFaceArea {
            return SubjectKindEvidence(kind: .person, confidence: 0.9, source: .face, labels: top)
        }
        if let body = input.bodies.filter({ $0.area >= config.bodyMinArea && $0.confidence >= config.bodyMinConfidence })
            .max(by: { $0.confidence < $1.confidence }) {
            return SubjectKindEvidence(kind: .person, confidence: min(0.9, body.confidence), source: .body, labels: top)
        }
        if let animal = input.animalDetector, animal >= config.animalDetectorMinConfidence {
            return SubjectKindEvidence(kind: .animal, confidence: min(1, animal), source: .animalDetector, labels: top)
        }
        // The subject region itself was classified as a creature: it is the subject, however small, and the
        // whole frame's labels (dominated by the scene around it) do not override that.
        if let creature = input.regionCreature, creature.kind == .animal || creature.kind == .person {
            return SubjectKindEvidence(kind: creature.kind, confidence: min(1, creature.confidence), source: .region,
                                       noun: creature.kind == .animal ? creature.noun : nil, labels: top)
        }
        guard input.classifierRan, !input.labels.isEmpty else {
            return SubjectKindEvidence(kind: .unknown, confidence: 0, source: .none, labels: top)
        }
        let byKind = scores(input.labels)
        let ranked = byKind.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
        guard let best = ranked.first, best.value >= config.classifierMinConfidence else {
            return SubjectKindEvidence(kind: .unknown, confidence: ranked.first?.value ?? 0, source: .classifier, labels: top)
        }
        var kind = best.key
        var confidence = best.value
        if let animal = byKind[.animal], animal >= config.animalPriorityConfidence, kind != .animal, kind != .person {
            kind = .animal
            confidence = animal
        } else if ranked.count > 1, best.value - ranked[1].value < config.classifierMinMargin {
            // Two kinds equally likely: an animal or a plant still has a subject; otherwise not sure.
            let pair = Set([best.key, ranked[1].key])
            if pair == [.landscape, .plant] {
                kind = .plant  // a close plant with sky behind, or a meadow: judge it as a subject
            } else {
                return SubjectKindEvidence(kind: .unknown, confidence: best.value, source: .classifier, labels: top)
            }
        }
        var evidence = SubjectKindEvidence(kind: kind, confidence: confidence, source: .classifier, labels: top)
        if kind == .plant { evidence.noun = plantNoun(input.labels) }
        return evidence
    }

    /// "flower" when a flower label is about as strong as any plant label, else "plant".
    static func plantNoun(_ labels: [SubjectLabel]) -> String {
        let flowerWords: Set<String> = ["flower", "blossom", "petal", "bloom", "rose", "tulip", "daisy", "sunflower",
                                        "orchid", "lily", "lavender", "dandelion", "poppy", "wildflower", "bouquet"]
        let flower = labels.filter { label in
            label.identifier.lowercased().split(separator: "_").contains { flowerWords.contains(singular(String($0))) }
        }.map(\.confidence).max() ?? 0
        let plant = scores(labels)[.plant] ?? 0
        return flower > 0 && flower >= plant - 0.1 ? "flower" : "plant"
    }

    /// The kind of a burst: the kind with the most summed confidence over its frames (ties: the earlier
    /// kind in `SubjectKind.allCases`), with the mean confidence of the frames that agree. Frames without
    /// evidence are left out; nil when no frame has any (hand-made test analyses).
    static func burstKind(_ evidence: [SubjectKindEvidence]) -> SubjectKindEvidence? {
        guard !evidence.isEmpty else { return nil }
        var sums: [SubjectKind: Double] = [:]
        var counts: [SubjectKind: Int] = [:]
        for item in evidence {
            sums[item.kind, default: 0] += max(0.01, item.confidence)
            counts[item.kind, default: 0] += 1
        }
        let order = SubjectKind.allCases
        guard let best = sums.max(by: { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value
                : (order.firstIndex(of: lhs.key) ?? 0) > (order.firstIndex(of: rhs.key) ?? 0)
        })?.key else { return nil }
        let agreeing = evidence.filter { $0.kind == best }
        var result = SubjectKindEvidence(kind: best,
                                         confidence: agreeing.map(\.confidence).reduce(0, +) / Double(max(1, counts[best] ?? 1)),
                                         source: agreeing.first?.source ?? .none)
        result.labels = mergedLabels(agreeing.flatMap(\.labels))
        let nouns = agreeing.compactMap(\.noun)
        if !nouns.isEmpty {
            if best == .plant {
                result.noun = nouns.filter { $0 == "flower" }.count * 2 >= nouns.count ? "flower" : "plant"
            } else if best == .animal {
                // "bird" only when most frames that name the animal call it a bird.
                result.noun = nouns.filter { $0 == "bird" }.count * 2 > nouns.count ? "bird" : "animal"
            }
        }
        return result
    }

    /// The strongest confidence per label over several frames, best five (a burst keeps its labels so lists can
    /// name the kind).
    static func mergedLabels(_ labels: [SubjectLabel]) -> [SubjectLabel] {
        var best: [String: Double] = [:]
        for label in labels { best[label.identifier] = max(best[label.identifier] ?? 0, label.confidence) }
        return best.map { SubjectLabel(identifier: $0.key, confidence: $0.value) }
            .sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.identifier < $1.identifier }
            .prefix(5).map { $0 }
    }

    /// Whether head / eye logic may run for this kind.
    static func allowsAnimalHead(_ evidence: SubjectKindEvidence?, config: SubjectKindConfig) -> Bool {
        guard let evidence else { return true }  // no evidence at all: hand-made analyses (tests)
        if evidence.source == .you { return evidence.kind == .animal }
        return evidence.kind == .animal && evidence.confidence >= config.headLogicMinConfidence
    }

    static func allowsFace(_ evidence: SubjectKindEvidence?) -> Bool {
        guard let evidence else { return true }
        return evidence.kind == .person || evidence.kind == .animal
    }
}

extension FrameAnalysis {
    /// This analysis with the head / eye evidence the kind does not support removed: the dark-blob and
    /// pose eyes and their head regions only for animals, face eyes only for people (and animals). The
    /// head region is then replaced by the sharpest-area region. `kind` nil: unchanged.
    func gated(for kind: SubjectKindEvidence?, config: SubjectKindConfig) -> FrameAnalysis {
        guard let kind else { return self }
        var copy = self
        let animalHead = SubjectKindClassifier.allowsAnimalHead(kind, config: config)
        let face = SubjectKindClassifier.allowsFace(kind)
        if let eye = copy.eye {
            let keep = eye.source == .face ? face : animalHead
            if !keep { copy.eye = nil }
        }
        if let regions = copy.regions {
            let keep: Bool
            switch regions.headSource {
            case .face: keep = face
            case .animalPose, .eyeSpot: keep = animalHead
            case .sharpestPatch: keep = true
            }
            if !keep { copy.regions = copy.areaRegions }
        }
        return copy
    }
}

/// Words for a kind, so reasons never name a body part the subject does not have.
struct SubjectWords: Hashable, Sendable {
    let kind: SubjectKind?
    let noun: String?

    init(_ evidence: SubjectKindEvidence?) {
        kind = evidence?.kind
        noun = evidence?.noun
    }

    init(kind: SubjectKind?, noun: String? = nil) {
        self.kind = kind
        self.noun = noun
    }

    /// "the flower", "the plant", "the bird" (an animal named by its region), "the subject".
    var subject: String {
        if kind == .plant { return "the " + (noun ?? "plant") }
        if kind == .animal, let noun { return "the " + noun }
        return "the subject"
    }

    /// Where sharpness was judged: "on the flower", "across the frame", "on the subject".
    var place: String {
        if let kind, kind.isScene { return "across the frame" }
        return "on " + subject
    }

    /// Head, eye, face, neck and wing words are allowed (people and animals; unclassified test data).
    var allowsAnatomy: Bool { kind == nil || kind == .person || kind == .animal }

    /// Words that must never appear for this kind (tests).
    static let anatomyWords = ["head", "neck", "eye", "wing", "face", "limb", "tail"]
}
