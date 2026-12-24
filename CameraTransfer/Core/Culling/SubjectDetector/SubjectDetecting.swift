import Foundation
import CoreGraphics
import Vision

// Subject detector switch (docs/DETECTOR-SWITCH.md). Cull and Best Photos find the subject with Apple Vision
// ("Built-in"). Two on-device detectors are being trained, "In-house" (trained from scratch) and "Pretrained
// start" (an openly licensed detector fine-tuned on the same data); neither model file is in the repo. This file
// holds the common shape of a detector's answer and the choice the person makes in Cull Options.

/// Which detector finds animals and people.
enum SubjectDetectorChoice: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case builtIn
    case inHouse
    case pretrainedStart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .builtIn: return "Built-in"
        case .inHouse: return "In-house"
        case .pretrainedStart: return "Pretrained start"
        }
    }

    /// One line under the choice in Cull Options.
    var summary: String {
        switch self {
        case .builtIn: return "Apple's on-device subject finding."
        case .inHouse: return "Our own animal and person detector."
        case .pretrainedStart: return "An open detector retrained on the same photos."
        }
    }
}

/// One thing a detector found.
struct SubjectDetection: Hashable, Sendable {
    /// Normalised to the whole image, origin top-left (as `FrameAnalysis.subjectBox`).
    var box: NormRect
    /// `.animal` or `.person` (detectors answer nothing else).
    var kind: SubjectKind
    /// 0...1, higher is surer.
    var score: Double
    var source: SubjectDetectorChoice
    /// The model's own class name ("bird", "person"), for Details and the log; nil when it has none.
    var label: String?
}

/// Finds animals and people in one decoded image. Blocking; never call it on the main thread.
protocol SubjectDetecting: Sendable {
    var choice: SubjectDetectorChoice { get }
    func detect(_ image: CGImage) throws -> [SubjectDetection]
}

/// Apple Vision's animal recogniser (cats and dogs) and human rectangles, as `SubjectDetection`s. The analyser's
/// own Built-in path is unchanged and does not go through this type (it uses the same Vision requests together
/// with the foreground mask, pose and saliency); this is the Built-in answer for the abstraction itself (tests,
/// comparisons, and any caller that only wants boxes).
struct BuiltInSubjectDetector: SubjectDetecting {
    var choice: SubjectDetectorChoice { .builtIn }

    func detect(_ image: CGImage) throws -> [SubjectDetection] {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        let animals = VNRecognizeAnimalsRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        var found: [SubjectDetection] = []
        if (try? handler.performBackgroundSafe([animals])) != nil, let results = animals.results {
            for observation in results {
                found.append(SubjectDetection(box: Self.normRect(observation.boundingBox), kind: .animal,
                                              score: Double(observation.confidence), source: .builtIn,
                                              label: observation.labels.first?.identifier.lowercased()))
            }
        }
        if (try? handler.performBackgroundSafe([humans])) != nil, let results = humans.results {
            for observation in results.prefix(12) {
                found.append(SubjectDetection(box: Self.normRect(observation.boundingBox), kind: .person,
                                              score: Double(observation.confidence), source: .builtIn, label: "person"))
            }
        }
        return found
    }

    /// Vision's normalised rectangle (origin bottom-left) as a `NormRect` (origin top-left).
    static func normRect(_ b: CGRect) -> NormRect {
        NormRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height))
    }
}

/// The subject for the analyser from a model's detections: the surest one (ties: the larger), as a subject
/// candidate whose creature is already known, or nil when the model found nothing usable (the analyser then
/// chooses as before). Pure.
enum DetectorSubject {
    /// Detections smaller than this fraction of the frame are ignored (the analyser's own minimum).
    static let minimumArea = SubjectFocusConfig.standard.minCandidateArea

    static func choose(_ detections: [SubjectDetection]) -> SubjectCandidate? {
        let usable = detections.filter { $0.box.area >= minimumArea && ($0.kind == .animal || $0.kind == .person) }
        guard let best = usable.max(by: { lhs, rhs in
            lhs.score != rhs.score ? lhs.score < rhs.score : lhs.box.area < rhs.box.area
        }) else { return nil }
        let noun = best.kind == .person ? "person" : (best.label == "bird" ? "bird" : "animal")
        return SubjectCandidate(box: best.box, area: best.box.area, source: .detector,
                                creature: SubjectCreature(kind: best.kind, confidence: best.score, noun: noun))
    }
}
