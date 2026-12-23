import Foundation

// The coaching loop: one skill to work on this week with a drill for the next outing, a before/after check
// from your own later photos, a skills map over time, and a short recap of your latest outing. Pure apart
// from `LearnCoachStore`'s file. Numbers always say how many photos they rest on; too few says so.

/// A number the coach tracks over time (a share; lower is better for all of them).
enum LearnMetric: String, Codable, CaseIterable, Sendable {
    case longLensBlur, animalBlur, overallBlur, missedFocus, clipped, tiny, midday, eyesClosed

    var title: String {
        switch self {
        case .longLensBlur: return "Blurred frames at long focal lengths"
        case .animalBlur: return "Blurred photos of birds and animals"
        case .overallBlur: return "Motion-blurred photos"
        case .missedFocus: return "Focus behind the subject"
        case .clipped: return "Clipped highlights"
        case .tiny: return "Subject tiny in the frame"
        case .midday: return "Photos in harsh midday light"
        case .eyesClosed: return "Closed eyes in people photos"
        }
    }

    var numerator: LearnCount {
        switch self {
        case .longLensBlur: return .longLensBlurred
        case .animalBlur: return .animalBlurred
        case .overallBlur: return .blurred
        case .missedFocus: return .missedFocus
        case .clipped: return .clipped
        case .tiny: return .tiny
        case .midday: return .midday
        case .eyesClosed: return .eyesClosed
        }
    }

    var denominator: LearnCount {
        switch self {
        case .longLensBlur: return .longLensAnalyzed
        case .animalBlur: return .animalFrames
        case .overallBlur, .missedFocus, .clipped: return .analyzed
        case .tiny: return .subjectFound
        case .midday: return .withHour
        case .eyesClosed: return .peopleFrames
        }
    }

    /// The fewest photos a comparison may rest on, on each side.
    var minSample: Int { 30 }

    /// (part, whole) from summed counts.
    func counts(_ counts: [String: Int]) -> (part: Int, whole: Int) {
        (counts[numerator.rawValue] ?? 0, counts[denominator.rawValue] ?? 0)
    }

    func counts(_ profile: LearnCameraProfile) -> (part: Int, whole: Int) {
        (profile[numerator], profile[denominator])
    }
}

/// Something concrete to do on the next outing.
struct LearnDrill: Identifiable, Equatable, Sendable {
    var id: String
    var topic: LearnTopic
    var metric: LearnMetric
    /// "Freeze small birds".
    var title: String
    /// The tips it answers.
    var rules: Set<String>
    /// The situation a camera guide can show a setup for (`LearnGuideHook`).
    var situation: String

    /// The drill's steps, with numbers for this camera.
    func steps(for profile: LearnCameraProfile?) -> String {
        let ceiling: String
        switch profile?.sensor {
        case .fullFrame?: ceiling = "12800"
        default: ceiling = "6400"
        }
        switch id {
        case "freeze-birds":
            return "Shoot 30 frames of perched birds at 1/1000 s or faster, in S or M with Auto ISO capped at \(ceiling). On white birds, try exposure compensation −0.7."
        case "focus-small":
            return "Use the smallest AF area (or bird detection) on 30 frames of small birds in branches. Half-press and let focus settle on the eye before each burst."
        case "protect-highlights":
            return "Turn on the highlight warning. On every bright or white subject, dial −0.7 EV, check the warning, and take one more at −1 EV."
        case "fill-frame":
            return "On your next 30 subjects, get closer before you shoot: move slowly, stay low, wait for the bird to come to you. Crop only as much as you need."
        case "golden-light":
            return "Go out in the first two hours after sunrise or the last two before sunset at least once this week, and shoot the same place you usually go at midday."
        case "short-bursts":
            return "For people and groups, take bursts of 3–5 frames for every moment instead of single shots, then let Cull pick the open eyes."
        default:
            return "Pick one subject and shoot 30 frames with this in mind."
        }
    }
}

/// The focus you are working on.
struct LearnFocus: Codable, Equatable, Sendable {
    var drillID: String
    var cameraKey: String
    var cameraName: String
    var started: Date
    /// The metric over every photo before you started.
    var baselinePart: Int
    var baselineWhole: Int

    var baseline: Double { LearnCameraProfile.share(baselinePart, baselineWhole) }
}

