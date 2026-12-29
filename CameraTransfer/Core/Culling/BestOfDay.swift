import Foundation

// "Best of the day": the day's best pictures in ranked order, to help favourite them. Not culling:
// nothing is rejected, and dismissing a suggestion only takes it off the list.
//
// Pipeline (pure, unit-tested):
// 1. candidates: one representative per group (the burst / similar-shots winner of the existing ranking,
//    plus any frame of the group you already hearted or rated 5 stars) and every single photo; screenshots,
//    rejected frames, images Vision flags as "utility", unusable frames and frames not analysed are left out;
// 2. assessors turn each candidate into named signals (higher = better). The built-in one reads the cached
//    on-device analysis; more can be plugged in (`PhotoAssessor`);
// 3. each signal is normalised across the day by rank (0 = the day's lowest, 1 = its highest), photos of
//    people among photos of people and the rest among the rest (BestPeopleQuality.swift), then a few
//    named weights (Tuning) combine them into one score; hearted / 5-star photos rank first;
// 4. selection (`BestSelector`, BestOfDaySelection.swift): one pick per burst / similar-shots group, a
//    people / not-people quota, a cap and a penalty for look-alikes across groups (feature-print
//    distance), and gentle spreading over the day and across cameras; videos compete in the same list;
// 5. each suggestion gets a one or two sentence reason built from the measured signals only.
// All weights and thresholds are first guesses (heuristics), not learned from data.

/// A named signal an assessor measures. Higher is better. Built-in names below; plugged-in assessors
/// may add their own (they get the "other signals" weight unless Tuning names them).
struct BestSignal: RawRepresentable, Hashable, Sendable, Comparable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Vision image aesthetics overall score (iOS 18+).
    static let aesthetics = BestSignal(rawValue: "aesthetics")
    /// Critical sharpness: the head / eye region when one was measured, else the subject.
    static let sharpness = BestSignal(rawValue: "sharpness")
    /// Eyes open (people: share of faces with eyes open; animals: the burst-level eye decision).
    static let eyesOpen = BestSignal(rawValue: "eyesOpen")
    /// People smiling with eyes open (share of faces).
    static let smiles = BestSignal(rawValue: "smiles")
    /// Vision face capture quality (mean over faces).
    static let faceQuality = BestSignal(rawValue: "faceQuality")
    /// A subject was found and is not cut off by the frame edge.
    static let subject = BestSignal(rawValue: "subject")
    /// Share of the frame not clipped to black or white.
    static let exposure = BestSignal(rawValue: "exposure")
    /// People: share of faces that are whole in the frame (not cut off by an edge).
    static let framing = BestSignal(rawValue: "framing")
    /// Videos: how steady the best stretch is (1 = no shake).
    static let steadiness = BestSignal(rawValue: "steadiness")
    /// Videos: sound level changes in the best stretch (voices, laughter); no speech recognition.
    static let liveliness = BestSignal(rawValue: "liveliness")
    /// Landscape / architecture: how level the horizon or verticals are (−|tilt| in degrees).
    static let level = BestSignal(rawValue: "level")
    /// Learned aesthetic score of a bundled open model (see PhotoAssessors.swift); not for people.
    static let learnedAesthetic = BestSignal(rawValue: "learnedAesthetic")
    /// Learned technical quality (blur, noise, exposure as perceived) of a bundled open model.
    static let learnedTechnical = BestSignal(rawValue: "learnedTechnical")
    /// People: how much the important faces face the camera (Vision head pose and pupils; `LookingAtCamera`).
    static let facing = BestSignal(rawValue: "facing")
    /// Two or more people: everyone (or the largest share) smiling, eyes open and looking at the camera
    /// (GroupPeople.swift). Only photos with at least two counted people have it.
    static let group = BestSignal(rawValue: "group")

    static let builtIn: [BestSignal] = [.aesthetics, .sharpness, .eyesOpen, .smiles, .faceQuality, .subject, .exposure,
                                        .framing, .steadiness, .liveliness, .level, .learnedAesthetic, .learnedTechnical, .facing, .group]

    var title: String {
        switch self {
        case .aesthetics: return "Aesthetics (Vision)"
        case .sharpness: return "Sharpness on the eye / head / subject"
        case .eyesOpen: return "Eyes open"
        case .smiles: return "Smiles"
        case .faceQuality: return "Face capture quality (Vision)"
        case .subject: return "Subject in frame"
        case .exposure: return "Exposure"
        case .framing: return "Everyone whole in the frame"
        case .steadiness: return "Steady video"
        case .liveliness: return "Lively sound"
        case .level: return "Level horizon / straight verticals"
        case .learnedAesthetic: return "Overall appeal (on-device aesthetic model)"
        case .learnedTechnical: return "Image quality (on-device quality model)"
        case .facing: return "Faces toward the camera"
        case .group: return "Everyone smiling, eyes open, looking"
        default: return rawValue
        }
    }

    static func < (lhs: BestSignal, rhs: BestSignal) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Measured facts the reason text may use (nothing else).
struct BestFacts: Hashable, Sendable {
    /// nil: no eye evidence.
    var eyesOpen: Bool?
    var faces = 0
    var smilingEyesOpen = 0
    var subjectFound = false
    var subjectCutOff = false
    /// Sharpness was measured on the head / eye region (not the whole subject).
    var headMeasured = false
    /// Share of pixels clipped to black or white (0...1).
    var clippedShare: Double?
    /// Deliberate blur that was not held against the frame ("Panning shot").
    var intentionalBlur: String?
    /// Faces that count as people (large enough to be clear), and how many of them touch the frame edge.
    var clearFaces = 0
    var facesCutOff = 0
    /// Videos: measured facts of the best stretch (nil for photos).
    var video: BestVideoFacts?
    /// What the photo shows (nil: not classified) and the plant noun ("flower").
    var kind: SubjectKind?
    var noun: String?
    /// Scenes: tilt in degrees when measured.
    var tilt: Double?
    /// People: how much the prominent faces look at the camera, 0...1 (nil: not measured, e.g. an older
    /// saved analysis) and the tallest clear face's height as a share of the frame (0: none).
    var lookingAtCamera: Double?
    var tallestFace = 0.0
    /// People: an important face has its eyes closed (BestPeopleQuality).
    var blink = false
    /// People: sharpness was measured on a detected face.
    var sharpnessOnFace = false
    /// Two or more counted people: the group score (GroupPeople.swift); nil otherwise.
    var group: GroupPeopleScore?
    /// Focus missed the subject (the background is the sharp part).
    var focusMissed = false
}

