import Foundation

// Photo Coach: the facts advice may rest on. One photo's facts come from what the app already measured
// (Cull's analysis and the photo's EXIF), never from the picture itself. Every number the coach may say is
// written here first, in the words people read ("1/250 s", "f/5.6", "12%"): the check on the on-device
// model's answer allows only numbers that appear in these lines. Pure and Sendable.

/// A Learn tip that fired for this camera, as the coach may quote it.
struct CoachRuleNote: Hashable, Sendable {
    var ruleID: String
    var title: String
    /// What the photos show, with the numbers ("31% of 200 photos at 300 mm or longer were blurred").
    var finding: String
    var tryThis: String
    var kind: LearnTipKind
    var cameraName: String

    init(ruleID: String, title: String, finding: String, tryThis: String, kind: LearnTipKind, cameraName: String) {
        self.ruleID = ruleID
        self.title = title
        self.finding = finding
        self.tryThis = tryThis
        self.kind = kind
        self.cameraName = cameraName
    }

    init(_ tip: LearnTip) {
        self.init(ruleID: tip.ruleID, title: tip.title, finding: tip.finding, tryThis: tip.tryThis, kind: tip.kind,
                  cameraName: tip.camera.name)
    }
}

/// A setup from the camera's own guide (Resources/Guides), so advice can name the exact setting.
struct CoachGuideSetup: Hashable, Sendable {
    var guideName: String
    var title: String
    /// "C2", "U1", or empty.
    var slot: String
    /// "Shutter: 1/2000 s (Menu > ...)" lines, at most `CoachGuideSetup.maxSettings`.
    var settings: [String]
    /// The Learn rules this setup answers.
    var ruleIDs: [String]

    static let maxSettings = 6

    /// "Birds in flight (OM-5 guide, C2)".
    var heading: String {
        slot.isEmpty ? "\(title) (\(guideName) guide)" : "\(title) (\(guideName) guide, \(slot))"
    }

    init(guideName: String, title: String, slot: String, settings: [String], ruleIDs: [String]) {
        self.guideName = guideName
        self.title = title
        self.slot = slot
        self.settings = settings
        self.ruleIDs = ruleIDs
    }

    init(guide: CameraGuide, situation: CameraGuideSituation) {
        // A setting the guide still marks "check" is left out: a wrong menu path is worse than none.
        let lines = situation.settings.filter { !$0.check }.prefix(Self.maxSettings).map { setting -> String in
            let menu = setting.menu.map { " (\($0))" } ?? ""
            return "\(setting.name): \(setting.value)\(menu)"
        }
        self.init(guideName: guide.shortName, title: situation.title, slot: situation.slot, settings: Array(lines),
                  ruleIDs: situation.learnRules)
    }

    /// The setups in this camera's guide that answer `ruleIDs`, in rule order, without repeats.
    static func setups(forRules ruleIDs: [String], camera: LearnCamera?,
                       library: CameraGuideLibrary = .shared, limit: Int = 2) -> [CoachGuideSetup] {
        guard let camera else { return [] }
        var seen: Set<String> = []
        var result: [CoachGuideSetup] = []
        for rule in ruleIDs {
            guard let match = library.setup(forRule: rule, camera: camera), !seen.contains(match.situation.id) else { continue }
            seen.insert(match.situation.id)
            result.append(CoachGuideSetup(guide: match.guide, situation: match.situation))
            if result.count >= limit { break }
        }
        return result
    }
}

/// Whether the subject's eyes were found open.
enum CoachEyeState: String, Sendable {
    case open, closed, notFound
}

/// Everything known about one photo that advice may use. Optional fields are left out of the prompt when nil.
struct PhotoCoachFacts: Sendable, Equatable {
    // Camera and settings (EXIF).
    var cameraName: String?
    var camera: LearnCamera?
    var lens: String?
    var focalLength: Double?
    var focalLength35: Double?
    var exposureTime: Double?
    var fNumber: Double?
    var iso: Int?
    var program: LearnExposureProgram = .unknown
    var exposureBias: Double?
    var flashFired: Bool?
    var format: LearnFileFormat = .unknown
    /// Drive and focus mode are in maker notes, which Learn does not read yet: nil unless a caller knows.
    var driveMode: String?
    var focusMode: String?
    /// Frames in the burst this photo belongs to (1 for a single shot), when known.
    var burstLength: Int?