/// Before and after a focus started.
struct LearnProgress: Equatable, Sendable {
    enum Verdict: String, Sendable { case better, same, worse, notEnough }

    var metric: LearnMetric
    var before: Double
    var beforeSample: Int
    var after: Double?
    var afterSample: Int
    var verdict: Verdict

    /// "Blurred frames at long focal lengths: 31% → 12% over 140 photos."
    var text: String {
        guard let after, verdict != .notEnough else {
            if afterSample >= metric.minSample {
                return "Not enough photos from before you started to compare (\(LearnText.photos(beforeSample)))."
            }
            return "Not enough photos yet: \(afterSample) of the \(metric.minSample) needed since you started. Keep shooting."
        }
        return "\(metric.title): \(LearnText.percent(before)) → \(LearnText.percent(after)) over \(LearnText.photos(afterSample))."
    }

    var verdictText: String {
        switch verdict {
        case .better: return "Better than before."
        case .same: return "About the same as before."
        case .worse: return "Not better yet. Look at the examples and try the drill again."
        case .notEnough: return ""
        }
    }
}

/// One topic on the skills map.
struct LearnSkillTrend: Identifiable, Equatable, Sendable {
    enum Trend: String, Sendable { case improving, steady, slipping, notEnough }

    var topic: LearnTopic
    var metric: LearnMetric?
    /// Last 4 weeks, and the weeks before.
    var recent: Double?
    var recentSample: Int
    var earlier: Double?
    var earlierSample: Int
    var trend: Trend

    var id: LearnTopic { topic }
}

/// A short look at the latest outing.
struct LearnRecap: Equatable, Sendable {
    var day: String
    var photos: Int
    var wentWell: [String]
    var tryNext: String?
    var drillID: String?
}

/// Link from a drill to a camera's setup for that situation (camera guides, when they are in the app).
enum LearnGuideHook {
    /// Returns a title such as "Setup for perched birds on the OM-1" when a guide covers the situation.
    nonisolated(unsafe) static var setupTitle: ((_ cameraKey: String, _ situation: String) -> String?)?
}

enum LearnCoach {
    static let drills: [LearnDrill] = [
        LearnDrill(id: "freeze-birds", topic: .motion, metric: .longLensBlur, title: "Freeze small birds",
                   rules: ["motion.longLensSlow", "motion.animalShutter", "motion.handheld", "motion.overall",
                           "motion.shutterPriorityAnimals", "exposure.baseISOInDim"], situation: "perched-birds"),
        LearnDrill(id: "focus-small", topic: .focus, metric: .missedFocus, title: "Focus on small subjects",
                   rules: ["focus.smallSubjects", "focus.missedOverall", "focus.subjectDetection", "motion.fastStillSoft"],
                   situation: "birds-in-branches"),
        LearnDrill(id: "protect-highlights", topic: .exposure, metric: .clipped, title: "Keep detail in white feathers",
                   rules: ["exposure.clippedNoComp", "exposure.clippedDespiteComp", "exposure.patternClipped"],
                   situation: "white-birds"),
        LearnDrill(id: "fill-frame", topic: .composition, metric: .tiny, title: "Fill more of the frame",
                   rules: ["composition.tinySubject", "composition.tinyAtLongFocal", "composition.cutOff"], situation: "small-birds-far"),
        LearnDrill(id: "golden-light", topic: .light, metric: .midday, title: "Shoot in softer light",
                   rules: ["light.midday"], situation: "early-light"),
        LearnDrill(id: "short-bursts", topic: .composition, metric: .eyesClosed, title: "No more closed eyes",
                   rules: ["people.blinks", "motion.peopleIndoor"], situation: "family-groups")
    ]

    static func drill(_ id: String) -> LearnDrill? { drills.first { $0.id == id } }

    /// This week's focus: the first tip (in your personal order) that a drill answers. When none does, the drill
    /// for the goal you named, if the photos say anything about it. nil when nothing fits yet.
    static func chooseDrill(_ tips: [LearnPersonalTip], answers: LearnAnswers,
                            profile: LearnProfile) -> (drill: LearnDrill, camera: LearnCamera)? {
        for personal in tips where personal.tip.kind != .goingWell {
            if let drill = drills.first(where: { $0.rules.contains(personal.tip.ruleID) }) {
                return (drill, personal.tip.camera)
            }
        }
        if let goal = answers.goal, let drill = drills.first(where: { $0.topic == goal }),
           let camera = profile.sortedCameras.first(where: { drill.metric.counts($0).whole >= drill.metric.minSample }) {
            return (drill, camera.camera)
        }
        return nil
    }