/// What an assessor knows about one candidate. The built-in assessor works from the cached analysis.
struct BestFrameContext: Sendable {
    var id: CullContentID
    var analysis: FrameAnalysis?
    /// Eye state after the burst-level decision (`FrameRank.eye`).
    var eye: EyeState?
    /// Deliberate-blur judgement of the ranking (`CullWhy.blur`).
    var blur: CullBlurVerdict?
    /// What the group shows (decides which head / eye evidence counts, and the words).
    var kind: SubjectKindEvidence? = nil
}

/// Signals, an optional reason to leave the photo out, and facts for the reason text.
struct BestAssessment: Hashable, Sendable {
    var signals: [BestSignal: Double] = [:]
    /// Set when the photo should not be suggested at all (e.g. Vision says it is a utility image).
    var exclusion: BestExclusion?
    var facts = BestFacts()

    /// Combines assessments: the first assessor to report a signal wins; any exclusion excludes.
    static func merged(_ list: [BestAssessment]) -> BestAssessment {
        var result = BestAssessment()
        for (index, assessment) in list.enumerated() {
            for (signal, value) in assessment.signals where result.signals[signal] == nil {
                result.signals[signal] = value
            }
            if result.exclusion == nil { result.exclusion = assessment.exclusion }
            if index == 0 { result.facts = assessment.facts }
        }
        return result
    }
}

/// Turns one photo into named signals. Implementations must be deterministic and offline.
/// The built-in assessor reads the analysis the culling pipeline already cached; an assessor backed by
/// a converted open-source model would also need the image (see the report on what it must provide).
protocol PhotoAssessor: Sendable {
    /// Shown in the log and the Tuning screen.
    var name: String { get }
    func assess(_ context: BestFrameContext, config: CullConfig) -> BestAssessment
}

/// The built-in assessor: every on-device signal the culling analysis measured (Apple Vision and the
/// app's focus measures). Signals that were not measured are left out (not counted as bad).
struct OnDeviceSignalsAssessor: PhotoAssessor {
    var name: String { "Apple Vision and the app's focus measures" }

    func assess(_ context: BestFrameContext, config: CullConfig) -> BestAssessment {
        var result = BestAssessment()
        guard let raw = context.analysis else { return result }
        // Head / eye evidence only where the kind supports it (no "eye" on a flower).
        let analysis = raw.gated(for: context.kind, config: config.kinds)
        let kind = context.kind?.kind
        result.facts.kind = kind
        result.facts.noun = context.kind?.noun
        if analysis.isUtility == true {
            result.exclusion = .utility
        }
        if let aesthetics = analysis.aesthetics {
            result.signals[.aesthetics] = aesthetics
        }
        // Sharpness on the head / eye when measured (`CullBlurJudge`), unless the blur is intentional
        // (panning, long exposure, wings with a sharp head, or marked by you): then sharpness is not used.
        let protected = context.blur.map { CullBlurJudge.protectsFromSoftSuggestion($0, config: config.blur) } ?? false
        if protected {
            result.facts.intentionalBlur = context.blur?.label
        } else {
            if let kind, kind.isScene, let scene = CullRanker.sceneSharpness(analysis, kind: kind, config: config.kinds) {
                result.signals[.sharpness] = scene
            } else {
                result.signals[.sharpness] = CullBlurJudge.rankingSharpness(analysis, config: config.blur)
                result.facts.headMeasured = CullBlurJudge.hasRankingHead(analysis, config: config.blur)
            }
        }
        if let kind, kind.isScene, let tilt = CullRanker.tilt(analysis, kind: kind) {
            result.signals[.level] = -abs(tilt)
            result.facts.tilt = tilt
        }
        // Eyes: people's faces first, else the wildlife / pet eye decision of the ranking.
        let faces = analysis.faces ?? []
        // Eyes, smiles and face quality count the faces that matter (BestPeopleQuality), not strangers far behind.
        let important = BestPeopleQuality.important(faces)
        result.facts.faces = important.count
        if !faces.isEmpty {
            // A group is judged by its worst important face: one blink and the eyes signal is 0.
            if let eyes = BestPeopleQuality.eyesSignal(faces, config: config) {
                result.signals[.eyesOpen] = eyes
                result.facts.eyesOpen = eyes >= 1
            }
            result.facts.blink = BestPeopleQuality.hasBlink(faces, config: config)
            let smiling = important.filter { BestPeopleQuality.smilingWithEyesOpen($0, config: config) }.count
            result.signals[.smiles] = Double(smiling) / Double(max(1, important.count))
            result.facts.smilingEyesOpen = smiling
            // Sharpness was measured on a detected face (not a guessed head or the whole frame).
            result.facts.sharpnessOnFace = result.facts.headMeasured && analysis.regions?.headSource == .face
            let clear = faces.filter { BestPeople.isClearFace($0) }
            result.facts.clearFaces = clear.count
            result.facts.lookingAtCamera = LookingAtCamera.photoScore(faces)
            if let facing = result.facts.lookingAtCamera { result.signals[.facing] = facing }
            result.facts.tallestFace = LookingAtCamera.tallestFace(faces)
            if !clear.isEmpty {
                let cut = clear.filter { $0.box.touchesEdge(margin: 0.004) }.count
                result.facts.facesCutOff = cut
                result.signals[.framing] = Double(clear.count - cut) / Double(clear.count)
            }
            // Two or more counted people (not an animal photo): the group score, never for a frame whose focus missed.
            if kind != .animal, BestPeople.isPeople(raw), let group = GroupPeople.score(faces, config: config) {
                result.facts.group = group
                if protected || !MissedFocus.isMissed(analysis, kind: kind) { result.signals[.group] = group.rankKey }
            }
            if let quality = BestPeopleQuality.faceQuality(faces) {
                result.signals[.faceQuality] = quality
            } else if let quality = analysis.faceQuality {
                result.signals[.faceQuality] = quality
            }
        } else {
            switch context.eye {
            case .open?:
                result.signals[.eyesOpen] = 1
                result.facts.eyesOpen = true
            case .closed?:
                result.signals[.eyesOpen] = 0
                result.facts.eyesOpen = false
            case .uncertain?, nil:
                break
            }
        }
        // Subject present and whole (scenes have no single subject).
        if !(kind?.isScene ?? false) {
            let found = analysis.subjectMethod != .centre
            result.facts.subjectFound = found
            result.facts.subjectCutOff = found && analysis.subjectTouchesEdge
            result.signals[.subject] = !found ? 0 : (analysis.subjectTouchesEdge ? 0.5 : 1)
        }
        // Focus missed the subject (the background is the sharp part): never favoured for its sharpness.
        if !protected, MissedFocus.isMissed(analysis, kind: kind) {
            result.facts.focusMissed = true
            result.signals[.sharpness] = 0
            result.signals[.subject] = 0
        }
        // Exposure: share not clipped.
        let clipped = min(1, max(0, analysis.clippedHighlights + analysis.clippedShadows))
        result.facts.clippedShare = clipped
        result.signals[.exposure] = 1 - clipped
        return result
    }
}