    // What Cull measured.
    var analysed = false
    var subjectKind: SubjectKind?
    /// "heron", "dog", from the subject model or species identification.
    var subjectNoun: String?
    var subjectFound = false
    /// Share of the frame the subject covers (0...1).
    var subjectArea: Double?
    var subjectTouchesEdge = false
    /// The subject's centre (0...1 from the left and from the top).
    var subjectCentreX: Double?
    var subjectCentreY: Double?
    /// Subject detail as a share of the sharpest area elsewhere (below about 0.6 the focus landed behind).
    var subjectFocusRatio: Double?
    var missedFocus = false
    /// Head detail as a share of the rest of the subject (above 1: the head is the sharpest part).
    var headToBody: Double?
    var eyes: CoachEyeState = .notFound
    var motionBlurred = false
    /// The subject-quality model's motion blur score (0...1), when it ran.
    var motionBlurScore: Double?
    /// Share of the subject clipped to white / black (0...1).
    var clippedHighlights: Double?
    var clippedShadows: Double?
    var meanBrightness: Double?
    /// Degrees; + means the right side is higher.
    var horizonTilt: Double?
    var verticalTilt: Double?
    /// The subject-quality model's occlusion score (0...1), when it ran.
    var occlusion: Double?
    var decision: CullDecision = .undecided

    // Learn.
    /// Tips that fired for this camera across all its photos (aggregate, not this photo alone).
    var cameraTips: [CoachRuleNote] = []
    /// Setups in this camera's guide that answer this photo's faults.
    var guideSetups: [CoachGuideSetup] = []

    var noun: String {
        if let subjectNoun, !subjectNoun.isEmpty { return subjectNoun }
        switch subjectKind {
        case .person?: return "person"
        case .animal?: return "animal"
        case .plant?: return "plant"
        case .landscape?: return "scene"
        case .architecture?: return "building"
        default: return "subject"
        }
    }

    var isScene: Bool { subjectKind == .landscape || subjectKind == .architecture }
    var isCreature: Bool { subjectKind == .animal || subjectKind == .person }
    var equivalentFocal: Double? {
        if let focalLength35, focalLength35 > 0.5 { return focalLength35 }
        if let focalLength, focalLength > 0.5, let family = camera?.family, let crop = LearnSensorSize.typicalCropFactor(family) {
            return focalLength * crop
        }
        return nil
    }
}

/// The thresholds the coach judges by. Each is a rule of thumb, said as such in the advice.
enum CoachThresholds {
    /// A horizon tilted more than this is visible to most people.
    static let horizonTilt = 1.0
    /// Verticals leaning more than this look like a mistake rather than a choice.
    static let verticalTilt = 2.0
    /// Cull's own tolerance for clipped highlights in the subject.
    static let clipped = LearnCullSignals.clippedTolerance
    /// Shadows clipped to black on more than this share of the subject lose detail people notice (a first guess).
    static let crushedShadows = 0.10
    /// Below this share of the frame a subject counts as small (Learn's own value).
    static let tinySubject = LearnCullSignals.tinySubjectArea
    /// The subject-quality model's scores at or above this count.
    static let modelScore = 0.5
    /// ISO at or above this: noise reduction is worth suggesting in the edit.
    static let highISO = 3200
    /// A subject centre within this distance of the frame's middle counts as centred.
    static let centred = 0.08
    /// Fastest handheld speed worth suggesting for animals (1/1000 s freezes most birds that are not flying).
    static let animalShutter = 1.0 / 1000
}

// MARK: - Building the facts from what the app has

