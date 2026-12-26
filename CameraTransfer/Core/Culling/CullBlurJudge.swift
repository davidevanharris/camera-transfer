import Foundation

// Deliberate blur: judging critical sharpness on the head / eye, and recognising motion blur that looks
// intentional (wings or limbs with a sharp head, panning, long exposures) instead of rejecting it.
// Pure; the region measurements come from `VisionFrameAnalyzer`. Every rule here is a heuristic with
// first-guess thresholds (see `CullBlurConfig`).

/// Where the "head" region came from.
enum CullHeadSource: String, Codable, Hashable, Sendable {
    /// A person's face (Vision face rectangle).
    case face
    /// Cat / dog head from Vision's animal body pose.
    case animalPose
    /// The dark-blob eye heuristic (birds and other animals): a guess.
    case eyeSpot
    /// No head found: the sharpest of 3×3 cells of the subject (a compact stand-in, not a head).
    case sharpestPatch

    /// A real detection (face or pose), not a guess.
    var isDetected: Bool { self == .face || self == .animalPose }
}

/// Region-wise focus of one frame (measured on the analysis image).
struct CullRegionSharpness: Codable, Hashable, Sendable {
    var headBox: NormRect
    var headSource: CullHeadSource
    /// Texture-normalised detail (`FocusMeasures.detail`) in the head region.
    var head: Double
    /// The same in the subject outside the head region (nil when the subject is all head).
    var rest: Double?
    /// Gradient anisotropy (0 = all directions, 1 = one direction: streaks).
    var headAnisotropy: Double
    var restAnisotropy: Double?
    var backgroundAnisotropy: Double?
}

enum CullBlurKind: String, Codable, Hashable, Sendable {
    case none
    /// Sharp head, blurred wings / tail / limbs.
    case partMotion
    /// Subject sharper than a background streaked in one direction.
    case panning
    /// Long exposure for the focal length.
    case longExposure
    /// The user said the blur is intentional.
    case markedByYou
    /// The head / eye region itself is soft (relative to the burst).
    case headSoft
}

/// The judgement for one frame.
struct CullBlurVerdict: Hashable, Sendable {
    var kind: CullBlurKind
    /// False: the pattern is only likely ("looks like").
    var certain: Bool
    var headSource: CullHeadSource?
    var exposureTime: Double?
    /// What the burst shows (nil: not classified). Decides the words: no head, eye or wing for plants,
    /// scenes or objects.
    var subjectKind: SubjectKind? = nil

    static let none = CullBlurVerdict(kind: .none, certain: true)

    func with(kind: SubjectKind?) -> CullBlurVerdict {
        var copy = self
        copy.subjectKind = kind
        return copy
    }

    /// Head, eye and wing words are allowed.
    private var anatomy: Bool { SubjectWords(kind: subjectKind).allowsAnatomy }

    /// Short label for badges; nil when there is nothing to say.
    var label: String? {
        switch kind {
        case .none: return nil
        case .partMotion: return certain ? "Motion blur, kept as intentional" : "Motion blur, probably intentional"
        case .panning: return certain ? "Panning shot" : "Possibly a panning shot"
        case .longExposure: return "Long exposure"
        case .markedByYou: return "Blur intentional (you)"
        case .headSoft: return headSource == .sharpestPatch || !anatomy ? "Sharpest area soft" : "Head soft"
        }
    }

    /// One plain sentence for the explanation; nil for `.none`.
    var sentence: String? {
        switch kind {
        case .none:
            return nil
        case .partMotion:
            if !anatomy {
                return "The sharpest area is crisp and the rest of the subject shows motion blur, which may be intentional."
            }
            if headSource == .sharpestPatch {
                return "No head was found; the sharpest part of the subject is sharp and the rest shows motion blur, which may be intentional."
            }
            let head = headSource == .face ? "The face is sharp" : "Head and eye are sharp"
            return certain ? "\(head); the rest of the subject (wings, tail or limbs) shows motion blur, which looks intentional."
                : "\(head) as far as the app can tell; the rest of the subject shows motion blur, which may be intentional."
        case .panning:
            return certain ? "Panning shot: the subject is sharper than the background, which is streaked in one direction."
                : "Looks like a panning shot: the background is streaked and the subject is sharper, so the blur may be intentional."
        case .longExposure:
            let time = exposureTime.map { " (\(CullBlurJudge.exposureText($0)))" } ?? ""
            return certain ? "Long exposure\(time): motion blur kept as intentional."
                : "Motion blur, kept as intentional: the exposure\(time) is long for the focal length."
        case .markedByYou:
            return "You marked the blur as intentional, so blur does not count against it."
        case .headSoft:
            return headSource == .sharpestPatch || !anatomy ? "Even the sharpest part of the subject is soft."
                : "The head / eye region is soft."
        }
    }
}

