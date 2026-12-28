import Foundation

/// Every threshold of burst grouping and ranking in one place. The defaults are first guesses that need
/// tuning on real wildlife bursts; the tuning sheet maps three sliders onto them.
struct CullConfig: Codable, Equatable, Sendable {
    // MARK: Burst grouping

    /// A frame joins the burst when the gap to the previous frame is at most
    /// max(minBurstGap, cadenceMultiplier × median interval so far) ...
    var minBurstGap: Double = 0.6
    var cadenceMultiplier: Double = 3
    /// ... or, before the burst has a cadence (second frame), at most this.
    var firstIntervalMaxGap: Double = 1.0
    /// Times without sub-second precision: a gap of up to this is always allowed (clock quantisation).
    var wholeSecondSlack: Double = 1.0
    /// Frame counters (last 4 digits of the file name) may skip at most this many numbers inside a burst
    /// (frames deleted in camera); the counter wraps at 10000.
    var maxCounterSkip: Int = 5
    /// Feature-print distance (unit vectors, 0...2) between consecutive frames above which a burst is split
    /// because the scene changed.
    var sceneChangeDistance: Double = 0.55
    /// Merge consecutive bursts of near-identical frames (same perched bird, several presses).
    var mergeSimilarBursts: Bool = true
    var mergeMaxGap: Double = 4
    var mergeMaxDistance: Double = 0.25
    /// "Similar shots": slower successions of the same scene (one camera) are grouped when neighbours are
    /// at most this many seconds apart (0 = off) ...
    var similarMaxGap: Double = 60
    /// ... and each joined frame is within this feature-print distance of its neighbour and of the
    /// group's first frame. A first guess, between near-duplicate (0.08) and scene change (0.55).
    var similarMaxDistance: Double = 0.3

    // MARK: Ranking

    /// Frames scoring within this of the best are keep candidates (the strictness slider).
    var keepMargin: Double = 0.16
    /// Suggested best picks per burst: bursts of up to `smallBurstMax` frames, up to `mediumBurstMax`, larger.
    var keepersSmall: Int = 1
    var keepersMedium: Int = 2
    var keepersLarge: Int = 3
    var smallBurstMax: Int = 5
    var mediumBurstMax: Int = 20
    /// A second or third pick must still score within this of the best, or it is not suggested.
    var pickMaxDrop: Double = 0.5
    /// A frame is called soft only below this share of the pick's sharpness; above it, it is within what the
    /// measure varies between equally good frames, and is set aside as looking like the pick instead.
    var softMinRelative: Double = 0.7
    /// A frame this much sharper on the subject (its own pixels) than the pick is never set aside.
    var clearlySharper: Double = 1.15
    /// Feature-print distance below which a keep candidate is a near-duplicate of a better pick.
    var nearDuplicateDistance: Double = 0.08
    /// Keepers suggested per look within a burst: frames within `sameShotDistance` of a better keeper
    /// (the same moment) are capped at this many; frames that look different are not affected.
    var burstKeepCap: Int = 2
    var sameShotDistance: Double = 0.3
    /// Absolute floor: subject sharpness below this is unusable whatever the siblings look like.
    var unusableSharpness: Double = 0.004
    /// Frames this dark or bright on average are unusable.
    var unusableDarkLuma: Double = 0.03
    var unusableBrightLuma: Double = 0.97
    /// Motion blur: anisotropy above the burst median by more than this is penalised.
    var motionTolerance: Double = 0.10
    /// Clipped highlights in the subject above this fraction are penalised.
    var clippedTolerance: Double = 0.05
    /// Subject sharper than background by less than this ratio = "background in focus".
    var backgroundFocusRatio: Double = 0.8
    /// Penalise frames where no subject was found (centre fallback) when other frames of the burst have one.
    var noSubjectPenaltyEnabled: Bool = true
    var noSubjectPenalty: Double = 0.15

    // MARK: People (see CullPeople.swift; only when faces are found)