extension PhotoCoachFacts {
    /// From a photo's EXIF (as Learn reads it) and Cull's stored analysis. Either may be missing.
    static func make(shot: LearnShot?, analysis: FrameAnalysis?, cameraTips: [LearnTip] = [],
                     burstLength: Int? = nil, decision: CullDecision = .undecided,
                     library: CameraGuideLibrary = .shared) -> PhotoCoachFacts {
        var facts = PhotoCoachFacts()
        if let shot {
            facts.camera = shot.camera
            facts.cameraName = shot.camera.name
            facts.lens = shot.lens
            facts.focalLength = shot.focalLength
            facts.focalLength35 = shot.focalLength35
            facts.exposureTime = shot.exposureTime
            facts.fNumber = shot.fNumber
            facts.iso = shot.iso
            facts.program = shot.program
            facts.exposureBias = shot.exposureBias
            facts.flashFired = shot.flashFired
            facts.format = shot.format
        }
        facts.burstLength = burstLength
        facts.decision = decision
        if let analysis {
            facts.analysed = true
            let kind = analysis.kind?.kind
            facts.subjectKind = kind
            facts.subjectNoun = analysis.species?.name ?? analysis.kind?.noun
            facts.subjectFound = analysis.subjectMethod != .centre
            if facts.subjectFound {
                facts.subjectArea = analysis.subjectArea > 0 ? analysis.subjectArea : nil
                facts.subjectTouchesEdge = analysis.subjectTouchesEdge
                facts.subjectCentreX = analysis.subjectBox.midX
                facts.subjectCentreY = analysis.subjectBox.y + analysis.subjectBox.height / 2
            }
            if let focus = analysis.subjectFocus, let subject = focus.subject, let elsewhere = focus.elsewhere, elsewhere > 0 {
                facts.subjectFocusRatio = subject / elsewhere
            }
            facts.missedFocus = MissedFocus.isMissed(analysis, kind: kind)
            if let regions = analysis.regions, let rest = regions.rest, rest > 0 {
                facts.headToBody = regions.head / rest
            }
            if let eye = analysis.eye {
                facts.eyes = eye.blinkBothClosed == true ? .closed : .open
            }
            let signals = LearnCullSignals.from(analysis)
            facts.motionBlurred = signals.blurred
            if let scores = SubjectQualityStage.scores(in: analysis) {
                facts.motionBlurScore = scores.motionBlur
                facts.occlusion = scores.occlusion
            }
            facts.clippedHighlights = analysis.clippedHighlights
            facts.clippedShadows = analysis.clippedShadows
            facts.meanBrightness = analysis.meanLuma
            facts.horizonTilt = analysis.scene?.horizonTilt
            facts.verticalTilt = analysis.scene?.verticalTilt
        }
        facts.cameraTips = cameraTips.filter { tip in facts.camera.map { $0.key == tip.camera.key } ?? false }
            .prefix(4).map(CoachRuleNote.init)
        facts.guideSetups = CoachGuideSetup.setups(forRules: PhotoCoachFindings.find(facts).ruleIDs, camera: facts.camera,
                                                   library: library)
        return facts
    }
}

// MARK: - What the facts show

/// One thing the facts show about a photo: a fault to fix next time or something that worked.
enum PhotoCoachFinding: Hashable, Sendable {
    case motionBlur, missedFocus, clippedHighlights, crushedShadows, tiltedHorizon, leaningVerticals, tinySubject,
         cutOff, eyesClosed, occluded
    case sharpSubject, sharpHead, cleanExposure, levelHorizon, goodSubjectSize, eyesOpen, fastShutter

    var isFault: Bool {
        switch self {
        case .motionBlur, .missedFocus, .clippedHighlights, .crushedShadows, .tiltedHorizon, .leaningVerticals, .tinySubject,
             .cutOff, .eyesClosed, .occluded:
            return true
        default:
            return false
        }
    }

    /// The Learn rules about the same thing (their camera guide setups name the settings).
    var ruleIDs: [String] {
        switch self {
        case .motionBlur: return ["motion.animalShutter", "motion.longLensSlow", "motion.handheld", "motion.overall", "motion.fastStillSoft"]
        case .missedFocus: return ["focus.smallSubjects", "focus.subjectDetection", "focus.missedOverall"]
        case .clippedHighlights: return ["exposure.clippedNoComp", "exposure.clippedDespiteComp", "exposure.patternClipped"]
        case .tinySubject: return ["composition.tinySubject", "composition.tinyAtLongFocal", "focus.smallSubjects"]
        case .cutOff: return ["composition.cutOff"]
        case .eyesClosed: return ["people.blinks"]
        case .tiltedHorizon, .leaningVerticals: return ["features.neverBracketed"]
        default: return []
        }
    }
}

/// The findings for one photo, faults first (most serious first), then what worked. Pure.
struct PhotoCoachFindings: Sendable, Equatable {
    var faults: [PhotoCoachFinding]
    var strengths: [PhotoCoachFinding]

    var ruleIDs: [String] {
        var seen: Set<String> = []
        return faults.flatMap(\.ruleIDs).filter { seen.insert($0).inserted }
    }

