import Foundation

// The tips, as a table of rules. Each rule reads one camera's profile and, when its condition holds on
// enough photos, says what the photos show (with the user's own numbers), why it matters, what to try,
// and for camera features the words to search for in that camera's manual. Rule-based and on device: no
// network and no language model. Thresholds are first guesses, chosen to stay quiet unless a pattern is
// clear. Feature descriptions are written for this app (never copied from a manual).

/// What a rule found on one camera's profile.
struct LearnMeasure: Sendable {
    /// Photos the finding is based on (compared with the rule's minimum).
    var sample: Int
    /// The share the finding is about (0...1).
    var metric: Double
    /// How far past the threshold (0...1).
    var strength: Double
    var finding: String
    var evidence: [LearnEvidence] = []
    var chart: LearnChart?
    var examples: LearnExampleBucket?
}

struct LearnRule: Sendable {
    let id: String
    let topic: LearnTopic
    let kind: LearnTipKind
    /// The rule's name in lists and tests.
    let title: String
    /// The fewest photos a finding may rest on.
    let minSample: Int
    /// Only these camera families (nil: every camera).
    var families: Set<LearnCameraFamily>?
    /// nil when the condition does not hold.
    let measure: @Sendable (LearnCameraProfile) -> LearnMeasure?
    let why: @Sendable (LearnCameraProfile) -> String
    let tryThis: @Sendable (LearnCameraProfile) -> String
    var manual: @Sendable (LearnCameraFamily) -> String? = { _ in nil }

    func applies(to family: LearnCameraFamily) -> Bool { families?.contains(family) ?? true }
}

// MARK: - Helpers

private func share(_ part: Int, _ whole: Int) -> Double { LearnCameraProfile.share(part, whole) }

/// 0 at `threshold`, 1 at `full` (either direction).
private func strength(_ value: Double, from threshold: Double, to full: Double) -> Double {
    guard full != threshold else { return 1 }
    return min(1, max(0, (value - threshold) / (full - threshold)))
}

private func bar(_ label: String, _ part: Int, _ whole: Int) -> LearnEvidence {
    LearnEvidence(label: label, share: share(part, whole), detail: "\(LearnText.of(part, whole)) (\(LearnText.percent(share(part, whole))))")
}

private func shutterChart(_ values: [Int], title: String = "Shutter speeds", slowerThan edge: Double? = nil,
                          fasterThan fastEdge: Double? = nil) -> LearnChart {
    var highlighted: Set<Int> = []
    for index in values.indices {
        let upper = LearnBins.shutter[index]
        let lower = index == 0 ? 0 : LearnBins.shutter[index - 1]
        if let edge, lower >= edge * 0.98 { highlighted.insert(index) }
        if let fastEdge, upper <= fastEdge * 1.02 { highlighted.insert(index) }
    }
    return LearnChart(title: title, labels: LearnBins.shutterLabels, values: values, highlighted: highlighted)
}

private func isoChart(_ p: LearnCameraProfile, highlight: Set<Int>) -> LearnChart {
    LearnChart(title: "ISO", labels: LearnBins.isoLabels, values: p.iso, highlighted: highlight)
}

private func apertureChart(_ p: LearnCameraProfile, highlight: Set<Int> = []) -> LearnChart {
    LearnChart(title: "Apertures", labels: LearnBins.apertureLabels, values: p.aperture, highlighted: highlight)
}

private func hoursChart(_ p: LearnCameraProfile, highlight: ClosedRange<Int>) -> LearnChart {
    LearnChart(title: "Time of day (camera clock)", labels: (0..<24).map { String(format: "%02d", $0) }, values: p.hours,
               highlighted: Set(highlight))
}

private func focalChart(_ p: LearnCameraProfile, highlight: Set<Int> = []) -> LearnChart {
    LearnChart(title: "Focal length (35 mm equivalent)", labels: LearnBins.focalLabels, values: p.focal, highlighted: highlight)
}

private func burstChart(_ p: LearnCameraProfile, highlight: Set<Int> = []) -> LearnChart {
    LearnChart(title: "Burst lengths", labels: LearnBins.burstLabels, values: p.burstLengths, highlighted: highlight)
}

/// A typical Auto ISO ceiling to suggest for the sensor size.
private func isoCeiling(_ p: LearnCameraProfile) -> String {
    switch p.sensor {
    case .fullFrame?: return "ISO 12800"
    case .apsc?: return "ISO 6400"
    case .microFourThirds?: return "ISO 6400"
    default: return "the highest ISO whose noise you still accept"
    }
}

private func stabilisationNote(_ p: LearnCameraProfile) -> String {
    switch p.camera.family {
    case .omSystem, .sony, .ricohGR:
        return " Stabilisation steadies the camera, so you can go slower for still subjects, but it cannot freeze a moving bird."
    default:
        return " Stabilisation helps with your own movement, not with a moving subject."
    }
}

// MARK: - The rules

enum LearnRules {
    /// Cameras whose aperture can be set (phones and action cameras have a fixed one).
    static let adjustableAperture: Set<LearnCameraFamily> = [.omSystem, .ricohGR, .sony, .other]

    static let all: [LearnRule] = motion + exposure + focus + composition + light + features

    static func rule(_ id: String) -> LearnRule? { all.first { $0.id == id } }

    // MARK: Motion