/// Why a photo is not suggested.
enum BestExclusion: String, Hashable, Codable, Sendable, CaseIterable {
    case screenshot
    case rejected
    case utility
    case unusable
    case notAnalysed
    /// Videos under 1.5 s.
    case accidentalClip
    /// Videos that are almost all black or without detail (in a pocket, lens cap on).
    case pocketVideo
    /// Videos whose original is only in iCloud while downloading is off.
    case notOnDevice

    var label: String {
        switch self {
        case .screenshot: return "screenshots"
        case .rejected: return "rejected by you"
        case .utility: return "utility images (Vision: documents, receipts and the like)"
        case .unusable: return "unusable (almost black, almost white or no detail)"
        case .notAnalysed: return "not analyzed"
        case .accidentalClip: return "videos under 1.5 seconds"
        case .pocketVideo: return "videos that are almost all black (pocket or lens cap)"
        case .notOnDevice: return "videos only in iCloud (downloading is off in Settings)"
        }
    }
}

/// What you already said about a photo.
struct BestUserState: Hashable, Sendable {
    var favorite = false
    var stars = 0
    var edited = false
    var screenshot = false
    var rejected = false

    /// Already a Favorite or rated 5 stars: ranks first.
    var pinned: Bool { favorite || stars >= 5 }
}

/// Photo or video.
enum BestMediaKind: String, Codable, Hashable, Sendable {
    case photo
    case video
}

/// One photo or video that may be suggested.
struct BestCandidate: Identifiable, Hashable, Sendable {
    let id: CullContentID
    var time: Date?
    var featurePrint: Data?
    var assessment: BestAssessment
    var user: BestUserState
    /// Frames in its group (1 for a single photo).
    var groupSize: Int = 1
    var isSimilarShots = false
    var kind: BestMediaKind = .photo
    /// Shows people (a clear face or a person's body); animals and uncertain detections are not people.
    var isPeople = false
    /// Camera name, for spreading the list across cameras (nil when unknown).
    var camera: String? = nil
    /// The other frames of its burst / similar-shots group (alternatives to swap in).
    var groupMembers: [CullContentID] = []
    /// Your taste: the frame's recorded features (nil for videos and unanalysed photos).
    var tasteFeatures: [String: Double]? = nil
    /// What it shows at the finest rank the cached species results support (family or finer), else nil
    /// (BestSpeciesVariety.swift). nil leaves the selection exactly as it was before species existed.
    var species: BestSpeciesKey? = nil
}

/// A group of the culling session as Best of the day sees it.
struct BestGroup: Sendable {
    var frameIDs: [CullContentID]
    /// The group's winner in the existing ranking.
    var bestID: CullContentID
    var isSimilarShots: Bool
    var ranks: [CullContentID: FrameRank]
    /// What the group shows (your "Treat as" choice, else detected).
    var kind: SubjectKindEvidence? = nil
}

/// Weights and list settings (Tuning > Best of the day). Few and named on purpose.
struct BestOfDaySettings: Codable, Equatable, Sendable {
    var aestheticsWeight = 1.0
    var sharpnessWeight = 1.0
    var eyesWeight = 0.6
    /// Smiles and face capture quality (split evenly).
    var peopleWeight = 0.5
    var subjectWeight = 0.4
    var exposureWeight = 0.3
    /// People: everyone whole in the frame.
    var framingWeight = 0.3
    /// People: faces toward the camera.
    var facingWeight = 0.3
    /// Two or more people: everyone smiling, eyes open and looking at the camera (GroupPeople.swift).
    var groupWeight = 0.6
    /// Videos: steadiness and lively sound.
    var steadinessWeight = 0.6
    var livelinessWeight = 0.3
    /// Signals of plugged-in assessors.
    var otherWeight = 0.5
    /// Landscape / architecture: level horizon or straight verticals.
    var levelWeight = 0.3
    /// Learned aesthetic score per kind (never used for people). Combined with, not replacing, Apple's
    /// aesthetics score and the measured signals.
    var modelWeights = BestKindWeights()
    /// Learned technical quality (all photos).
    var technicalWeight = 0.3
    /// Added to the score of photos you edited (scores are 0...1).
    var editedBoost = 0.03
    /// Suggestions (not counting photos already hearted, which are listed first).
    var listLength = 100
    /// At most this many suggestions of one similar scene (across bursts; within a burst it is always one).
    var perSceneCap = 2
    /// Feature-print distance (0...2) below which two photos are the same scene. Between "similar shots"
    /// (0.3) and a scene change (0.55); a first guess.
    var sceneDistance = 0.4
    /// Score taken off per suggestion already picked close in time (spreads the list over the day).
    var spreadPenalty = 0.05
    /// Score taken off a photo that looks like one already picked (times its similarity, 0...1).
    var redundancyWeight = 0.25
    /// Score taken off when one camera has more than its share of the list so far.
    var cameraSpreadWeight = 0.1
    /// A photo below this score is never added only to fill the people / not-people quota.
    var quotaFloor = 0.35
    var peopleBalance = BestPeopleBalance.balanced
    /// Best Photos only (0 elsewhere): the most a photo of clearly visible people looking at the camera
    /// gains on its score (see BestPeopleBoost).
    var peopleBonus = 0.0
    /// Best Photos only (0 elsewhere): people take at least this share of the list when enough good
    /// people photos exist (the larger of this and the People in the list setting is used).
    var peopleShareFloor = 0.0
    var variety = BestVariety.normal
    var videoShare = BestVideoShare.some
    /// Large feed (false) or compact grid (true).
    var gridLayout = false