/// Thresholds (first guesses).
struct CullBlurConfig: Codable, Equatable, Sendable {
    /// Judge on the whole subject and penalise any motion blur (the old behaviour).
    var strictSharpness = false
    /// Sharp head + blurred wings / limbs counts as intentional (no motion penalty).
    var wingBlurIntentional = true
    /// A head this sharp relative to the burst's sharpest head counts as sharp.
    var headSharpRelative = 0.75
    /// Head regions of a burst count as the same head when each centre is within this many head sizes of
    /// the burst's median centre.
    var headAgreement = 1.0
    /// The rest of the subject at most this sharp relative to the head counts as blurred ...
    var restSoftRatio = 0.7
    /// ... or this much more streaked than the head.
    var restExtraAnisotropy = 0.15
    /// Background streaked in one direction (anisotropy) for panning; certain from `panStreakCertain`.
    var panStreak = 0.35
    var panStreakCertain = 0.5
    /// Subject at least this much sharper than the background for panning (certain from 2).
    var panSubjectRatio = 1.3
    /// Panning: the background at least this much more streaked (anisotropy) than the subject. Straight lines of a
    /// sharp building or tree trunks are directional too; a streaked background around a subject that is just as
    /// directional (itself blurred) is not a pan.
    var panExtraStreak = 0.1
    /// Exposure times from this are long whatever the lens (certain); shorter ones count as long when
    /// longer than `reciprocalFactor` / focal length (uncertain: the focal length is not 35 mm equivalent).
    var longExposure = 0.25
    var reciprocalFactor = 2.0
}

/// What the judge looks at for one frame.
struct CullBlurInputs: Sendable {
    var regions: CullRegionSharpness?
    var subjectSharpness: Double
    var subjectAtFrameScale: Double?
    var backgroundSharpness: Double?
    var exposureTime: Double?
    var focalLength: Double?
    /// The sharpest head in the burst (nil: unknown, the head is judged on its own).
    var burstBestHead: Double?
    var markedIntentional = false
    /// The subject is something that moves on its own: a person, an animal or a vehicle, classified with
    /// adequate confidence (see `CullBlurJudge.movingSubject`). True for hand-made inputs without a kind.
    var movingSubject = true
    /// A subject was found (not the centre stand-in). Panning needs one: with no subject there is nothing that
    /// could be "sharper than the background".
    var subjectFound = true
    /// Gradient anisotropy in the subject (`FrameAnalysis.motionAnisotropy`); nil: unknown.
    var subjectAnisotropy: Double? = nil
}

enum CullBlurJudge {
    /// The sharpness a frame is ranked by: the head / eye region when one was found (face, pose or a clear
    /// eye spot), else the whole subject (always the subject in strict mode). The sharpest-patch stand-in
    /// is only used to recognise blur, never to rank.
    static func rankingSharpness(_ analysis: FrameAnalysis, config: CullBlurConfig) -> Double {
        guard !config.strictSharpness, let regions = analysis.regions, regions.head > 0,
              regions.headSource != .sharpestPatch else { return analysis.subjectSharpness }
        return regions.head
    }

    /// Whether the frame has a head region it can be ranked by.
    static func hasRankingHead(_ analysis: FrameAnalysis, config: CullBlurConfig) -> Bool {
        guard !config.strictSharpness, let regions = analysis.regions else { return false }
        return regions.head > 0 && regions.headSource != .sharpestPatch
    }

    /// Ranking sharpness for every frame of a burst: the head region only when every frame has one and they
    /// are all in the same place (head and whole-subject measures are not mixed within a burst).
    static func rankingSharpness(_ analyses: [CullContentID: FrameAnalysis], config: CullBlurConfig) -> [CullContentID: Double] {
        let useHead = !analyses.isEmpty && analyses.values.allSatisfy { hasRankingHead($0, config: config) }
            && headsAgree(Array(analyses.values), config: config)
        return analyses.mapValues { useHead ? rankingSharpness($0, config: config) : $0.subjectSharpness }
    }

    /// Whether the frames' head regions are the same part of the burst's subject: every head box's centre
    /// within `headAgreement` head sizes of the burst's median centre. The eye-spot guess of a bird can land on
    /// the beak in one frame and a dark patch on the back in the next; comparing those is not comparing
    /// heads. True for one frame or none.
    static func headsAgree(_ analyses: [FrameAnalysis], config: CullBlurConfig) -> Bool {
        let boxes = analyses.compactMap { $0.regions?.headBox }
        guard boxes.count == analyses.count else { return false }
        guard boxes.count > 1 else { return true }
        let xs = boxes.map { $0.x + $0.width / 2 }, ys = boxes.map { $0.y + $0.height / 2 }
        guard let mx = BurstGrouper.median(xs), let my = BurstGrouper.median(ys),
              let side = BurstGrouper.median(boxes.map { max($0.width, $0.height) }) else { return false }
        let limit = config.headAgreement * max(side, 0.02)
        return zip(xs, ys).allSatisfy { ((($0 - mx) * ($0 - mx)) + (($1 - my) * ($1 - my))).squareRoot() <= limit }
    }