    /// Most score people factors can add (0.15 ≈ 23% of sharpness).
    var peopleWeight: Double = 0.15
    /// Share of that for the group term (people smiling with eyes open); the rest is "most flattering".
    var peopleGroupShare: Double = 0.6
    /// Group bursts (two or more people, GroupPeople.swift) use these instead of the group term above:
    /// everyone smiling with eyes open (and looking) adds `groupEveryoneWeight`, the share of people who are
    /// adds up to `groupShareWeight`, eyes / looks / smiles up to `groupSoftWeight` (less than one person of
    /// share). Tuned on synthetic cases (GroupPhotographerCasesTests): everyone good beats a frame up to
    /// about 10% sharper with one blink, for 2 to 20 people; a frame 25% softer or worse still loses.
    var groupEveryoneWeight: Double = 0.08
    var groupShareWeight: Double = 0.10
    var groupSoftWeight: Double = 0.005
    /// "Most flattering" = weighted mix of these.
    var peopleQualityWeight: Double = 0.4
    var peopleEyesWeight: Double = 0.3
    var peopleSmileWeight: Double = 0.2
    var peopleSharpnessWeight: Double = 0.1

    // MARK: Eyes (tie-breaker; see CullEye.swift)

    /// A closed eye costs this much score (about 18% of sharpness): it only decides between frames that are
    /// otherwise close. An uncertain eye costs nothing.
    var eyeClosedPenalty: Double = 0.12
    /// An open eye earns this much (a tie-break against uncertain frames).
    var eyeOpenBonus: Double = 0.03
    /// Blob looks like an open eye: contrast and roundness at least these, plus a catchlight ...
    var eyeOpenContrast: Double = 0.35
    var eyeOpenRoundness: Double = 0.6
    var eyeCatchlight: Double = 0.25
    /// ... or, without a catchlight, very dark and very round.
    var eyeDarkOpenContrast: Double = 0.5
    var eyeDarkOpenRoundness: Double = 0.75
    /// Pose (cats, dogs): an eye joint this confident with less contrast than this is closed.
    var eyeClosedContrast: Double = 0.12
    var eyePoseClosedConfidence: Double = 0.5
    /// Pose eye joints below this confidence are not used for head-locked zoom.
    var eyePoseMinConfidence: Double = 0.3
    /// People: landmark eye height / width.
    var faceOpenAspect: Double = 0.2
    var faceClosedAspect: Double = 0.1
    /// Burst-relative "closed" for blobs: same pose (feature-print distance at most this) ...
    var eyeSamePoseDistance: Double = 0.2
    /// ... at least this sharp relative to the open frame ...
    var eyeMinRelativeSharpness: Double = 0.6
    /// ... and no blob this dark within this distance (fraction of the subject box) of the open eye.
    var eyeMatchDistance: Double = 0.08
    var eyeReferenceContrast: Double = 0.2

    // MARK: Deliberate blur (see CullBlurJudge.swift)

    var blur = CullBlurConfig()

    // MARK: Subject kinds (see SubjectKind.swift)

    /// What decides person / animal / plant / landscape..., and the small per-kind ranking weights.
    var kinds = SubjectKindConfig()

    // MARK: Learned assessment models (see PhotoAssessors.swift)

    /// Burst culling: the learned aesthetic score only breaks ties between frames whose ranking score is
    /// within this of each other, and moves a frame by at most this much.
    var modelTieBreak: Double = 0.02

    // MARK: Analysis

    var workingSize: Int = 2048
    var frameMeasureSize: Int = 1024

    /// Builds a configuration from the three user-facing controls.
    /// - strictness 0...1 (default 0.5): higher keeps fewer frames.
    /// - keepersPerBurst: 0 = automatic (1 / 2 / 3 by burst size), otherwise a fixed count.
    /// - gapSensitivity 0...1 (default 0.5): higher splits bursts more readily.
    static func make(strictness: Double, keepersPerBurst: Int, gapSensitivity: Double, noSubjectPenalty: Bool = true,
                     similarWindow: Double = 60, similarThreshold: Double = 0.3) -> CullConfig {
        var config = CullConfig()
        config.similarMaxGap = max(0, similarWindow)
        config.similarMaxDistance = min(0.55, max(0.05, similarThreshold))
        config.noSubjectPenaltyEnabled = noSubjectPenalty
        let strict = min(1, max(0, strictness))
        config.keepMargin = 0.30 * (1 - strict) + 0.02
        if keepersPerBurst > 0 {
            config.keepersSmall = keepersPerBurst
            config.keepersMedium = keepersPerBurst
            config.keepersLarge = keepersPerBurst
            config.burstKeepCap = keepersPerBurst
        }
        let sensitivity = min(1, max(0, gapSensitivity))
        let scale = pow(2, (0.5 - sensitivity) * 2)  // 0.5 ... 2
        config.minBurstGap *= scale
        config.cadenceMultiplier *= scale
        config.firstIntervalMaxGap *= scale
        return config
    }
}