    static let motion: [LearnRule] = [
        LearnRule(
            id: "motion.longLensSlow", topic: .motion, kind: .problem,
            title: "Slow shutter speeds at long focal lengths", minSample: 20,
            measure: { p in
                let n = p[.longLensSlowAnalyzed]
                let rate = share(p[.longLensSlowBlurred], n)
                guard rate >= 0.25 else { return nil }
                var evidence = [bar("Blurred at 1/250 s or slower", p[.longLensSlowBlurred], n)]
                if p[.longLensFastAnalyzed] > 0 {
                    evidence.append(bar("Blurred at 1/1000 s or faster", p[.longLensFastBlurred], p[.longLensFastAnalyzed]))
                }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(LearnText.of(p[.longLensSlowBlurred], n)) photos taken at 300 mm (35 mm equivalent) or longer and 1/250 s or slower look motion-blurred.",
                                    evidence: evidence, chart: shutterChart(p.shutter, slowerThan: 1.0 / 500),
                                    examples: .longLensSlowBlurred)
            },
            why: { p in "At long focal lengths every movement is magnified: a small bird's head or wings move a visible distance in 1/250 s." + stabilisationNote(p) },
            tryThis: { p in "For small birds, start at 1/1000–1/2000 s (faster for birds in flight). Let the ISO rise to keep that speed: use Auto ISO with an upper limit such as \(isoCeiling(p)). Some noise is easier to clean up than blur." },
            manual: { _ in "ISO" }),
        LearnRule(
            id: "motion.handheld", topic: .motion, kind: .problem,
            title: "Slower than 1 over the focal length", minSample: 20,
            measure: { p in
                let n = p[.belowReciprocalAnalyzed]
                let rate = share(p[.belowReciprocalBlurred], n)
                guard rate >= 0.3 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.3, to: 0.7),
                                    finding: "\(LearnText.of(p[.belowReciprocalBlurred], n)) photos taken slower than 1 over the focal length (for example slower than 1/400 s at 400 mm equivalent) look blurred.",
                                    evidence: [bar("Blurred below 1 / focal length", p[.belowReciprocalBlurred], n)],
                                    examples: .belowReciprocalBlurred)
            },
            why: { p in "1 over the focal length (in 35 mm terms) is the old rule of thumb for a sharp hand-held photo." + stabilisationNote(p) },
            tryThis: { _ in "Use a faster shutter speed, brace yourself against something, or switch on stabilisation. For a still subject with good stabilisation you can go slower; for anything that moves, the subject decides the speed." },
            manual: { _ in "Stabili" }),
        LearnRule(
            id: "motion.animalShutter", topic: .motion, kind: .problem,
            title: "Shutter speed for animals and birds", minSample: 30,
            measure: { p in
                let n = p[.animalFrames]
                let rate = share(p[.animalBlurred], n)
                guard rate >= 0.2, let median = LearnCameraProfile.medianBin(p.animalShutter),
                      LearnBins.shutter[median] > 1.0 / 800 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.2, to: 0.5),
                                    finding: "\(LearnText.of(p[.animalBlurred], n)) photos of animals and birds look blurred. Half of them were taken \(LearnBins.shutterLabels[median]) or slower.",
                                    evidence: [bar("Animals and birds blurred", p[.animalBlurred], n)],
                                    chart: shutterChart(p.animalShutter, title: "Shutter speeds for animals and birds", slowerThan: 1.0 / 500),
                                    examples: .animalBlurred)
            },
            why: { _ in "Birds twitch, preen and take off faster than people expect. A perched small bird often needs 1/1000 s to be sharp, one in flight 1/2000 s or more." },
            tryThis: { p in "Set the shutter speed yourself (S or M mode) and let Auto ISO follow, with an upper limit such as \(isoCeiling(p))." },
            manual: { _ in "Shutter Priority" }),
        LearnRule(
            id: "motion.fastStillSoft", topic: .focus, kind: .problem,
            title: "Soft even at fast shutter speeds", minSample: 20,
            measure: { p in
                let n = p[.longLensFastAnalyzed]
                let rate = share(p[.longLensFastBlurred], n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(LearnText.of(p[.longLensFastBlurred], n)) long-lens photos taken at 1/1000 s or faster still look soft.",
                                    evidence: [bar("Soft at 1/1000 s or faster", p[.longLensFastBlurred], n)])
            },
            why: { _ in "At 1/1000 s and faster, softness rarely comes from movement. More often focus landed just off the subject, or heat shimmer over warm ground or water blurred the air between you and the bird." },
            tryThis: { _ in "Check focus first: use a smaller focus area or subject detection, and keep focus tracking (continuous AF). On hot days, shoot early in the morning and get closer, so there is less warm air between you and the bird." },
            manual: { _ in "AF" }),
        LearnRule(
            id: "motion.overall", topic: .motion, kind: .problem,
            title: "Many photos with motion blur", minSample: 50,
            measure: { p in
                let n = p[.analyzed]
                let rate = share(p[.blurred], n)
                // Only when the specific long-lens and hand-held rules have too little to say.
                guard rate >= 0.25, p[.longLensSlowAnalyzed] < 20, p[.belowReciprocalAnalyzed] < 20 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(LearnText.of(p[.blurred], n)) photos Cull analyzed look motion-blurred.",
                                    evidence: [bar("Motion-blurred", p[.blurred], n)],
                                    chart: shutterChart(p.shutter, slowerThan: 1.0 / 125))
            },
            why: { _ in "Blur from movement cannot be fixed afterwards; noise from a higher ISO can be reduced." },
            tryThis: { _ in "Use a faster shutter speed for anything that moves: about 1/250 s for walking people, 1/500–1/1000 s for running children and pets, 1/1000 s or faster for birds." }),
        LearnRule(
            id: "motion.peopleIndoor", topic: .motion, kind: .problem,
            title: "People blurred at slow shutter speeds", minSample: 15,
            measure: { p in
                let n = p[.peopleSlowAnalyzed]
                let rate = share(p[.peopleSlowBlurred], n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(LearnText.of(p[.peopleSlowBlurred], n)) photos of people taken at 1/60 s or slower without flash look blurred.",
                                    evidence: [bar("Blurred at 1/60 s or slower", p[.peopleSlowBlurred], n)],
                                    examples: .peopleSlowBlurred)
            },
            why: { _ in "Indoors the camera often picks 1/30–1/60 s. That is enough for someone sitting still, not for children who move." },
            tryThis: { _ in "Use 1/125 s or faster for children (1/250 s when they run), open the aperture, and let the ISO go up. Light from a window or a flash bounced off the ceiling helps too." }),
        LearnRule(
            id: "motion.shutterPriorityAnimals", topic: .motion, kind: .feature,
            title: "Aperture priority for moving animals", minSample: 30,
            measure: { p in
                let n = p[.animalFrames]
                let aShare = share(p[.animalAperturePriority], n)
                let blur = share(p[.animalBlurred], n)
                guard aShare >= 0.6, blur >= 0.15 else { return nil }
                return LearnMeasure(sample: n, metric: blur, strength: strength(blur, from: 0.15, to: 0.4),
                                    finding: "You photograph animals and birds mostly in aperture priority (A): \(LearnText.of(p[.animalAperturePriority], n)). \(LearnText.percent(blur)) of them look blurred.",
                                    evidence: [bar("In A mode", p[.animalAperturePriority], n), bar("Blurred", p[.animalBlurred], n)])
            },
            why: { _ in "In aperture priority the camera picks the shutter speed. When the light drops under the mangroves it slows down without telling you." },
            tryThis: { p in "Try shutter priority (S), or M with Auto ISO: you fix the speed (1/1000 s or faster for small birds) and the ISO follows the light, up to a limit such as \(isoCeiling(p))." },
            manual: { _ in "Shutter Priority" }),
        LearnRule(
            id: "motion.fastWorks", topic: .motion, kind: .goingWell,
            title: "Fast shutter speeds keep birds sharp", minSample: 20,
            measure: { p in
                let n = p[.longLensFastAnalyzed]
                let rate = share(p[.longLensFastBlurred], n)
                guard rate <= 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 1 - rate,
                                    finding: "At 1/1000 s or faster with a long lens, only \(LearnText.percent(rate)) of your photos look blurred.",
                                    evidence: [bar("Blurred at 1/1000 s or faster", p[.longLensFastBlurred], n)],
                                    examples: .fastSharp)
            },
            why: { _ in "Your fast shutter speeds are working." },
            tryThis: { _ in "Keep it up. When the light allows, try 1/2000 s or faster for birds in flight." })
    ]

    // MARK: Exposure (and ISO, aperture)

    static let exposure: [LearnRule] = [
        LearnRule(
            id: "exposure.clippedNoComp", topic: .exposure, kind: .problem,
            title: "Clipped highlights without exposure compensation", minSample: 40,
            measure: { p in
                let n = p[.analyzed]
                let clipped = share(p[.clipped], n)
                guard clipped >= 0.1, p[.clipped] >= 8, share(p[.biasUsed], max(p[.withBias], 1)) < 0.05 else { return nil }
                return LearnMeasure(sample: n, metric: clipped, strength: strength(clipped, from: 0.1, to: 0.35),
                                    finding: "\(LearnText.of(p[.clipped], n)) analyzed photos have the brightest parts of the subject clipped to pure white, and you almost never use exposure compensation (\(LearnText.percent(share(p[.biasUsed], p[.withBias]))) of photos).",
                                    evidence: [bar("Subject clipped", p[.clipped], n), bar("Exposure compensation used", p[.biasUsed], p[.withBias])],
                                    examples: .clippedNoBias)
            },
            why: { _ in "Metering aims for an average brightness. A white bird against dark mangroves pulls it the wrong way, and feathers that clip to white have no detail left, even in RAW." },
            tryThis: { _ in "Dial in −0.7 to −1 EV for white or bright subjects, and turn on the highlight warning (blinking highlights) so you can see clipping before you shoot." },
            manual: { _ in "Exposure Compensation" }),
        LearnRule(
            id: "exposure.clippedDespiteComp", topic: .exposure, kind: .problem,
            title: "Still clipped with negative compensation", minSample: 40,
            measure: { p in
                let n = p[.clipped]
                let rate = share(p[.clippedWithNegativeBias], n)
                guard p[.analyzed] >= 40, rate >= 0.3, share(p[.clipped], p[.analyzed]) >= 0.1 else { return nil }
                return LearnMeasure(sample: p[.analyzed], metric: rate, strength: strength(rate, from: 0.3, to: 0.7),
                                    finding: "\(LearnText.of(p[.clippedWithNegativeBias], n)) photos with clipped highlights were already taken with negative exposure compensation.",
                                    evidence: [bar("Clipped despite −EV", p[.clippedWithNegativeBias], n)],
                                    examples: .clipped)
            },
            why: { _ in "When compensation is not enough, the metering mode is measuring the wrong part of the scene." },
            tryThis: { p in p.camera.family == .ricohGR
                ? "Try highlight-weighted metering: it protects the brightest areas for you."
                : "Try spot metering on the bright part of the subject (some cameras have a highlight-based spot option), or expose manually for the bird and let the background fall where it falls." },
            manual: { _ in "Metering" }),
        LearnRule(
            id: "exposure.patternClipped", topic: .exposure, kind: .feature,
            title: "One metering mode for every scene", minSample: 40,
            measure: { p in
                let n = p[.withMetering]
                let pattern = share(p.meteringCount(.pattern), n)
                let clipped = share(p[.clipped], p[.analyzed])
                guard p.camera.family != .iPhone, pattern >= 0.95, clipped >= 0.1, p[.analyzed] >= 20 else { return nil }
                return LearnMeasure(sample: n, metric: clipped, strength: strength(clipped, from: 0.1, to: 0.35),
                                    finding: "\(LearnText.percent(pattern)) of your photos use multi-zone metering, and \(LearnText.percent(clipped)) of analyzed photos have clipped highlights.",
                                    evidence: [bar("Multi-zone metering", p.meteringCount(.pattern), n), bar("Clipped highlights", p[.clipped], p[.analyzed])])
            },
            why: { _ in "Multi-zone metering is a good default, but it weighs the whole scene. For a bright subject on a dark background another mode can protect it." },
            tryThis: { p in p.camera.family == .ricohGR
                ? "Your GR offers highlight-weighted metering, which is made for exactly this."
                : "Try spot or center-weighted metering for bright birds, or keep multi-zone and use exposure compensation." },
            manual: { family in family == .ricohGR ? "Highlight-weighted" : "Metering" }),
        LearnRule(
            id: "exposure.onlyAuto", topic: .exposure, kind: .feature,
            title: "Only automatic exposure modes", minSample: 50,
            families: [.omSystem, .ricohGR, .sony, .other],
            measure: { p in
                let n = p[.withProgram]
                let auto = p.programCount(.program) + p.programCount(.auto) + p.programCount(.scene)
                let rate = share(auto, n)
                guard rate >= 0.95 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.95, to: 1),
                                    finding: "\(LearnText.percent(rate)) of your photos were taken in P, Auto or a scene mode.",
                                    evidence: [bar("P, Auto or scene", auto, n)])
            },
            why: { _ in "In P and Auto the camera balances shutter speed and aperture for an average scene. It does not know the bird is about to fly or that you want the background soft." },
            tryThis: { _ in "Try shutter priority (S) for moving subjects and aperture priority (A) for portraits and landscapes. You still get automatic exposure, with the one setting that matters fixed by you." },
            manual: { _ in "Priority" }),
        LearnRule(
            id: "exposure.compUsedWell", topic: .exposure, kind: .goingWell,
            title: "Exposure compensation used well", minSample: 40,
            measure: { p in
                let used = share(p[.biasUsed], p[.withBias])
                let clipped = share(p[.clipped], p[.analyzed])
                guard p[.analyzed] >= 40, used >= 0.1, clipped <= 0.05 else { return nil }
                return LearnMeasure(sample: p[.analyzed], metric: clipped, strength: used,
                                    finding: "You use exposure compensation in \(LearnText.percent(used)) of photos, and only \(LearnText.percent(clipped)) have clipped highlights.",
                                    evidence: [bar("Compensation used", p[.biasUsed], p[.withBias]), bar("Clipped highlights", p[.clipped], p[.analyzed])])
            },
            why: { _ in "Your exposures protect the highlights." },
            tryThis: { _ in "Keep watching the highlight warning on bright days." }),
        LearnRule(
            id: "exposure.baseISOInDim", topic: .exposure, kind: .problem,
            title: "Low ISO in dim light", minSample: 20,
            measure: { p in
                let n = p[.dimSlow]
                let rate = share(p[.dimBaseISO], n)
                guard rate >= 0.6 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.6, to: 1),
                                    finding: "In \(LearnText.of(p[.dimBaseISO], n)) photos taken at 1/30 s or slower, the ISO stayed at 200 or lower.",
                                    evidence: [bar("ISO 200 or lower at 1/30 s or slower", p[.dimBaseISO], n)],
                                    chart: isoChart(p, highlight: [0]), examples: .dimBaseISO)
            },
            why: { _ in "Keeping ISO low avoids noise, but in dim light it forces a slow shutter speed, and blur from movement cannot be fixed. Noise can be reduced afterwards." },
            tryThis: { p in "Unless the camera is on a tripod and nothing moves, raise the ISO or use Auto ISO with a minimum shutter speed. An upper limit such as \(isoCeiling(p)) is a good start." },
            manual: { _ in "ISO" }),
        LearnRule(
            id: "exposure.highISOSlowLens", topic: .exposure, kind: .feature,
            title: "Very high ISO with a slow lens", minSample: 20,
            measure: { p in
                let n = p[.iso6400]
                let rate = share(p[.highISOSlowLens], n)
                guard rate >= 0.7, share(n, p[.withISO]) >= 0.15 else { return nil }
                let stops = p.cropFactor.map { LearnSensorSize.noiseStops(cropFactor: $0) } ?? 0
                let sensor = stops >= 1 ? " On this camera's smaller sensor, ISO 6400 shows about as much noise as ISO \(Int(6400 * pow(2, stops.rounded()))) on full frame." : ""
                return LearnMeasure(sample: p[.withISO], metric: share(n, p[.withISO]), strength: strength(rate, from: 0.7, to: 1),
                                    finding: "\(LearnText.percent(share(n, p[.withISO]))) of your photos were taken at ISO 6400 or higher, nearly all at f/5.6 or narrower.\(sensor)",
                                    evidence: [bar("ISO 6400 or higher", n, p[.withISO]), bar("…of them at f/5.6 or narrower", p[.highISOSlowLens], n)],
                                    chart: isoChart(p, highlight: [5, 6, 7]), examples: .highISO)
            },
            why: { _ in "Long zooms are often f/5.6–f/6.3 at the long end, so the camera needs high ISO in shade. That is normal, but it costs fine feather detail." },
            tryThis: { _ in "Shoot RAW and use a modern noise reduction, look for birds in better light, or try a brighter lens or a fixed-length telephoto. Avoid underexposing: brightening a dark photo afterwards adds more noise than a higher ISO would have." }),
        LearnRule(
            id: "exposure.tooFastHighISO", topic: .exposure, kind: .problem,
            title: "Very fast shutter at high ISO", minSample: 30,
            measure: { p in
                let n = p[.withISO]
                let rate = share(p[.veryFastHighISO], n)
                guard rate >= 0.2 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.2, to: 0.5),
                                    finding: "\(LearnText.of(p[.veryFastHighISO], n)) photos were taken at 1/4000 s or faster and ISO 3200 or higher.",
                                    evidence: [bar("1/4000 s or faster at ISO 3200+", p[.veryFastHighISO], n)],
                                    chart: isoChart(p, highlight: [4, 5, 6, 7]))
            },
            why: { _ in "Going from 1/4000 s to 1/1000 s is two stops: the same photo at a quarter of the ISO, with less noise. 1/1000 s still freezes most perched birds." },
            tryThis: { _ in "Match the speed to the action: about 1/1000 s for perched birds, 1/2000–1/3200 s for birds in flight. In S or M with Auto ISO, set the slowest speed that freezes the subject." }),
        LearnRule(
            id: "exposure.highISOJPEG", topic: .exposure, kind: .feature,
            title: "High ISO in JPEG only", minSample: 50,
            families: [.omSystem, .ricohGR, .sony, .other, .dji],
            measure: { p in
                let n = p[.withISO]
                let high = share(p[.iso3200], n)
                guard high >= 0.3, p[.raw] == 0, p[.jpegOnly] > 0 else { return nil }
                return LearnMeasure(sample: n, metric: high, strength: strength(high, from: 0.3, to: 0.7),
                                    finding: "\(LearnText.percent(high)) of your photos are at ISO 3200 or higher, all saved as JPEG only.",
                                    evidence: [bar("ISO 3200 or higher", p[.iso3200], n)])
            },
            why: { _ in "The camera's JPEG noise reduction smooths away fine detail and cannot be undone. A RAW file keeps that choice for later, when better noise reduction can be used." },
            tryThis: { _ in "Try RAW (or RAW+JPEG for a while) for low-light days, and compare the results." },
            manual: { _ in "RAW" }),
        LearnRule(
            id: "exposure.highISOConfident", topic: .exposure, kind: .goingWell,
            title: "Raising the ISO instead of risking blur", minSample: 40,
            measure: { p in
                let high = share(p[.iso3200], p[.withISO])
                let blur = share(p[.blurred], p[.analyzed])
                guard p[.analyzed] >= 40, high >= 0.15, blur <= 0.1 else { return nil }
                return LearnMeasure(sample: p[.analyzed], metric: blur, strength: high,
                                    finding: "You go to ISO 3200 or higher when needed (\(LearnText.percent(high)) of photos), and only \(LearnText.percent(blur)) of analyzed photos look motion-blurred.",
                                    evidence: [bar("ISO 3200 or higher", p[.iso3200], p[.withISO]), bar("Motion-blurred", p[.blurred], p[.analyzed])])
            },
            why: { _ in "Choosing a little noise over blur is the right trade." },
            tryThis: { _ in "Keep going. A RAW workflow with modern noise reduction gets even more out of these photos." }),
        LearnRule(
            id: "exposure.alwaysWideOpen", topic: .exposure, kind: .feature,
            title: "Always at the widest aperture", minSample: 50,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[.fastLens]
                let rate = share(p[.fastLensWideOpen], n)
                guard rate >= 0.9 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.9, to: 1),
                                    finding: "With lenses of f/2.8 or brighter, \(LearnText.percent(rate)) of your photos were taken wide open.",
                                    evidence: [bar("Wide open", p[.fastLensWideOpen], n)], chart: apertureChart(p, highlight: [0, 1]))
            },
            why: { _ in "Wide open gives the softest background, but depth of field is very thin (one eye sharp, the other not; one person in a group sharp). Many lenses are also a little sharper one stop down." },
            tryThis: { _ in "When light allows, try one stop narrower (for example f/2.8 instead of f/2) for people, groups and close-ups, and compare." },
            manual: { _ in "Aperture" }),
        LearnRule(
            id: "exposure.openUpInDim", topic: .exposure, kind: .feature,
            title: "Not opening the aperture in dim light", minSample: 20,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[.fastLens]
                let count = p[.dimFastLensStoppedDown]
                let rate = share(count, n)
                guard count >= 15, rate >= 0.15 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.15, to: 0.4),
                                    finding: "\(LearnText.count(count)) photos were taken at ISO 3200 or higher and 1/60 s or slower without using the lens's widest aperture.",
                                    evidence: [bar("Dim light, not wide open", count, n)])
            },
            why: { _ in "Each stop wider lets in twice the light: half the ISO, or twice the shutter speed." },
            tryThis: { _ in "In dim light, open up first (aperture priority at the widest setting), then raise ISO." },
            manual: { _ in "Aperture" }),
        LearnRule(
            id: "exposure.apertureVariety", topic: .exposure, kind: .goingWell,
            title: "Aperture matched to the subject", minSample: 60,
            measure: { p in
                let n = p[.withAperture]
                let used = p.aperture.filter { share($0, n) >= 0.08 }.count
                guard used >= 4, share(p[.diffraction], n) < 0.03 else { return nil }
                return LearnMeasure(sample: n, metric: Double(used) / Double(LearnBins.aperture.count), strength: Double(used) / 6,
                                    finding: "You use \(used) different aperture ranges regularly, and rarely stop down far enough to lose sharpness to diffraction.",
                                    chart: apertureChart(p))
            },
            why: { _ in "Choosing the aperture for depth of field is a core skill." },
            tryThis: { _ in "Keep experimenting: wide for portraits and soft backgrounds, middle apertures for landscapes and groups." })
    ]

    // MARK: Focus

    static let focus: [LearnRule] = [
        LearnRule(
            id: "focus.diffraction", topic: .focus, kind: .problem,
            title: "Small apertures soften detail", minSample: 40,
            measure: { p in
                let n = p[.withAperture]
                let rate = share(p[.diffraction], n)
                guard rate >= 0.15, p[.diffraction] >= 10, let sensor = p.sensor else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.15, to: 0.5),
                                    finding: "\(LearnText.of(p[.diffraction], n)) photos were taken at \(LearnText.fNumber(sensor.diffractionFNumber)) or narrower, where the \(sensor.spoken) sensor starts to lose fine detail.",
                                    evidence: [bar("At \(LearnText.fNumber(sensor.diffractionFNumber)) or narrower", p[.diffraction], n)],
                                    chart: apertureChart(p), examples: .diffraction)
            },
            why: { p in "Very small apertures spread light (diffraction) and soften the whole photo. The smaller the sensor, the sooner it shows: about f/22 on full frame, f/16 on APS-C, f/11 on Micro Four Thirds\(p.camera.family == .iPhone || p.camera.family == .dji ? ", earlier on small sensors" : "")." },
            tryThis: { p in
                let sensor = p.sensor ?? .apsc
                return "For depth of field, stay around \(sensor.sweetSpot) on this camera. For more, focus a third of the way into the scene, or try focus bracketing if your camera has it."
            },
            manual: { _ in "Bracketing" }),
        LearnRule(
            id: "focus.smallSubjects", topic: .focus, kind: .problem,
            title: "Focus misses on small subjects", minSample: 20,
            measure: { p in
                let n = p[.tiny]
                let rate = share(p[.tinyMissedFocus], n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "In \(LearnText.of(p[.tinyMissedFocus], n)) photos where the subject is small in the frame, focus landed on the background instead.",
                                    evidence: [bar("Small subject, focus behind it", p[.tinyMissedFocus], n)],
                                    examples: .tinyMissedFocus)
            },
            why: { _ in "A small bird among branches gives the autofocus much more to grab than the bird itself. A large focus area picks the most contrasty thing, often the twigs behind." },
            tryThis: { p in
                switch p.camera.family {
                case .omSystem: return "Use a small AF target over the bird and turn on subject detection for birds. Back-button focus (AF on a rear button) lets you lock on and recompose."
                default: return "Use a single small focus point or zone over the bird, turn on animal or bird detection if your camera has it, and keep focus tracking. Back-button focus helps you hold focus on the bird."
                }
            },
            manual: { family in family == .omSystem ? "Subject Detection" : "AF" }),
        LearnRule(
            id: "focus.missedOverall", topic: .focus, kind: .problem,
            title: "Focus often behind the subject", minSample: 40,
            measure: { p in
                let n = p[.analyzed]
                let rate = share(p[.missedFocus], n)
                guard rate >= 0.15, share(p[.tinyMissedFocus], max(p[.tiny], 1)) < 0.25 || p[.tiny] < 20 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.15, to: 0.4),
                                    finding: "In \(LearnText.of(p[.missedFocus], n)) analyzed photos the background is sharper than the subject.",
                                    evidence: [bar("Background sharper than subject", p[.missedFocus], n)], examples: .missedFocus)
            },
            why: { _ in "When focus lands behind the subject, nothing afterwards can make the subject sharp." },
            tryThis: { _ in "Use continuous autofocus for anything that moves, a smaller focus area, and subject detection if your camera has it. Half-press (or the AF button) a moment before you shoot so focus can settle." },
            manual: { _ in "AF" }),
        LearnRule(
            id: "focus.goingWell", topic: .focus, kind: .goingWell,
            title: "Focus lands on the subject", minSample: 50,
            measure: { p in
                let n = p[.analyzed]
                let rate = share(p[.missedFocus], n)
                guard rate <= 0.05 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 1 - rate * 10,
                                    finding: "Focus missed the subject in only \(LearnText.percent(rate)) of analyzed photos.",
                                    evidence: [bar("Focus behind the subject", p[.missedFocus], n)])
            },
            why: { _ in "Your focusing technique works." },
            tryThis: { _ in "Try harder situations: birds in flight, or small birds deep in branches." }),
        LearnRule(
            id: "focus.snapFocus", topic: .focus, kind: .feature,
            title: "Snap Focus for street and family photos", minSample: 50,
            families: [.ricohGR],
            measure: { p in
                let n = p[.analyzed]
                let missed = share(p[.missedFocus], n)
                let people = share(p[.peopleFrames], n)
                guard missed >= 0.1 || people >= 0.3 else { return nil }
                return LearnMeasure(sample: n, metric: max(missed, people), strength: strength(max(missed, people), from: 0.1, to: 0.5),
                                    finding: "\(LearnText.percent(people)) of your GR photos show people, and focus missed the subject in \(LearnText.percent(missed)).",
                                    evidence: [bar("Photos with people", p[.peopleFrames], n), bar("Focus missed", p[.missedFocus], n)])
            },
            why: { _ in "Autofocus takes a moment, and in a crowd it may choose the wrong thing. The GR can skip it: with Snap Focus a full press in one go focuses at a distance you set in advance." },
            tryThis: { _ in "Set Snap Focus to about 2 m and use f/5.6–f/8 for depth of field. Everything from roughly 1.5 to 3 m is then sharp the instant you press." },
            manual: { _ in "Snap Focus" }),
        LearnRule(
            id: "focus.subjectDetection", topic: .focus, kind: .feature,
            title: "Subject detection for birds", minSample: 30,
            families: [.omSystem],
            measure: { p in
                let n = p[.animalFrames]
                let rate = share(p[.animalMissedFocus], n)
                guard rate >= 0.15 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.15, to: 0.4),
                                    finding: "Focus missed the bird or animal in \(LearnText.of(p[.animalMissedFocus], n)) photos.",
                                    evidence: [bar("Animal or bird, focus missed", p[.animalMissedFocus], n)])
            },
            why: { _ in "OM System bodies can find birds and their eyes in the frame and focus on them, even when they are small. The photo details do not say whether it was on, so this is only a pointer." },
            tryThis: { _ in "If it is not on, set subject detection to birds and use a medium-sized AF area around them; the camera then follows the bird within it." },
            manual: { _ in "Subject Detection" })
    ]

    // MARK: Composition (and people)

    static let composition: [LearnRule] = [
        LearnRule(
            id: "composition.tinySubject", topic: .composition, kind: .problem,
            title: "Subject very small in the frame", minSample: 30,
            measure: { p in
                let n = p[.subjectFound]
                let rate = share(p[.tiny], n)
                guard rate >= 0.35, share(p[.tinyLongLens], max(p[.tiny], 1)) < 0.7 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.35, to: 0.7),
                                    finding: "In \(LearnText.of(p[.tiny], n)) photos the subject covers less than 2% of the frame.",
                                    evidence: [bar("Subject under 2% of the frame", p[.tiny], n)],
                                    chart: focalChart(p), examples: .tiny)
            },
            why: { _ in "A small subject means heavy cropping, which throws away pixels, and it gives autofocus less to hold on to." },
            tryThis: { _ in "Zoom in further, or get closer: move slowly, stay low, and let birds come to you near water or feeders. Crop only as much as you need." }),
        LearnRule(
            id: "composition.tinyAtLongFocal", topic: .composition, kind: .feature,
            title: "Small subject even at long focal lengths", minSample: 30,
            measure: { p in
                let n = p[.tiny]
                let rate = share(p[.tinyLongLens], n)
                guard rate >= 0.7, share(p[.tiny], p[.subjectFound]) >= 0.3 else { return nil }
                let reach = p.maxFocal.map { " Your longest is about \(LearnText.millimetres($0)) (35 mm equivalent)." } ?? ""
                return LearnMeasure(sample: n, metric: share(p[.tiny], p[.subjectFound]), strength: strength(rate, from: 0.7, to: 1),
                                    finding: "\(LearnText.percent(share(p[.tiny], p[.subjectFound]))) of photos with a subject show it very small, most of them already at 300 mm equivalent or longer.\(reach)",
                                    evidence: [bar("Small subject at 300 mm or longer", p[.tinyLongLens], n)],
                                    chart: focalChart(p, highlight: [6, 7]), examples: .tiny)
            },
            why: { _ in "You are at the end of your lens: more reach has to come from getting closer or from a teleconverter." },
            tryThis: { p in
                let extra = p.camera.family == .omSystem ? " OM System bodies also offer a digital teleconverter (a 2× crop made in the camera, JPEG only)." : ""
                return "A 1.4× teleconverter adds reach for one stop of light (2× costs two stops). Fieldcraft often helps more: a hide, a quiet approach, or waiting where birds return.\(extra)"
            },
            manual: { family in family == .omSystem ? "Teleconverter" : nil }),
        LearnRule(
            id: "composition.cutOff", topic: .composition, kind: .problem,
            title: "Subject touching the frame edge", minSample: 30,
            measure: { p in
                let n = p[.subjectFound]
                let rate = share(p[.edgeTouch], n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.5),
                                    finding: "In \(LearnText.of(p[.edgeTouch], n)) photos the subject touches the edge of the frame.",
                                    evidence: [bar("Subject at the edge", p[.edgeTouch], n)], examples: .edgeTouch)
            },
            why: { _ in "A wing tip or tail cut by the edge is a common reason to reject an otherwise good frame." },
            tryThis: { _ in "Zoom out a little and crop later, and leave space in the direction the subject faces or moves." }),
        LearnRule(
            id: "composition.oneFocalRange", topic: .composition, kind: .feature,
            title: "Almost always one focal length", minSample: 100,
            families: [.omSystem, .sony, .other],
            measure: { p in
                let n = p[.withFocal]
                guard let top = p.focal.max(), let index = p.focal.firstIndex(of: top) else { return nil }
                let rate = share(top, n)
                guard rate >= 0.9 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.9, to: 1),
                                    finding: "\(LearnText.percent(rate)) of your photos are at \(LearnBins.focalLabels[index]) (35 mm equivalent).",
                                    chart: focalChart(p, highlight: [index]))
            },
            why: { _ in "Habits are good, but a different focal length changes the story: a wider view shows where the bird lives." },
            tryThis: { _ in "Now and then, take one wider photo of the habitat around your subject." }),
        LearnRule(
            id: "composition.subjectSizeGood", topic: .composition, kind: .goingWell,
            title: "Subjects fill the frame well", minSample: 40,
            measure: { p in
                let n = p[.subjectFound]
                let tiny = share(p[.tiny], n)
                let edge = share(p[.edgeTouch], n)
                guard tiny <= 0.1, edge <= 0.15 else { return nil }
                return LearnMeasure(sample: n, metric: tiny, strength: 1 - tiny * 5,
                                    finding: "Only \(LearnText.percent(tiny)) of your subjects are tiny in the frame, and \(LearnText.percent(edge)) touch the edge.",
                                    evidence: [bar("Subject tiny", p[.tiny], n), bar("Subject at the edge", p[.edgeTouch], n)])
            },
            why: { _ in "Getting close enough is half the battle in wildlife photography." },
            tryThis: { _ in "Keep it up; try leaving more space in front of moving subjects." }),
        LearnRule(
            id: "people.blinks", topic: .composition, kind: .problem,
            title: "Closed eyes in photos of people", minSample: 20,
            measure: { p in
                let n = p[.peopleFrames]
                let rate = share(p[.eyesClosed], n)
                guard rate >= 0.12 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.12, to: 0.3),
                                    finding: "In \(LearnText.of(p[.eyesClosed], n)) photos with people, eyes are closed.",
                                    evidence: [bar("Eyes closed", p[.eyesClosed], n)], examples: .eyesClosed)
            },
            why: { _ in "Everyone blinks every few seconds, and in a group someone almost always does." },
            tryThis: { _ in "Take a short burst of 3–5 frames for every group photo, and pick the one where everyone's eyes are open. Cull's people picks can find it for you." },
            manual: { _ in "Sequential" }),
        LearnRule(
            id: "people.goingWell", topic: .composition, kind: .goingWell,
            title: "Eyes open in people photos", minSample: 30,
            measure: { p in
                let n = p[.peopleFrames]
                let rate = share(p[.eyesClosed], n)
                guard rate <= 0.05 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 1 - rate * 10,
                                    finding: "Only \(LearnText.percent(rate)) of your photos of people have closed eyes.",
                                    evidence: [bar("Eyes closed", p[.eyesClosed], n)])
            },
            why: { _ in "Your timing with people is good." },
            tryThis: { _ in "Keep taking a couple of frames per moment." })
    ]

    // MARK: Light

    static let light: [LearnRule] = [
        LearnRule(
            id: "light.midday", topic: .light, kind: .problem,
            title: "Mostly in harsh midday light", minSample: 50,
            measure: { p in
                let n = p[.withHour]
                let rate = share(p[.midday], n)
                guard rate >= 0.5 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.5, to: 0.8),
                                    finding: "\(LearnText.of(p[.midday], n)) photos were taken between 11:00 and 15:00 (camera clock).",
                                    evidence: [bar("11:00–15:00", p[.midday], n)], chart: hoursChart(p, highlight: 11...14),
                                    examples: .midday)
            },
            why: { _ in "High sun gives hard shadows, squinting people and bright highlights on white feathers. Birds are also most active in the first hours after sunrise." },
            tryThis: { _ in "Try the first two hours after sunrise or the last two before sunset. At midday, look for open shade or bright overcast days." }),
        LearnRule(
            id: "light.goldenHours", topic: .light, kind: .goingWell,
            title: "Shooting in soft early and late light", minSample: 50,
            measure: { p in
                let n = p[.withHour]
                let rate = share(p[.goldenHours], n)
                guard rate >= 0.4 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.4, to: 0.7),
                                    finding: "\(LearnText.percent(rate)) of your photos were taken in the early morning or evening.",
                                    evidence: [bar("05:00–09:00 or 17:00–21:00", p[.goldenHours], n)], chart: hoursChart(p, highlight: 5...8))
            },
            why: { _ in "Low, warm light flatters feathers and faces, and wildlife is most active then." },
            tryThis: { _ in "Keep it up. Try backlit birds against the low sun for rim light." }),
        LearnRule(
            id: "light.directFlashPeople", topic: .light, kind: .feature,
            title: "Flash fired straight at people", minSample: 20,
            families: [.iPhone, .ricohGR, .omSystem, .sony, .other],
            measure: { p in
                let n = p[.peopleFrames]
                let rate = share(p[.peopleFlash], n)
                guard rate >= 0.3 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.3, to: 0.7),
                                    finding: "The flash fired in \(LearnText.of(p[.peopleFlash], n)) photos with people.",
                                    evidence: [bar("Flash fired", p[.peopleFlash], n)])
            },
            why: { _ in "A small flash pointed straight at faces gives flat light, shiny skin and dark backgrounds." },
            tryThis: { _ in "Where you can, raise the ISO and use the light that is there, or bounce an external flash off a white ceiling or wall." }),
        LearnRule(
            id: "light.artificialJPEG", topic: .light, kind: .feature,
            title: "Evening indoor light in JPEG", minSample: 40,
            families: [.omSystem, .ricohGR, .sony, .other],
            measure: { p in
                let n = p[.withHour]
                let rate = share(p[.artificialLightJPEG], n)
                guard rate >= 0.2, p[.whiteBalanceManual] == 0 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.2, to: 0.5),
                                    finding: "\(LearnText.of(p[.artificialLightJPEG], n)) photos were taken in the evening at ISO 1600 or higher, as JPEG with automatic white balance.",
                                    evidence: [bar("Evening, high ISO, JPEG", p[.artificialLightJPEG], n)])
            },
            why: { _ in "Under lamps, automatic white balance often leaves photos orange or green, and a JPEG has little room to correct it." },
            tryThis: { _ in "Set a custom white balance from something white under that light, or shoot RAW so you can set it afterwards." },
            manual: { _ in "White Balance" })
    ]

    // MARK: Camera features

    static let features: [LearnRule] = [
        LearnRule(
            id: "features.noRAW", topic: .features, kind: .feature,
            title: "Never shooting RAW", minSample: 100,
            families: [.omSystem, .ricohGR, .sony, .other],
            measure: { p in
                let n = p[.raw] + p[.jpegOnly]
                guard n >= 100, p[.raw] == 0, share(p[.clipped] + p[.iso3200], max(p.photos, 1)) >= 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: 0, strength: 0.5,
                                    finding: "All \(LearnText.photos(n)) were saved as JPEG or HEIF only, including high-ISO and high-contrast scenes.",
                                    evidence: [bar("JPEG only", p[.jpegOnly], n)])
            },
            why: { _ in "A RAW file keeps more highlight and shadow detail and lets you set white balance and noise reduction afterwards." },
            tryThis: { _ in "Try RAW+JPEG for a few outings: keep the JPEG for quick sharing and use the RAW for the keepers. This app pairs them for you when importing." },
            manual: { _ in "RAW" }),
        LearnRule(
            id: "features.rawPlusJPEG", topic: .features, kind: .feature,
            title: "Always RAW+JPEG", minSample: 200,
            measure: { p in
                let n = p[.raw] + p[.jpegOnly]
                let rate = share(p[.rawPlusJPEG], n)
                guard rate >= 0.9 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.9, to: 1),
                                    finding: "\(LearnText.percent(rate)) of your photos were saved as both RAW and JPEG.",
                                    evidence: [bar("RAW+JPEG", p[.rawPlusJPEG], n)])
            },
            why: { _ in "Two files per shot fill cards and storage faster and give you twice the files to sort, especially with long bursts." },
            tryThis: { _ in "If you edit the RAW of your keepers anyway, try RAW only for bird bursts; if you rarely edit, JPEG only. RAW+JPEG is still handy for travel days when you share straight away." },
            manual: { _ in "RAW" }),
        LearnRule(
            id: "features.noBursts", topic: .features, kind: .feature,
            title: "No bursts for action", minSample: 50,
            measure: { p in
                let n = p[.animalFrames]
                let rate = share(p[.animalInBursts], n)
                guard rate < 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 1 - rate * 10,
                                    finding: "Only \(LearnText.percent(rate)) of your animal and bird photos are part of a burst.",
                                    evidence: [bar("In a burst", p[.animalInBursts], n)])
            },
            why: { _ in "A wing beat or a head turn lasts a fraction of a second. A short burst gives you several chances at the best moment and the sharpest frame." },
            tryThis: { _ in "Use continuous shooting for action, in short bursts of a second or two. Cull then picks the best frame of each burst for you." },
            manual: { family in family == .omSystem ? "Sequential" : "Continuous" }),
        LearnRule(
            id: "features.longBurstsLowKeep", topic: .features, kind: .problem,
            title: "Very long bursts, few keepers", minSample: 50,
            measure: { p in
                let n = p[.longBurstDecided]
                let rate = share(p[.longBurstKept], n)
                guard p[.longBursts] >= 5, rate <= 0.05 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 1 - rate * 20,
                                    finding: "You took \(LearnText.count(p[.longBursts])) bursts of 20 frames or more (the longest \(p.maxBurst)), and kept \(LearnText.of(p[.longBurstKept], n)) of the frames you reviewed.",
                                    evidence: [bar("Kept from long bursts", p[.longBurstKept], n)], chart: burstChart(p, highlight: [3, 4]))
            },
            why: { _ in "Long bursts of a perched bird give dozens of near-identical frames: more to sort, more storage, and the shot you wanted is often the take-off you missed while the buffer was full." },
            tryThis: { p in p.camera.family == .omSystem
                ? "Use shorter bursts, or a lower frame rate for perched birds. For take-offs, Pro Capture keeps frames from just before you fully press, so you can wait for the moment instead of holding the button."
                : "Use shorter bursts or a lower frame rate for perched birds, and save the long, fast bursts for take-offs and flight." },
            manual: { family in family == .omSystem ? "Pro Capture" : "Continuous" }),
        LearnRule(
            id: "features.proCapture", topic: .features, kind: .feature,
            title: "Pro Capture for take-offs", minSample: 50,
            families: [.omSystem],
            measure: { p in
                let n = p[.animalFrames]
                let bursty = share(p[.animalInBursts], n)
                guard bursty >= 0.3, p[.bursts] >= 10 else { return nil }
                return LearnMeasure(sample: n, metric: bursty, strength: 0.3,
                                    finding: "\(LearnText.percent(bursty)) of your animal and bird photos are in bursts (\(LearnText.count(p[.bursts])) bursts in all).",
                                    evidence: [bar("Animal photos in bursts", p[.animalInBursts], n)], chart: burstChart(p))
            },
            why: { _ in "Your reaction time is longer than a take-off. Pro Capture starts recording while you half-press and keeps a set number of frames from before the full press. The photo details do not show whether you use it." },
            tryThis: { _ in "If you don't use it yet, set Pro Capture with a few pre-capture frames, half-press on a perched bird and press fully when it leaves." },
            manual: { _ in "Pro Capture" }),
        LearnRule(
            id: "features.neverBracketed", topic: .features, kind: .feature,
            title: "Never bracketing high-contrast scenes", minSample: 300,
            families: [.omSystem, .ricohGR, .sony, .other],
            measure: { p in
                let clipped = share(p[.clipped], p[.analyzed])
                guard p.photos >= 300, p[.bracketed] == 0, clipped >= 0.1, p[.analyzed] >= 40 else { return nil }
                return LearnMeasure(sample: p.photos, metric: clipped, strength: 0.3,
                                    finding: "None of your \(LearnText.photos(p.photos)) is marked as bracketed, and \(LearnText.percent(clipped)) of analyzed photos have clipped highlights.",
                                    evidence: [bar("Clipped highlights", p[.clipped], p[.analyzed])])
            },
            why: { _ in "For still scenes brighter than the sensor can hold (a sunrise over the water), a few frames at different exposures can be merged later." },
            tryThis: { _ in "For landscapes with bright sky, try exposure bracketing (3 frames, 1–2 EV apart) and merge them later. Not for moving birds." },
            manual: { _ in "Bracketing" }),
        LearnRule(
            id: "features.electronicShutter", topic: .features, kind: .feature,
            title: "Stopping at the mechanical shutter's limit", minSample: 50,
            families: [.omSystem, .sony, .other],
            measure: { p in
                let n = p[.withExposure]
                guard p[.atMechanicalMax] >= 10, p[.electronicRange] == 0 else { return nil }
                return LearnMeasure(sample: n, metric: share(p[.atMechanicalMax], n), strength: 0.4,
                                    finding: "\(LearnText.count(p[.atMechanicalMax])) photos were taken at exactly 1/8000 s, and none faster.",
                                    evidence: [bar("At 1/8000 s", p[.atMechanicalMax], n)])
            },
            why: { _ in "1/8000 s is the usual limit of a mechanical shutter. In bright sun with a wide aperture, a camera stuck there overexposes. Most mirrorless bodies offer a faster, silent electronic shutter." },
            tryThis: { _ in "Try the electronic (silent) shutter in bright light. It can bend fast-moving subjects and flicker under some lamps, so check the results." },
            manual: { family in family == .omSystem ? "Silent" : "Electronic" }),
        LearnRule(
            id: "features.longExposureModes", topic: .features, kind: .feature,
            title: "Long-exposure modes not tried", minSample: 300,
            families: [.omSystem],
            measure: { p in
                guard p.photos >= 300, p[.longExposures] == 0 else { return nil }
                return LearnMeasure(sample: p.photos, metric: 0, strength: 0.2,
                                    finding: "None of your \(LearnText.photos(p.photos)) has an exposure of 1 second or longer.")
            },
            why: { _ in "OM System bodies have computational long-exposure modes: Live ND blends frames to smooth water as an ND filter would, and Live Composite builds star trails and light paintings while you watch." },
            tryThis: { _ in "On a calm evening, try Live ND on moving water from a tripod or steady rail." },
            manual: { _ in "Live ND" }),
        LearnRule(
            id: "features.ndFilter", topic: .features, kind: .feature,
            title: "The GR's built-in ND filter", minSample: 50,
            families: [.ricohGR],
            measure: { p in
                let n = p[.withExposure]
                let fast = p.shutter[0]
                guard fast >= 20, share(fast, n) >= 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: share(fast, n), strength: 0.3,
                                    finding: "\(LearnText.of(fast, n)) GR photos were taken at 1/4000 s or faster.",
                                    evidence: [bar("1/4000 s or faster", fast, n)], chart: shutterChart(p.shutter, fasterThan: 1.0 / 4000))
            },
            why: { _ in "In bright sun at wide apertures, the shutter runs out of speed. Recent GR models have a built-in ND filter that cuts the light so you can keep the aperture open." },
            tryThis: { _ in "Turn the ND filter on for bright beaches and snow, or to blur water with a slower shutter speed." },
            manual: { _ in "ND" }),
        LearnRule(
            id: "features.noVideo", topic: .features, kind: .feature,
            title: "No video from this camera", minSample: 100,
            families: [.omSystem, .ricohGR, .sony, .dji, .other],
            measure: { p in
                guard p.photosInApp >= 100, p.videos == 0 else { return nil }
                return LearnMeasure(sample: p.photosInApp, metric: 0, strength: 0.1,
                                    finding: "Of the \(LearnText.photos(p.photosInApp)) from this camera kept in this app, none is a video.")
            },
            why: { _ in "A few seconds of video catch what a still cannot: a bird's song, a display, a child's laugh." },
            tryThis: { _ in "Next time a bird sings or displays, switch to video for 10 seconds. Shorter clips are easier to keep." },
            manual: { _ in "Movie" }),
        LearnRule(
            id: "features.digitalZoom", topic: .features, kind: .problem,
            title: "Digital zoom", minSample: 30,
            families: [.iPhone, .dji, .other],
            measure: { p in
                let n = p.photos
                let rate = share(p[.digitalZoomed], n)
                guard rate >= 0.2 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.2, to: 0.5),
                                    finding: "\(LearnText.of(p[.digitalZoomed], n)) photos used digital zoom.",
                                    evidence: [bar("Digital zoom", p[.digitalZoomed], n)])
            },
            why: { _ in "Digital zoom enlarges part of the image: it adds no detail, and you can crop just as well later, with more choice." },
            tryThis: { _ in "Use the zoom steps that switch to another lens (for example 2× or 3× on many iPhones), step closer, or shoot wider and crop afterwards." })
    ]
}