    static let listLengthChoices = [20, 50, 100, 200]

    func weight(_ signal: BestSignal) -> Double {
        switch signal {
        case .aesthetics: return aestheticsWeight
        case .sharpness: return sharpnessWeight
        case .eyesOpen: return eyesWeight
        case .smiles, .faceQuality: return peopleWeight / 2
        case .subject: return subjectWeight
        case .exposure: return exposureWeight
        case .framing: return framingWeight
        case .facing: return facingWeight
        case .group: return groupWeight
        case .steadiness: return steadinessWeight
        case .liveliness: return livelinessWeight
        case .level: return levelWeight
        case .learnedAesthetic: return modelWeights.other
        case .learnedTechnical: return technicalWeight
        default: return otherWeight
        }
    }

    /// The weight for a photo of this kind: the learned aesthetic score is weighted per kind and never
    /// counts for people.
    func weight(_ signal: BestSignal, kind: SubjectKind?, isPeople: Bool) -> Double {
        // Apple's aesthetics score only breaks ties for people photos (BestPeopleQuality.aestheticsShare).
        if signal == .aesthetics && isPeople { return aestheticsWeight * BestPeopleQuality.aestheticsShare }
        guard signal == .learnedAesthetic else { return weight(signal) }
        if isPeople || kind == .person { return 0 }
        return modelWeights.weight(kind)
    }

    /// Sets Variety and the three values it stands for.
    mutating func apply(_ variety: BestVariety) {
        self.variety = variety
        perSceneCap = variety.perSceneCap
        sceneDistance = variety.sceneDistance
        redundancyWeight = variety.redundancyWeight
        spreadPenalty = variety.spreadPenalty
    }

    /// Videos allowed in a list of `listLength`.
    var maxVideos: Int {
        Int((Double(max(0, listLength)) * videoShare.share).rounded())
    }
}

/// Learned aesthetic weight per kind of photo (Tuning > Best of the day > Assessment models).
struct BestKindWeights: Codable, Equatable, Sendable {
    var landscape = 0.5
    var plant = 0.5
    var architecture = 0.5
    var animal = 0.4
    /// Objects, unknown and unclassified photos.
    var other = 0.3

    func weight(_ kind: SubjectKind?) -> Double {
        switch kind {
        case .landscape?: return landscape
        case .plant?: return plant
        case .architecture?: return architecture
        case .animal?: return animal
        case .person?: return 0
        case .object?, .unknown?, nil: return other
        }
    }
}

/// "People in the list": the share of places for photos of people.
enum BestPeopleBalance: String, Codable, CaseIterable, Identifiable, Sendable {
    case fewer
    case balanced
    case more

    var id: String { rawValue }
    var share: Double {
        switch self {
        case .fewer: return 0.3
        case .balanced: return 0.5
        case .more: return 0.7
        }
    }
    var title: String {
        switch self {
        case .fewer: return "Fewer"
        case .balanced: return "Balanced"
        case .more: return "More"
        }
    }
}

/// "Variety": how strongly look-alikes are held back.
enum BestVariety: String, Codable, CaseIterable, Identifiable, Sendable {
    case less
    case normal
    case more

    var id: String { rawValue }
    var title: String {
        switch self {
        case .less: return "Less"
        case .normal: return "Normal"
        case .more: return "More"
        }
    }
    var perSceneCap: Int {
        switch self {
        case .less: return 3
        case .normal: return 2
        case .more: return 1
        }
    }
    var sceneDistance: Double {
        switch self {
        case .less: return 0.32
        case .normal: return 0.4
        case .more: return 0.5
        }
    }
    var redundancyWeight: Double {
        switch self {
        case .less: return 0.1
        case .normal: return 0.25
        case .more: return 0.45
        }
    }
    var spreadPenalty: Double {
        switch self {
        case .less: return 0.02
        case .normal: return 0.05
        case .more: return 0.1
        }
    }
}

/// "Videos": the most of the list videos may take.
enum BestVideoShare: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case few
    case some
    case more

    var id: String { rawValue }
    var share: Double {
        switch self {
        case .none: return 0
        case .few: return 0.05
        case .some: return 0.1
        case .more: return 0.2
        }
    }
    var title: String {
        switch self {
        case .none: return "None"
        case .few: return "Up to 5%"
        case .some: return "Up to 10%"
        case .more: return "Up to 20%"
        }
    }
}

