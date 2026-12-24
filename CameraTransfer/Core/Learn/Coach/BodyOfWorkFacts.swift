import Foundation

// The facts a review of the whole body of work rests on: Learn's stored counts (never a list of photos), the
// tips its rules found, the trend of each skill over time, and the matching setups in each camera's guide.
// Pure.

/// A share Learn tracks ("Motion-blurred photos: 12%, 24 of 200 photos Cull analysed").
struct CoachMetricShare: Hashable, Sendable {
    var title: String
    var part: Int
    var whole: Int

    var share: Double { LearnCameraProfile.share(part, whole) }
    var line: String { "\(title): \(LearnText.percent(share)) (\(LearnText.of(part, whole)) photos)" }
}

/// One camera, summed.
struct CoachCameraSummary: Hashable, Sendable {
    var name: String
    var key: String
    var photos: Int
    var kept: Int
    var decided: Int
    /// The range most photos were taken at ("300–599 mm").
    var usualFocal: String?
    var usualShutter: String?
    var usualISO: String?
    /// "A" (aperture priority), "S", "M", "P", "Auto".
    var usualMode: String?
    var rawShare: Double?

    var lines: [String] {
        var parts = ["\(name): \(LearnText.photos(photos))"]
        if decided >= 20 { parts.append("kept \(LearnText.percent(LearnCameraProfile.share(kept, decided))) of \(LearnText.count(decided)) decided") }
        if let usualFocal { parts.append("most often \(usualFocal) (35 mm equivalent)") }
        if let usualShutter { parts.append("usual shutter \(usualShutter)") }
        if let usualISO { parts.append("usual ISO \(usualISO)") }
        if let usualMode { parts.append("usual mode \(usualMode)") }
        if let rawShare { parts.append("RAW on \(LearnText.percent(rawShare))") }
        return [parts.joined(separator: ", ")]
    }
}

/// Birds and animals, or people: the subjects Learn counts on their own.
struct CoachGenreSummary: Hashable, Sendable {
    var name: String
    var photos: Int
    var metrics: [CoachMetricShare]

    var line: String {
        let measured = metrics.filter { $0.whole >= 20 }.map(\.line)
        return ([("\(name): \(LearnText.photos(photos))")] + measured).joined(separator: "; ")
    }
}

/// A skill over time: the last four weeks against everything before.
struct CoachTrendLine: Hashable, Sendable {
    var title: String
    var recent: Double
    var earlier: Double
    var trend: LearnSkillTrend.Trend

    var word: String {
        switch trend {
        case .improving: return "improving"
        case .steady: return "about the same"
        case .slipping: return "slipping"
        case .notEnough: return "not enough photos"
        }
    }

    var line: String {
        "\(title): \(LearnText.percent(recent)) in the last four weeks, \(LearnText.percent(earlier)) before (\(word))"
    }
}

/// This week's drill from Learn's coach.
struct CoachDrillNote: Hashable, Sendable {
    var title: String
    var steps: String
    var cameraName: String
}

struct BodyOfWorkFacts: Sendable, Equatable {
    var photosRead = 0
    var cameras: [CoachCameraSummary] = []
    var metrics: [CoachMetricShare] = []
    var genres: [CoachGenreSummary] = []
    var kept = 0
    var decided = 0
    var trends: [CoachTrendLine] = []
    /// Problems and features, in your personal order (what you said frustrates you first).
    var habits: [CoachRuleNote] = []
    var strengths: [CoachRuleNote] = []
    var drill: CoachDrillNote?
    var guideSetups: [CoachGuideSetup] = []
    /// "You want to get better at motion." From the quiz, when answered.
    var goal: String?

    static let minPhotos = 30
    static let maxHabits = 5
    static let maxStrengths = 4

    var hasEnough: Bool { photosRead >= Self.minPhotos }

    /// "From 2,140 photos taken with 3 cameras."
    var basis: String {
        let cameraText = cameras.count == 1 ? "the \(cameras[0].name)" : "\(cameras.count) cameras"
        return "From \(LearnText.photos(photosRead)) taken with \(cameraText)."
    }
}