    /// Starts a focus: the metric over every photo read so far is the "before".
    static func start(_ drill: LearnDrill, camera: LearnCamera, profile: LearnProfile, now: Date) -> LearnFocus {
        let counts: (part: Int, whole: Int) = profile.camera(camera.key).map { drill.metric.counts($0) } ?? (part: 0, whole: 0)
        return LearnFocus(drillID: drill.id, cameraKey: camera.key, cameraName: camera.name, started: now,
                          baselinePart: counts.part, baselineWhole: counts.whole)
    }

    /// Before (when the focus started) against photos taken from the day it started.
    static func progress(_ focus: LearnFocus, profile: LearnProfile) -> LearnProgress? {
        guard let drill = drill(focus.drillID) else { return nil }
        let startKey = LearnTimeline.dayKey(focus.started)
        let after = LearnTimeline.sum(profile, camera: focus.cameraKey) { $0 >= startKey }
        let counts = drill.metric.counts(after)
        let enough = counts.whole >= drill.metric.minSample && focus.baselineWhole >= drill.metric.minSample
        guard enough else {
            return LearnProgress(metric: drill.metric, before: focus.baseline, beforeSample: focus.baselineWhole, after: nil,
                                 afterSample: counts.whole, verdict: .notEnough)
        }
        let rate = LearnCameraProfile.share(counts.part, counts.whole)
        let verdict: LearnProgress.Verdict
        // A change under 5 points (or a fifth of the start) is within what chance alone gives.
        let margin = max(0.05, focus.baseline * 0.2)
        if rate <= focus.baseline - margin { verdict = .better }
        else if rate >= focus.baseline + margin { verdict = .worse }
        else { verdict = .same }
        return LearnProgress(metric: drill.metric, before: focus.baseline, beforeSample: focus.baselineWhole, after: rate,
                             afterSample: counts.whole, verdict: verdict)
    }

    /// The metric each topic is mapped by (Camera features has none over time).
    static func metric(for topic: LearnTopic) -> LearnMetric? {
        switch topic {
        case .exposure: return .clipped
        case .focus: return .missedFocus
        case .motion: return .overallBlur
        case .light: return .midday
        case .composition: return .tiny
        case .features: return nil
        }
    }

    /// Each topic's last 4 weeks against the weeks before, strengths (lowest share) first; topics without
    /// enough photos last.
    static func trends(_ profile: LearnProfile, now: Date) -> [LearnSkillTrend] {
        let cutoff = LearnTimeline.weekKey(now.addingTimeInterval(-27 * 86_400))
        let recentCounts = LearnTimeline.sum(profile, weeks: true) { $0 >= cutoff }
        let earlierCounts = LearnTimeline.sum(profile, weeks: true) { $0 < cutoff }
        let result = LearnTopic.allCases.map { topic -> LearnSkillTrend in
            guard let metric = metric(for: topic) else {
                return LearnSkillTrend(topic: topic, metric: nil, recent: nil, recentSample: 0, earlier: nil, earlierSample: 0,
                                       trend: .notEnough)
            }
            let recent = metric.counts(recentCounts)
            let earlier = metric.counts(earlierCounts)
            let recentRate = recent.whole >= metric.minSample ? LearnCameraProfile.share(recent.part, recent.whole) : nil
            let earlierRate = earlier.whole >= metric.minSample ? LearnCameraProfile.share(earlier.part, earlier.whole) : nil
            var trend = LearnSkillTrend.Trend.notEnough
            if let recentRate, let earlierRate {
                let margin = max(0.05, earlierRate * 0.2)
                trend = recentRate <= earlierRate - margin ? .improving : (recentRate >= earlierRate + margin ? .slipping : .steady)
            }
            return LearnSkillTrend(topic: topic, metric: metric, recent: recentRate, recentSample: recent.whole,
                                   earlier: earlierRate, earlierSample: earlier.whole, trend: trend)
        }
        return result.sorted { lhs, rhs in
            switch (lhs.recent, rhs.recent) {
            case let (l?, r?): return l != r ? l < r : lhs.topic.rawValue < rhs.topic.rawValue
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return LearnTopic.allCases.firstIndex(of: lhs.topic)! < LearnTopic.allCases.firstIndex(of: rhs.topic)!
            }
        }
    }