extension BestOfDaySettings {
    /// Missing keys keep their defaults, so settings saved by an older version still load.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aestheticsWeight = try c.decodeIfPresent(Double.self, forKey: .aestheticsWeight) ?? aestheticsWeight
        sharpnessWeight = try c.decodeIfPresent(Double.self, forKey: .sharpnessWeight) ?? sharpnessWeight
        eyesWeight = try c.decodeIfPresent(Double.self, forKey: .eyesWeight) ?? eyesWeight
        peopleWeight = try c.decodeIfPresent(Double.self, forKey: .peopleWeight) ?? peopleWeight
        subjectWeight = try c.decodeIfPresent(Double.self, forKey: .subjectWeight) ?? subjectWeight
        exposureWeight = try c.decodeIfPresent(Double.self, forKey: .exposureWeight) ?? exposureWeight
        framingWeight = try c.decodeIfPresent(Double.self, forKey: .framingWeight) ?? framingWeight
        facingWeight = try c.decodeIfPresent(Double.self, forKey: .facingWeight) ?? facingWeight
        groupWeight = try c.decodeIfPresent(Double.self, forKey: .groupWeight) ?? groupWeight
        steadinessWeight = try c.decodeIfPresent(Double.self, forKey: .steadinessWeight) ?? steadinessWeight
        livelinessWeight = try c.decodeIfPresent(Double.self, forKey: .livelinessWeight) ?? livelinessWeight
        otherWeight = try c.decodeIfPresent(Double.self, forKey: .otherWeight) ?? otherWeight
        levelWeight = try c.decodeIfPresent(Double.self, forKey: .levelWeight) ?? levelWeight
        modelWeights = (try? c.decodeIfPresent(BestKindWeights.self, forKey: .modelWeights)) ?? modelWeights
        technicalWeight = try c.decodeIfPresent(Double.self, forKey: .technicalWeight) ?? technicalWeight
        editedBoost = try c.decodeIfPresent(Double.self, forKey: .editedBoost) ?? editedBoost
        let savedLength = try c.decodeIfPresent(Int.self, forKey: .listLength)
        // The old default (20) becomes the new one (100); other saved lengths are kept.
        // Held to a sane range: a damaged value near Int.max made `Int(_:)` of its share stop the app.
        if let savedLength, savedLength != 20 || c.contains(.peopleBalance) { listLength = min(max(0, savedLength), 10_000) }
        perSceneCap = try c.decodeIfPresent(Int.self, forKey: .perSceneCap) ?? perSceneCap
        sceneDistance = try c.decodeIfPresent(Double.self, forKey: .sceneDistance) ?? sceneDistance
        spreadPenalty = try c.decodeIfPresent(Double.self, forKey: .spreadPenalty) ?? spreadPenalty
        redundancyWeight = try c.decodeIfPresent(Double.self, forKey: .redundancyWeight) ?? redundancyWeight
        cameraSpreadWeight = try c.decodeIfPresent(Double.self, forKey: .cameraSpreadWeight) ?? cameraSpreadWeight
        quotaFloor = try c.decodeIfPresent(Double.self, forKey: .quotaFloor) ?? quotaFloor
        peopleBonus = try c.decodeIfPresent(Double.self, forKey: .peopleBonus) ?? peopleBonus
        peopleShareFloor = try c.decodeIfPresent(Double.self, forKey: .peopleShareFloor) ?? peopleShareFloor
        peopleBalance = (try? c.decodeIfPresent(BestPeopleBalance.self, forKey: .peopleBalance)) ?? peopleBalance
        variety = (try? c.decodeIfPresent(BestVariety.self, forKey: .variety)) ?? variety
        videoShare = (try? c.decodeIfPresent(BestVideoShare.self, forKey: .videoShare)) ?? videoShare
        gridLayout = try c.decodeIfPresent(Bool.self, forKey: .gridLayout) ?? gridLayout
        if !c.contains(.variety) {
            // Settings from before Variety existed: use the new look-alike defaults.
            apply(.normal)
        }
    }
}

/// A scored candidate.
struct BestScored: Identifiable, Hashable, Sendable {
    var candidate: BestCandidate
    /// Each signal's rank-based value across the day (0...1).
    var normalised: [BestSignal: Double]
    var score: Double
    /// What your taste added to the score (0 when nothing was learned for its kind).
    var tasteAdjustment: Double = 0
    /// What the people preference added to the score (0 unless Best Photos asked for it).
    var peopleBonus: Double = 0
    /// Which photos the signals were ranked against (the reason text names them).
    var peers: BestPeerGroup = .all

    var id: CullContentID { candidate.id }
    /// The score without the people bonus: what the quota floor is judged on.
    var floorScore: Double { score - peopleBonus }
    var pinned: Bool { candidate.user.pinned }
}

/// One line of the result.
struct BestSuggestion: Identifiable, Hashable, Sendable {
    let id: CullContentID
    /// 1-based position in the list.
    let position: Int
    let score: Double
    let reason: String
    /// Already hearted / 5 stars when the list was made.
    let alreadyPinned: Bool
    var kind: BestMediaKind = .photo
    var isPeople = false
    /// Look-alikes held back because of this pick: the other frames of its group, then similar shots
    /// from other groups (best first). "+N similar".
    var similar: [CullContentID] = []
}

enum BestOfDay {
    // MARK: Candidates

    /// Representatives of each group plus singles, with their assessments. `excluded` counts what was
    /// left out and why.
    static func candidates(groups: [BestGroup],
                           analyses: [CullContentID: FrameAnalysis],
                           users: [CullContentID: BestUserState],
                           dates: [CullContentID: Date],
                           assessors: [PhotoAssessor],
                           config: CullConfig,
                           cameras: [CullContentID: String] = [:],
                           species: Bool = true) -> (candidates: [BestCandidate], excluded: [BestExclusion: Int]) {
        var result: [BestCandidate] = []
        var excluded: [BestExclusion: Int] = [:]
        for group in groups {
            let usable = group.frameIDs.filter { users[$0]?.rejected != true }
            // The winner you rejected is counted once (the group may still offer another frame).
            if users[group.bestID]?.rejected == true { excluded[.rejected, default: 0] += 1 }
            guard !usable.isEmpty else { continue }
            // The group's winner (or, if you rejected it, its best remaining frame) plus your own picks.
            var chosen: [CullContentID] = usable.filter { users[$0]?.pinned == true }
            let winner = usable.contains(group.bestID) ? group.bestID : bestRemaining(usable, ranks: group.ranks)
            if !chosen.contains(winner) { chosen.insert(winner, at: 0) }
            // The burst's species from the results already stored with its frames (no model runs here).
            let speciesKey = species ? BestSpeciesVariety.groupKey(group.frameIDs, analyses: analyses) : nil
            for id in chosen {
                let user = users[id] ?? BestUserState()
                if user.screenshot {
                    excluded[.screenshot, default: 0] += 1
                    continue
                }
                let rank = group.ranks[id]
                let groupKind = group.kind ?? SubjectKindClassifier.burstKind(group.frameIDs.compactMap { analyses[$0]?.kind })
                let context = BestFrameContext(id: id, analysis: analyses[id], eye: rank?.eye, blur: rank?.why.blur, kind: groupKind)
                let assessment = BestAssessment.merged(assessors.map { $0.assess(context, config: config) })
                if !user.pinned {
                    if analyses[id] == nil {
                        excluded[.notAnalysed, default: 0] += 1
                        continue
                    }
                    if let exclusion = assessment.exclusion {
                        excluded[exclusion, default: 0] += 1
                        continue
                    }
                    if rank?.suggestion == .unusable {
                        excluded[.unusable, default: 0] += 1
                        continue
                    }
                }
                result.append(BestCandidate(id: id, time: dates[id], featurePrint: analyses[id]?.featurePrint,
                                            assessment: assessment, user: user,
                                            groupSize: group.frameIDs.count, isSimilarShots: group.isSimilarShots,
                                            kind: .photo, isPeople: BestPeople.isPeople(analyses[id]),
                                            camera: cameras[id],
                                            groupMembers: usable.filter { $0 != id },
                                            tasteFeatures: analyses[id].map {
                                                TasteFeature.extract($0.gated(for: groupKind, config: config.kinds), eye: rank?.eye,
                                                                     kind: groupKind?.kind, config: config)
                                            },
                                            species: BestPeople.isPeople(analyses[id]) ? nil : speciesKey))
            }
        }
        return (result, excluded)
    }