extension BodyOfWorkFacts {
    /// From Learn's profile and tips. `personal` is Learn's personal order (`LearnPersonalizer`), when the quiz
    /// was answered; otherwise the engine's order is used.
    static func make(profile: LearnProfile, tipSet: LearnTipSet, personal: [LearnPersonalTip]? = nil,
                     answers: LearnAnswers = LearnAnswers(), now: Date = Date(),
                     library: CameraGuideLibrary = .shared) -> BodyOfWorkFacts {
        var facts = BodyOfWorkFacts()
        facts.photosRead = profile.photosRead
        let cameras = profile.sortedCameras
        facts.cameras = cameras.prefix(4).map(summary)

        var totals: [String: Int] = [:]
        for camera in cameras { totals.merge(camera.counts, uniquingKeysWith: +) }
        func count(_ c: LearnCount) -> Int { totals[c.rawValue] ?? 0 }
        facts.kept = count(.kept)
        facts.decided = count(.decided)
        facts.metrics = LearnMetric.allCases.compactMap { metric in
            let share = CoachMetricShare(title: metric.title, part: count(metric.numerator), whole: count(metric.denominator))
            return share.whole >= metric.minSample ? share : nil
        }
        let animals = count(.animalFrames)
        if animals >= 20 {
            facts.genres.append(CoachGenreSummary(name: "Birds and animals", photos: animals, metrics: [
                CoachMetricShare(title: "Blurred", part: count(.animalBlurred), whole: animals),
                CoachMetricShare(title: "Focus behind the subject", part: count(.animalMissedFocus), whole: animals),
                CoachMetricShare(title: "Subject tiny in the frame", part: count(.animalTiny), whole: animals)
            ]))
        }
        let people = count(.peopleFrames)
        if people >= 20 {
            facts.genres.append(CoachGenreSummary(name: "People", photos: people, metrics: [
                CoachMetricShare(title: "Closed eyes", part: count(.eyesClosed), whole: people),
                CoachMetricShare(title: "Blurred at slow speeds", part: count(.peopleSlowBlurred), whole: max(count(.peopleSlowAnalyzed), 0))
            ]))
        }
        facts.trends = LearnCoach.trends(profile, now: now).compactMap { trend in
            guard let metric = trend.metric, let recent = trend.recent, let earlier = trend.earlier else { return nil }
            return CoachTrendLine(title: metric.title, recent: recent, earlier: earlier, trend: trend.trend)
        }

        let ordered = personal ?? LearnPersonalizer.personalize(tipSet.tips, answers: answers)
        let habitTips = ordered.map(\.tip).filter { $0.kind != .goingWell }.prefix(maxHabits)
        facts.habits = habitTips.map(CoachRuleNote.init)
        facts.strengths = tipSet.goingWell.prefix(maxStrengths).map(CoachRuleNote.init)
        if let chosen = LearnCoach.chooseDrill(ordered, answers: answers, profile: profile) {
            facts.drill = CoachDrillNote(title: chosen.drill.title,
                                         steps: chosen.drill.steps(for: profile.camera(chosen.camera.key)),
                                         cameraName: chosen.camera.name)
        }
        var setups: [CoachGuideSetup] = []
        for tip in habitTips {
            for setup in CoachGuideSetup.setups(forRules: [tip.ruleID], camera: tip.camera, library: library, limit: 1)
            where !setups.contains(setup) {
                setups.append(setup)
            }
            if setups.count >= 3 { break }
        }
        facts.guideSetups = setups
        if let goal = answers.goal { facts.goal = "You want to get better at \(goal.title.lowercased())." }
        return facts
    }

    static func summary(_ camera: LearnCameraProfile) -> CoachCameraSummary {
        func label(_ histogram: [Int], _ labels: [String]) -> String? {
            guard let index = LearnCameraProfile.medianBin(histogram), labels.indices.contains(index) else { return nil }
            return labels[index]
        }
        func mostCommon(_ histogram: [Int], _ labels: [String]) -> String? {
            guard let best = histogram.indices.max(by: { histogram[$0] < histogram[$1] }), histogram[best] > 0,
                  labels.indices.contains(best) else { return nil }
            return labels[best]
        }
        let mode = camera.programs.filter { $0.key != LearnExposureProgram.unknown.rawValue }
            .max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
            .flatMap { LearnExposureProgram(rawValue: $0.key)?.short }
        let rawCount = camera[.raw] + camera[.rawPlusJPEG]
        let fileCount = rawCount + camera[.jpegOnly]
        return CoachCameraSummary(name: camera.camera.name, key: camera.camera.key, photos: camera.photos,
                                  kept: camera[.kept], decided: camera[.decided],
                                  usualFocal: mostCommon(camera.focal, LearnBins.focalLabels),
                                  usualShutter: label(camera.shutter, LearnBins.shutterLabels),
                                  usualISO: label(camera.iso, LearnBins.isoLabels),
                                  usualMode: mode,
                                  rawShare: fileCount >= 20 ? LearnCameraProfile.share(rawCount, fileCount) : nil)
    }
}