    /// The latest day with at least `minPhotos` photos: up to three things that went better than your usual,
    /// and one thing to try next time (the metric furthest above your usual, with its drill).
    /// "Clipped highlights: 20%, your usual is 8%. Next time: protect highlights." Every metric title is a
    /// noun phrase (singular or plural), so it reads as a label with a colon rather than with "was" or "were".
    /// The lines carry no photo count: the card says it once, above them.
    static func recapTryNext(_ metric: LearnMetric, today: Double, usual: Double, drill: String) -> String {
        "\(metric.title): \(LearnText.percent(today)), your usual is \(LearnText.percent(usual)). Next time: \(drill.lowercased())."
    }

    /// The recap's line when nothing went better than usual.
    static let nothingStoodOut = "Nothing stood out from your usual numbers this time."

    /// - Parameter onlyDays: when given, only these days (day keys) can be the outing (the photos just culled
    ///   or imported); nil: any day.
    static func recap(_ profile: LearnProfile, minPhotos: Int = 20, onlyDays: Set<String>? = nil,
                      locale: Locale = Locale(identifier: "en_US")) -> LearnRecap? {
        var allDays = Set(profile.cameras.flatMap { ($0.days ?? [:]).keys })
        if let onlyDays { allDays.formIntersection(onlyDays) }
        guard let day = allDays.sorted().reversed().first(where: { key in
            (LearnTimeline.sum(profile) { $0 == key }["photos"] ?? 0) >= minPhotos
        }) else { return nil }
        let dayCounts = LearnTimeline.sum(profile) { $0 == day }
        let usual = LearnTimeline.sum(profile) { $0 != day }
        var good: [(String, Double)] = []
        var worst: (metric: LearnMetric, gap: Double)?
        for metric in LearnMetric.allCases {
            let today = metric.counts(dayCounts)
            let before = metric.counts(usual)
            guard today.whole >= 10, before.whole >= metric.minSample else { continue }
            let todayRate = LearnCameraProfile.share(today.part, today.whole)
            let usualRate = LearnCameraProfile.share(before.part, before.whole)
            let gap = todayRate - usualRate
            if gap <= -0.05 {
                good.append(("\(metric.title): \(LearnText.percent(todayRate)), your usual is \(LearnText.percent(usualRate)).", gap))
            } else if gap >= 0.05, gap > (worst?.gap ?? 0) {
                worst = (metric, gap)
            }
        }
        let wentWell = good.sorted { $0.1 < $1.1 }.prefix(3).map(\.0)
        var tryNext: String?
        var drillID: String?
        if let worst, let drill = drills.first(where: { $0.metric == worst.metric }) {
            let rate = LearnCameraProfile.share(worst.metric.counts(dayCounts).part, worst.metric.counts(dayCounts).whole)
            let before = worst.metric.counts(usual)
            tryNext = recapTryNext(worst.metric, today: rate, usual: LearnCameraProfile.share(before.part, before.whole),
                                   drill: drill.title)
            drillID = drill.id
        }
        let date = LearnTimeline.date(ofKey: day)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        let title = date.map { formatter.string(from: $0) } ?? day
        return LearnRecap(day: title, photos: dayCounts["photos"] ?? 0,
                          wentWell: wentWell.isEmpty ? [nothingStoodOut] : Array(wentWell),
                          tryNext: tryNext, drillID: drillID)
    }
}

/// The focus and the reminder choice (Application Support/Learn/coach.json).
final class LearnCoachStore: @unchecked Sendable {
    struct State: Codable, Equatable, Sendable {
        var focus: LearnFocus?
        var past: [LearnFocus] = []
        var wantsReminder = false
    }

    static let shared = LearnCoachStore()

    let fileURL: URL
    private let lock = NSLock()
    private var cache: State?

    init(directory: URL? = nil) {
        fileURL = (directory ?? LearnStorage.directory).appendingPathComponent("coach.json")
    }

    func load() -> State {
        lock.lock()
        defer { lock.unlock() }
        if let cache { return cache }
        let loaded = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
        cache = loaded
        return loaded
    }

    func update(_ change: (inout State) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        var state = cache ?? ((try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State())
        change(&state)
        cache = state
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
    }
}