    /// Highest ranking score (ties: the earlier id).
    static func bestRemaining(_ ids: [CullContentID], ranks: [CullContentID: FrameRank]) -> CullContentID {
        ids.sorted { lhs, rhs in
            let l = ranks[lhs]?.score ?? -10
            let r = ranks[rhs]?.score ?? -10
            return l != r ? l > r : lhs < rhs
        }[0]
    }

    // MARK: Normalisation and score

    /// Rank-based normalisation: the lowest value 0, the highest 1, ties share their mean rank. A single
    /// value (nothing to compare with) is 0.5.
    static func rankNormalise(_ values: [CullContentID: Double]) -> [CullContentID: Double] {
        guard values.count > 1 else { return values.mapValues { _ in 0.5 } }
        let sorted = values.sorted { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key }
        var result: [CullContentID: Double] = [:]
        let last = Double(sorted.count - 1)
        var start = 0
        while start < sorted.count {
            var end = start
            while end + 1 < sorted.count && sorted[end + 1].value == sorted[start].value { end += 1 }
            let meanRank = Double(start + end) / 2
            for index in start...end { result[sorted[index].key] = meanRank / last }
            start = end + 1
        }
        return result
    }

    /// Normalises every signal across the candidates (only among those that have it). Photos and videos
    /// are ranked separately: a video frame is not measured the same way as a photo.
    static func normalise(_ candidates: [BestCandidate]) -> [CullContentID: [BestSignal: Double]] {
        normaliseByPeers(candidates).values
    }

    /// The same, with photos of people ranked against the day's photos of people and photos without people
    /// against each other (BestPeopleQuality.swift): an indoor family photo is not ranked down for being
    /// noisier than daylight wildlife. A side with fewer than `BestPeerGroup.minimumSize` photos is ranked
    /// with all photos. `peers` says what each candidate was ranked against.
    static func normaliseByPeers(_ candidates: [BestCandidate]) -> (values: [CullContentID: [BestSignal: Double]], peers: [CullContentID: BestPeerGroup]) {
        let photos = candidates.filter { $0.kind == .photo }
        let peopleCount = photos.filter(\.isPeople).count
        let separate = peopleCount >= BestPeerGroup.minimumSize && photos.count - peopleCount >= BestPeerGroup.minimumSize
        var peers: [CullContentID: BestPeerGroup] = [:]
        for candidate in candidates {
            peers[candidate.id] = candidate.kind == .photo && separate ? (candidate.isPeople ? .people : .others) : .all
        }
        // Videos rank among videos; photos among all photos or, when both sides are big enough, their side.
        var bySignal: [String: [BestSignal: [CullContentID: Double]]] = [:]
        for candidate in candidates {
            let pool = candidate.kind == .video ? "video" : (peers[candidate.id] ?? .all).rawValue
            for (signal, value) in candidate.assessment.signals where value.isFinite {
                bySignal[pool, default: [:]][signal, default: [:]][candidate.id] = value
            }
        }
        var result: [CullContentID: [BestSignal: Double]] = [:]
        for pool in bySignal.keys.sorted() {
            for (signal, values) in bySignal[pool] ?? [:] {
                for (id, value) in rankNormalise(values) {
                    result[id, default: [:]][signal] = value
                }
            }
        }
        return (result, peers)
    }

    /// Weighted mean of the available normalised signals (0.5 with none), plus the edit boost.
    static func score(_ normalised: [BestSignal: Double], user: BestUserState, settings: BestOfDaySettings,
                      kind: SubjectKind? = nil, isPeople: Bool = false) -> Double {
        var total = 0.0
        var weights = 0.0
        for (signal, value) in normalised {
            let weight = max(0, settings.weight(signal, kind: kind, isPeople: isPeople))
            total += weight * value
            weights += weight
        }
        let base = weights > 0 ? total / weights : 0.5
        return base + (user.edited ? settings.editedBoost : 0)
    }