    static func find(_ facts: PhotoCoachFacts) -> PhotoCoachFindings {
        var faults: [PhotoCoachFinding] = []
        var strengths: [PhotoCoachFinding] = []
        guard facts.analysed else { return PhotoCoachFindings(faults: [], strengths: []) }
        let creature = facts.isCreature && facts.subjectFound
        if facts.motionBlurred { faults.append(.motionBlur) }
        if facts.missedFocus { faults.append(.missedFocus) }
        if facts.eyes == .closed { faults.append(.eyesClosed) }
        if (facts.clippedHighlights ?? 0) > CoachThresholds.clipped { faults.append(.clippedHighlights) }
        if (facts.clippedShadows ?? 0) > CoachThresholds.crushedShadows { faults.append(.crushedShadows) }
        if let tilt = facts.horizonTilt, abs(tilt) > CoachThresholds.horizonTilt { faults.append(.tiltedHorizon) }
        if facts.isScene, let lean = facts.verticalTilt, abs(lean) > CoachThresholds.verticalTilt { faults.append(.leaningVerticals) }
        if !facts.isScene, facts.subjectFound, let area = facts.subjectArea, area < CoachThresholds.tinySubject { faults.append(.tinySubject) }
        if creature, facts.subjectTouchesEdge { faults.append(.cutOff) }
        if let occlusion = facts.occlusion, occlusion >= CoachThresholds.modelScore { faults.append(.occluded) }

        if facts.subjectFound, !facts.isScene, !facts.motionBlurred, !facts.missedFocus { strengths.append(.sharpSubject) }
        if creature, let head = facts.headToBody, head >= 1, !facts.motionBlurred, !facts.missedFocus { strengths.append(.sharpHead) }
        if facts.eyes == .open, creature { strengths.append(.eyesOpen) }
        if let clipped = facts.clippedHighlights, clipped <= CoachThresholds.clipped,
           (facts.clippedShadows ?? 0) <= CoachThresholds.crushedShadows { strengths.append(.cleanExposure) }
        if let tilt = facts.horizonTilt, abs(tilt) <= CoachThresholds.horizonTilt { strengths.append(.levelHorizon) }
        if !facts.isScene, facts.subjectFound, let area = facts.subjectArea, area >= CoachThresholds.tinySubject,
           !facts.subjectTouchesEdge { strengths.append(.goodSubjectSize) }
        if !facts.motionBlurred, let exposure = facts.exposureTime, exposure <= CoachThresholds.animalShutter * 1.02,
           facts.subjectKind == .animal { strengths.append(.fastShutter) }
        return PhotoCoachFindings(faults: faults, strengths: strengths)
    }
}

// MARK: - Suggested numbers (worked out by the app, so the model can quote them)

enum CoachSuggest {
    static let standardShutters: [Double] = [1.0 / 8000, 1.0 / 6400, 1.0 / 5000, 1.0 / 4000, 1.0 / 3200, 1.0 / 2500, 1.0 / 2000,
                                             1.0 / 1600, 1.0 / 1250, 1.0 / 1000, 1.0 / 800, 1.0 / 640, 1.0 / 500, 1.0 / 400,
                                             1.0 / 320, 1.0 / 250, 1.0 / 200, 1.0 / 160, 1.0 / 125, 1.0 / 100, 1.0 / 80,
                                             1.0 / 60, 1.0 / 50, 1.0 / 40, 1.0 / 30]

    /// A shutter speed that would likely have frozen the blur: at least twice as fast as the one used, at
    /// least 1 / (twice the 35 mm equivalent focal length) for long lenses held by hand, and 1/1000 s for
    /// animals. Rounded to the next standard speed. nil without the shutter speed used.
    static func shutter(for facts: PhotoCoachFacts) -> Double? {
        guard let used = facts.exposureTime, used > 0 else { return nil }
        var target = used / 2
        if let focal = facts.equivalentFocal, focal > 0 { target = min(target, 1 / (2 * focal)) }
        if facts.subjectKind == .animal { target = min(target, CoachThresholds.animalShutter) }
        // The slowest standard speed that is at least as fast as the target.
        return standardShutters.filter { $0 <= target * 1.02 }.last ?? standardShutters.first
    }

    /// Exposure compensation that would likely have kept the highlights: two thirds of a stop below what was
    /// used (0 when not written), in third-stop steps, never below −3.
    static func compensation(for facts: PhotoCoachFacts) -> Double {
        let used = facts.exposureBias ?? 0
        let target = max(-3, used - 2.0 / 3.0)
        return (target * 3).rounded() / 3
    }

    /// "−0.7 EV", "+0.3 EV", "0 EV".
    static func ev(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == 0 { return "0 EV" }
        let magnitude = abs(rounded)
        let text = magnitude == magnitude.rounded() ? "\(Int(saturating: magnitude))" : "\(magnitude)"
        return (rounded < 0 ? "\u{2212}" : "+") + text + " EV"
    }

    /// "2.1°".
    static func degrees(_ value: Double) -> String {
        let rounded = (abs(value) * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(saturating: rounded))°" : "\(rounded)°"
    }
}