extension SettingsKey {
    static let cullStrictness = "cullStrictness"
    static let cullKeepersPerBurst = "cullKeepersPerBurst"
    static let cullGapSensitivity = "cullGapSensitivity"
    static let cullFolderBookmark = "cullFolderBookmark"
    /// Show "Delete rejects from card" (off by default).
    static let cullAllowCardDelete = "cullAllowCardDelete"
    /// Photos: mark keepers as Favorites when applying decisions (off by default).
    static let cullFavoriteKeepers = "cullFavoriteKeepers"
    /// Photos: let Photos download iCloud originals when an image is not on the device (off by default).
    static let cullAllowICloudDownload = "cullAllowICloudDownload"
    /// Photos, iOS 27+: write the decision as a star rating (keepers 1 star when unrated).
    static let cullWriteRating = "cullWriteRating"
    /// Applying picks: best of each burst 5 stars + Favorite, other keepers 4 stars (on by default).
    static let cullRatePicks = "cullRatePicks"
    /// Burst list: show bursts of a single photo (off by default).
    static let cullShowSingles = "cullShowSingles"
    /// Focus stacks: default choice (keep all, or stacked result + best source).
    static let cullStackOption = "cullStackOption"
    /// Penalise frames where no subject was found (on by default).
    static let cullNoSubjectPenalty = "cullNoSubjectPenalty"
    /// Review: re-centre zoom on each frame's eye / head (off by default).
    static let cullHeadLock = "cullHeadLock"
    /// Judge everything on the whole subject and penalise all motion blur (off by default).
    static let cullStrictSharpness = "cullStrictSharpness"
    /// Sharp head + blurred wings / limbs is intentional (on by default).
    static let cullWingBlurIntentional = "cullWingBlurIntentional"
    /// "Similar shots" window in seconds (0 = off) and distance threshold.
    static let cullSimilarWindow = "cullSimilarWindow"
    static let cullSimilarThreshold = "cullSimilarThreshold"
}

/// The user's culling preferences (UserDefaults, with defaults when unset).
enum CullPreferences {
    static func strictness(_ defaults: UserDefaults = .standard) -> Double {
        defaults.object(forKey: SettingsKey.cullStrictness) as? Double ?? 0.5
    }

    static func keepersPerBurst(_ defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: SettingsKey.cullKeepersPerBurst)
    }

    static func gapSensitivity(_ defaults: UserDefaults = .standard) -> Double {
        defaults.object(forKey: SettingsKey.cullGapSensitivity) as? Double ?? 0.5
    }

    static func config(_ defaults: UserDefaults = .standard) -> CullConfig {
        var config = CullConfig.make(strictness: strictness(defaults),
                        keepersPerBurst: keepersPerBurst(defaults),
                        gapSensitivity: gapSensitivity(defaults),
                        noSubjectPenalty: noSubjectPenalty(defaults),
                        similarWindow: similarWindow(defaults),
                        similarThreshold: similarThreshold(defaults))
        config.blur.strictSharpness = defaults.bool(forKey: SettingsKey.cullStrictSharpness)
        config.blur.wingBlurIntentional = defaults.object(forKey: SettingsKey.cullWingBlurIntentional) as? Bool ?? true
        return config
    }

    /// Seconds between neighbours for "Similar shots" (0 = off; default 60).
    static func similarWindow(_ defaults: UserDefaults = .standard) -> Double {
        defaults.object(forKey: SettingsKey.cullSimilarWindow) as? Double ?? 60
    }

    /// Feature-print distance for "Similar shots" (default 0.3; lower = stricter).
    static func similarThreshold(_ defaults: UserDefaults = .standard) -> Double {
        defaults.object(forKey: SettingsKey.cullSimilarThreshold) as? Double ?? 0.3
    }

    static func noSubjectPenalty(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: SettingsKey.cullNoSubjectPenalty) as? Bool ?? true
    }

    static func ratePicks(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: SettingsKey.cullRatePicks) as? Bool ?? true
    }

    static func showSingles(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: SettingsKey.cullShowSingles)
    }

    static func stackOption(_ defaults: UserDefaults = .standard) -> FocusStackOption {
        FocusStackOption(rawValue: defaults.string(forKey: SettingsKey.cullStackOption) ?? "") ?? .keepAll
    }

    static func allowICloudDownload(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: SettingsKey.cullAllowICloudDownload)
    }
}