    static func scored(_ candidates: [BestCandidate], settings: BestOfDaySettings, taste: TasteModel? = nil) -> [BestScored] {
        let (normalised, peers) = normaliseByPeers(candidates)
        // Your taste: per kind, relative to the day's photos of that kind, bounded (TasteConfig).
        var adjustments: [CullContentID: Double] = [:]
        if let taste {
            for (kind, model) in taste.kinds {
                var features: [CullContentID: [String: Double]] = [:]
                for candidate in candidates where candidate.kind == .photo && candidate.assessment.facts.kind == kind {
                    if let values = candidate.tasteFeatures { features[candidate.id] = values }
                }
                let config = TasteConfig()
                for (id, value) in TasteRanking.adjustments(features, model: model, config: config, limit: config.maxDayAdjustment) {
                    adjustments[id] = value
                }
            }
        }
        return candidates.map { candidate in
            var values = normalised[candidate.id] ?? [:]
            // The group score never lifts a soft photo (BestPeopleBoost.minSharpness) or one whose focus missed.
            if values[.group] != nil, (values[.sharpness].map { $0 < BestPeopleBoost.minSharpness } ?? false) || candidate.assessment.facts.focusMissed {
                values[.group] = nil
            }
            var value = score(values, user: candidate.user, settings: settings,
                              kind: candidate.assessment.facts.kind, isPeople: candidate.isPeople)
            if let video = candidate.assessment.facts.video { value -= video.penalty }
            // Someone who matters blinked: a little lower (and see BestSelector's look-alike rule).
            if candidate.isPeople && candidate.assessment.facts.blink { value -= BestPeopleQuality.blinkPenalty }
            let adjustment = adjustments[candidate.id] ?? 0
            let bonus = BestPeopleBoost.bonus(strength: settings.peopleBonus, isPeople: candidate.isPeople,
                                              facts: candidate.assessment.facts, normalised: values)
            return BestScored(candidate: candidate, normalised: values, score: value + adjustment + bonus,
                              tasteAdjustment: adjustment, peopleBonus: bonus, peers: peers[candidate.id] ?? .all)
        }
    }

    // MARK: Diversity

    /// Time window for "close in time": the day's span divided by the list length, at least a minute.
    static func spreadWindow(_ times: [Date], listLength: Int) -> TimeInterval {
        guard let first = times.min(), let last = times.max(), listLength > 0 else { return 60 }
        return max(60, last.timeIntervalSince(first) / Double(listLength))
    }

    /// Photos already hearted / rated 5 stars first (all of them, best score first), then up to
    /// `listLength` suggestions (see `BestSelector`).
    static func select(_ scored: [BestScored], settings: BestOfDaySettings) -> [BestScored] {
        BestSelector.select(scored, settings: settings).picks
    }

    /// How many of `selected` show the same scene as `candidate`.
    static func sceneCount(_ candidate: BestScored, in selected: [BestScored], distance: Double) -> Int {
        guard let print = candidate.candidate.featurePrint else { return 0 }
        return selected.filter { other in
            guard let otherPrint = other.candidate.featurePrint,
                  let d = FeaturePrintMath.distance(print, otherPrint) else { return false }
            return d < distance
        }.count
    }

    // MARK: Whole run

    static func suggestions(_ candidates: [BestCandidate], settings: BestOfDaySettings, taste: TasteModel? = nil) -> [BestSuggestion] {
        run(candidates, settings: settings, taste: taste).suggestions
    }

    /// Scores, selects and explains; `notes` say when a quota could not be met.
    static func run(_ candidates: [BestCandidate], settings: BestOfDaySettings, taste: TasteModel? = nil) -> (suggestions: [BestSuggestion], notes: [String]) {
        let all = scored(candidates, settings: settings, taste: taste)
        let selection = BestSelector.select(all, settings: settings)
        let speciesNotes = BestSpeciesVariety.onlyGoodPhotoNotes(picks: selection.picks, all: all, settings: settings)
        let suggestions = selection.picks.enumerated().map { index, entry in
            BestSuggestion(id: entry.id, position: index + 1, score: entry.score,
                           reason: BestOfDayExplainer.reason(entry, settings: settings, speciesNote: speciesNotes[entry.id]),
                           alreadyPinned: entry.pinned,
                           kind: entry.candidate.kind,
                           isPeople: entry.candidate.isPeople,
                           similar: entry.candidate.groupMembers + (selection.heldBack[entry.id] ?? []))
        }
        return (suggestions, selection.notes)
    }
}

/// One or two sentences per suggestion, from measured signals and recorded facts only.
enum BestOfDayExplainer {
    /// "the best of the day" for the top value, else "in the day's top 15%". Ranked among one side only:
    /// "the best of the day's people photos", "in the top 15% of the day's photos without people".
    static func standing(_ normalised: Double, peers: BestPeerGroup = .all) -> String {
        let percent = min(100, max(1, Int((1 - normalised) * 100 + 0.999)))
        if peers == .all {
            if normalised >= 0.999 { return "the best of the day" }
            return "in the day's top \(percent)%"
        }
        if normalised >= 0.999 { return "the best of \(peers.phrase)" }
        return "in the top \(percent)% of \(peers.phrase)"
    }

    /// A normalised sharpness this high on a detected face is said as "Sharp face".
    static let sharpFaceThreshold = 0.6

    static func signalSentence(_ signal: BestSignal, value: Double, facts: BestFacts, peers: BestPeerGroup = .all) -> String? {
        let standing = { (value: Double) in BestOfDayExplainer.standing(value, peers: peers) }
        switch signal {
        case .aesthetics:
            return "Vision's aesthetics score is \(standing(value))."
        case .sharpness:
            let words = SubjectWords(kind: facts.kind, noun: facts.noun)
            if facts.sharpnessOnFace && words.allowsAnatomy { return "Face sharpness is \(standing(value))." }
            if facts.headMeasured && words.allowsAnatomy { return "Sharpness on the eye / head is \(standing(value))." }
            if facts.kind?.isScene == true { return "Sharpness across the frame is \(standing(value))." }
            if facts.kind == .plant { return "Sharpness on \(words.subject) is \(standing(value))." }
            return "Subject sharpness is \(standing(value))."
        case .eyesOpen:
            guard facts.eyesOpen == true else { return nil }
            return facts.faces > 1 ? "Everyone's eyes are open." : "Eyes open."
        case .smiles:
            guard facts.smilingEyesOpen > 0 else { return nil }
            if facts.faces == 1 { return "Smiling with eyes open." }
            return "\(facts.smilingEyesOpen) of \(facts.faces) people smiling with eyes open."
        case .faceQuality:
            return "Vision's face capture quality is \(standing(value))."
        case .subject:
            guard facts.subjectFound && !facts.subjectCutOff else { return nil }
            let subject = SubjectWords(kind: facts.kind, noun: facts.noun).subject
            return "\(subject.prefix(1).uppercased() + subject.dropFirst()) is whole, not cut off by the frame."
        case .exposure:
            guard let clipped = facts.clippedShare else { return nil }
            let percent = clipped * 100
            return percent < 1 ? "Well exposed: under 1% of pixels clipped." : String(format: "Well exposed: %.0f%% of pixels clipped.", percent)
        case .framing:
            guard facts.clearFaces > 0, facts.facesCutOff == 0 else { return nil }
            return facts.clearFaces > 1 ? "Everyone is whole in the frame." : "The face is not cut off by the frame."
        case .steadiness, .liveliness:
            return nil
        case .group:
            return facts.group.flatMap(GroupPeopleText.sentence)
        case .facing:
            guard let looking = facts.lookingAtCamera, looking >= 0.8 else { return nil }
            return facts.faces > 1 ? "Faces toward the camera." : "Facing the camera."
        case .level:
            guard let tilt = facts.tilt, abs(tilt) <= 0.7 else { return nil }
            return facts.kind == .architecture ? "Straight verticals." : "Level horizon."
        case .learnedAesthetic:
            return "Scored \(standing(value)) for overall appeal by the on-device aesthetic model."
        case .learnedTechnical:
            return "The on-device image-quality model rates it \(standing(value))."
        default:
            return "\(signal.title) is \(standing(value))."
        }
    }