    static func classify(_ input: CullBlurInputs, config: CullBlurConfig) -> CullBlurVerdict {
        guard !config.strictSharpness else { return .none }
        if input.markedIntentional {
            return CullBlurVerdict(kind: .markedByYou, certain: true, headSource: input.regions?.headSource)
        }
        if let time = input.exposureTime, time > 0 {
            if time >= config.longExposure {
                return CullBlurVerdict(kind: .longExposure, certain: true, exposureTime: time)
            }
            if let focal = input.focalLength, focal > 0, time > config.reciprocalFactor / focal {
                return CullBlurVerdict(kind: .longExposure, certain: false, exposureTime: time)
            }
        }
        let regions = input.regions
        let headRelative: Double? = regions.map { r in
            guard let best = input.burstBestHead, best > 0 else { return 1 }
            return r.head / best
        }
        let headSharp = headRelative.map { $0 >= config.headSharpRelative } ?? true
        // Panning: a subject that moves (person, animal, vehicle) found in the frame, sharper than a background
        // that is streaked in one direction, and clearly more streaked than the subject itself.
        if input.subjectFound, input.movingSubject,
           let streak = regions?.backgroundAnisotropy, streak >= config.panStreak,
           input.subjectAnisotropy.map({ streak >= $0 + config.panExtraStreak }) ?? true,
           let subject = input.subjectAtFrameScale, let background = input.backgroundSharpness, background > 0,
           subject / background >= config.panSubjectRatio, headSharp {
            let certain = streak >= config.panStreakCertain && subject / background >= 2
            return CullBlurVerdict(kind: .panning, certain: certain, headSource: regions?.headSource)
        }
        guard let regions, regions.head > 0 else { return .none }
        if !headSharp {
            return CullBlurVerdict(kind: .headSoft, certain: regions.headSource.isDetected, headSource: regions.headSource)
        }
        // Moving wings or limbs need directional evidence (the rest of the subject streaked in one direction)
        // on a subject that moves. A sharp / soft mix alone is not motion: a "subject" that is really a
        // stretch of roots and water at different distances is sharp in one place and soft in another.
        let restStreaked = regions.restAnisotropy.map { $0 >= regions.headAnisotropy + config.restExtraAnisotropy } ?? false
        if restStreaked, input.movingSubject {
            return CullBlurVerdict(kind: .partMotion, certain: regions.headSource.isDetected, headSource: regions.headSource)
        }
        return .none
    }

    /// Whether the burst's subject moves on its own (people, animals, vehicles) as far as the evidence goes:
    /// confident enough to allow head / eye logic, or chosen by you. nil (not classified): true.
    static func movingSubject(_ evidence: SubjectKindEvidence?, config: SubjectKindConfig) -> Bool {
        guard let evidence else { return true }
        switch evidence.kind {
        case .person, .animal:
            return evidence.source == .you || evidence.confidence >= config.headLogicMinConfidence
        case .object:
            let vehicles: Set<String> = ["vehicle", "car", "bicycle", "motorcycle", "train", "aircraft", "airplane", "boat"]
            return evidence.confidence >= config.headLogicMinConfidence && evidence.labels.contains { label in
                label.identifier.lowercased().split(separator: "_").contains { vehicles.contains(SubjectKindClassifier.singular(String($0))) }
            }
        case .plant, .landscape, .architecture, .unknown:
            return false
        }
    }

    /// Whether the motion-blur penalty is waived for this verdict.
    static func waivesMotionPenalty(_ verdict: CullBlurVerdict, config: CullBlurConfig) -> Bool {
        guard !config.strictSharpness else { return false }
        switch verdict.kind {
        case .markedByYou, .longExposure, .panning: return true
        case .partMotion: return config.wingBlurIntentional
        case .none, .headSoft: return false
        }
    }

    /// Never suggest rejecting a frame only for blur when a deliberate-blur pattern is present.
    static func protectsFromSoftSuggestion(_ verdict: CullBlurVerdict, config: CullBlurConfig) -> Bool {
        guard !config.strictSharpness else { return false }
        switch verdict.kind {
        case .markedByYou, .longExposure, .panning: return true
        case .partMotion: return config.wingBlurIntentional
        case .none, .headSoft: return false
        }
    }

    /// "1/250 s", "0.5 s", "2 s".
    static func exposureText(_ time: Double) -> String {
        if time >= 1 { return time == time.rounded() ? "\(CullPercent.whole(time)) s" : String(format: "%.1f s", time) }
        if time >= 0.3 { return String(format: "%.1f s", time) }
        return "1/\(CullPercent.whole(1 / time)) s"
    }
}