    /// People in a photo, from the eye and smile measures: "Everyone's eyes are open and 3 of 4 are smiling."
    /// `sharpFace`: one person whose face was measured sharp ("Sharp face, smiling with eyes open.").
    static func peopleSentence(_ facts: BestFacts, sharpFace: Bool = false) -> String? {
        if let group = facts.group { return GroupPeopleText.sentence(group) }
        let faces = facts.faces
        guard faces > 0 else { return nil }
        let smiling = facts.smilingEyesOpen
        if faces == 1 {
            if smiling == 1 { return sharpFace ? "Sharp face, smiling with eyes open." : "Smiling with eyes open." }
            if facts.eyesOpen == true { return sharpFace ? "Sharp face, eyes open." : "Eyes open." }
            return sharpFace ? "Sharp face." : nil
        }
        if facts.eyesOpen == true {
            if smiling == faces { return "Everyone's eyes are open and everyone is smiling." }
            if smiling > 0 { return "Everyone's eyes are open and \(smiling) of \(faces) are smiling." }
            return "Everyone's eyes are open."
        }
        return smiling > 0 ? "\(smiling) of \(faces) people smiling with eyes open." : nil
    }

    static func groupSentence(_ candidate: BestCandidate) -> String? {
        guard candidate.groupSize > 1 else { return nil }
        return candidate.isSimilarShots ? "Best of \(candidate.groupSize) similar shots." : "Best of a burst of \(candidate.groupSize)."
    }

    /// `speciesNote`: "Only good photo of this species that day." when that is true (BestSpeciesVariety).
    static func reason(_ entry: BestScored, settings: BestOfDaySettings, speciesNote: String? = nil) -> String {
        let candidate = entry.candidate
        let facts = candidate.assessment.facts
        var lead: [String] = []
        if candidate.user.favorite {
            lead.append("Already a Favorite.")
        } else if candidate.user.stars >= 5 {
            lead.append("Rated 5 stars.")
        }
        if let video = facts.video {
            return (lead + [BestVideoText.reason(video)]).prefix(2).joined(separator: " ")
        }
        // "Sharp face" only for one person whose face itself was measured, and only when it ranks high.
        let sharpFace = candidate.isPeople && facts.faces == 1 && facts.sharpnessOnFace
            && (entry.normalised[.sharpness] ?? 0) >= sharpFaceThreshold
        let people = candidate.isPeople ? peopleSentence(facts, sharpFace: sharpFace) : nil
        if let people { lead.append(people) }
        if let speciesNote { lead.append(speciesNote) }
        if let group = groupSentence(candidate) { lead.append(group) }
        // Strongest measured signals: high standing, weighted (eyes and smiles are already said).
        let kind = facts.kind
        let isPeople = candidate.isPeople
        let strong = entry.normalised
            .filter { $0.value >= 0.6 && settings.weight($0.key, kind: kind, isPeople: isPeople) > 0 }
            .filter { people == nil || ($0.key != .eyesOpen && $0.key != .smiles) }
            .filter { facts.group == nil || people == nil || ($0.key != .group && $0.key != .facing) }
            .filter { !sharpFace || $0.key != .sharpness }
            .sorted { lhs, rhs in
                let l = lhs.value * settings.weight(lhs.key, kind: kind, isPeople: isPeople)
                let r = rhs.value * settings.weight(rhs.key, kind: kind, isPeople: isPeople)
                return l != r ? l > r : lhs.key < rhs.key
            }
            .compactMap { signalSentence($0.key, value: $0.value, facts: facts, peers: entry.peers) }
        var extras: [String] = []
        if let blur = facts.intentionalBlur { extras.append("\(blur): its blur is not held against it.") }
        if entry.tasteAdjustment >= 0.02 {
            let kind = TasteText.kindPlural(facts.kind ?? .unknown)
            extras.insert("Ranked higher because it matches what you usually choose for \(kind).", at: 0)
        }
        if candidate.user.edited { extras.append("You edited it.") }

        var sentences: [String] = []
        if let first = lead.first { sentences.append(first) }
        if let best = strong.first, sentences.count < 2, lead.count < 2 { sentences.append(best) }
        for sentence in lead.dropFirst() + strong.dropFirst() + extras where sentences.count < 2 && !sentences.contains(sentence) {
            sentences.append(sentence)
        }
        if sentences.isEmpty {
            return "No single signal stands out; it ranks well on the combined signals."
        }
        return sentences.prefix(2).joined(separator: " ")
    }
}

extension SettingsKey {
    /// Best of the day: weights and list settings (JSON of `BestOfDaySettings`).
    static let cullBestOfDay = "cullBestOfDay"
}

extension BestOfDaySettings {
    static func load(_ defaults: UserDefaults = .standard) -> BestOfDaySettings {
        guard let data = defaults.data(forKey: SettingsKey.cullBestOfDay),
              let settings = try? JSONDecoder().decode(BestOfDaySettings.self, from: data) else { return BestOfDaySettings() }
        return settings
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: SettingsKey.cullBestOfDay) }
    }
}
