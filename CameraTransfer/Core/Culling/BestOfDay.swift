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
// 3. each signal is normalised across the day by rank (0 = the day's lowest, 1 = its highest), then a few
//    named weights (Tuning) combine them into one score; hearted / 5-star photos rank first;
// 4. diversity: at most N per similar-scene cluster (feature-print distance) and a penalty for picking
//    many photos close in time, so the list reads like the day's highlights;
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

    static let builtIn: [BestSignal] = [.aesthetics, .sharpness, .eyesOpen, .smiles, .faceQuality, .subject, .exposure]

    var title: String {
        switch self {
        case .aesthetics: return "Aesthetics (Vision)"
        case .sharpness: return "Sharpness on the eye / head / subject"
        case .eyesOpen: return "Eyes open"
        case .smiles: return "Smiles"
        case .faceQuality: return "Face capture quality (Vision)"
        case .subject: return "Subject in frame"
        case .exposure: return "Exposure"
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
}

/// What an assessor knows about one candidate. The built-in assessor works from the cached analysis.
struct BestFrameContext: Sendable {
    var id: CullContentID
    var analysis: FrameAnalysis?
    /// Eye state after the burst-level decision (`FrameRank.eye`).
    var eye: EyeState?
    /// Deliberate-blur judgement of the ranking (`CullWhy.blur`).
    var blur: CullBlurVerdict?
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
        guard let analysis = context.analysis else { return result }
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
            result.signals[.sharpness] = CullBlurJudge.rankingSharpness(analysis, config: config.blur)
            result.facts.headMeasured = CullBlurJudge.hasRankingHead(analysis, config: config.blur)
        }
        // Eyes: people's faces first, else the wildlife / pet eye decision of the ranking.
        let faces = analysis.faces ?? []
        result.facts.faces = faces.count
        if !faces.isEmpty {
            let states = faces.map { CullPeopleScoring.eyesOpen($0, config: config) }
            let known = states.compactMap { $0 }
            if !known.isEmpty {
                let open = known.filter { $0 }.count
                result.signals[.eyesOpen] = Double(open) / Double(known.count)
                result.facts.eyesOpen = open == known.count
            }
            let smiling = faces.filter { CullPeopleScoring.smilingWithEyesOpen($0, config: config) }.count
            result.signals[.smiles] = Double(smiling) / Double(faces.count)
            result.facts.smilingEyesOpen = smiling
            let qualities = faces.compactMap(\.quality)
            if !qualities.isEmpty {
                result.signals[.faceQuality] = qualities.reduce(0, +) / Double(qualities.count)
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
        // Subject present and whole.
        let found = analysis.subjectMethod != .centre
        result.facts.subjectFound = found
        result.facts.subjectCutOff = found && analysis.subjectTouchesEdge
        result.signals[.subject] = !found ? 0 : (analysis.subjectTouchesEdge ? 0.5 : 1)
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

    var label: String {
        switch self {
        case .screenshot: return "screenshots"
        case .rejected: return "rejected by you"
        case .utility: return "utility images (Vision: documents, receipts and the like)"
        case .unusable: return "unusable (almost black, almost white or no detail)"
        case .notAnalysed: return "not analysed"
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

/// One photo that may be suggested.
struct BestCandidate: Identifiable, Hashable, Sendable {
    let id: CullContentID
    var time: Date?
    var featurePrint: Data?
    var assessment: BestAssessment
    var user: BestUserState
    /// Frames in its group (1 for a single photo).
    var groupSize: Int = 1
    var isSimilarShots = false
}

/// A group of the culling session as Best of the day sees it.
struct BestGroup: Sendable {
    var frameIDs: [CullContentID]
    /// The group's winner in the existing ranking.
    var bestID: CullContentID
    var isSimilarShots: Bool
    var ranks: [CullContentID: FrameRank]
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
    /// Signals of plugged-in assessors.
    var otherWeight = 0.5
    /// Added to the score of photos you edited (scores are 0...1).
    var editedBoost = 0.03
    /// Suggestions (not counting photos already hearted, which are listed first).
    var listLength = 20
    /// At most this many suggestions of one similar scene.
    var perSceneCap = 2
    /// Feature-print distance (0...2) below which two photos are the same scene. Between "similar shots"
    /// (0.3) and a scene change (0.55); a first guess.
    var sceneDistance = 0.4
    /// Score taken off per suggestion already picked close in time (spreads the list over the day).
    var spreadPenalty = 0.08

    func weight(_ signal: BestSignal) -> Double {
        switch signal {
        case .aesthetics: return aestheticsWeight
        case .sharpness: return sharpnessWeight
        case .eyesOpen: return eyesWeight
        case .smiles, .faceQuality: return peopleWeight / 2
        case .subject: return subjectWeight
        case .exposure: return exposureWeight
        default: return otherWeight
        }
    }
}

/// A scored candidate.
struct BestScored: Identifiable, Hashable, Sendable {
    var candidate: BestCandidate
    /// Each signal's rank-based value across the day (0...1).
    var normalised: [BestSignal: Double]
    var score: Double

    var id: CullContentID { candidate.id }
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
                           config: CullConfig) -> (candidates: [BestCandidate], excluded: [BestExclusion: Int]) {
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
            for id in chosen {
                let user = users[id] ?? BestUserState()
                if user.screenshot {
                    excluded[.screenshot, default: 0] += 1
                    continue
                }
                let rank = group.ranks[id]
                let context = BestFrameContext(id: id, analysis: analyses[id], eye: rank?.eye, blur: rank?.why.blur)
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
                                            groupSize: group.frameIDs.count, isSimilarShots: group.isSimilarShots))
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

    /// Normalises every signal across the candidates (only among those that have it).
    static func normalise(_ candidates: [BestCandidate]) -> [CullContentID: [BestSignal: Double]] {
        var bySignal: [BestSignal: [CullContentID: Double]] = [:]
        for candidate in candidates {
            for (signal, value) in candidate.assessment.signals where value.isFinite {
                bySignal[signal, default: [:]][candidate.id] = value
            }
        }
        var result: [CullContentID: [BestSignal: Double]] = [:]
        for (signal, values) in bySignal {
            for (id, value) in rankNormalise(values) {
                result[id, default: [:]][signal] = value
            }
        }
        return result
    }

    /// Weighted mean of the available normalised signals (0.5 with none), plus the edit boost.
    static func score(_ normalised: [BestSignal: Double], user: BestUserState, settings: BestOfDaySettings) -> Double {
        var total = 0.0
        var weights = 0.0
        for (signal, value) in normalised {
            let weight = max(0, settings.weight(signal))
            total += weight * value
            weights += weight
        }
        let base = weights > 0 ? total / weights : 0.5
        return base + (user.edited ? settings.editedBoost : 0)
    }

    static func scored(_ candidates: [BestCandidate], settings: BestOfDaySettings) -> [BestScored] {
        let normalised = normalise(candidates)
        return candidates.map { candidate in
            let values = normalised[candidate.id] ?? [:]
            return BestScored(candidate: candidate, normalised: values, score: score(values, user: candidate.user, settings: settings))
        }
    }

    // MARK: Diversity

    /// Time window for "close in time": the day's span divided by the list length, at least a minute.
    static func spreadWindow(_ times: [Date], listLength: Int) -> TimeInterval {
        guard let first = times.min(), let last = times.max(), listLength > 0 else { return 60 }
        return max(60, last.timeIntervalSince(first) / Double(listLength))
    }

    /// Photos already hearted / rated 5 stars first (all of them, best score first), then up to
    /// `listLength` suggestions picked greedily: highest score after the time-spread penalty, skipping a
    /// photo once `perSceneCap` picks of its scene (feature-print distance) are in the list.
    static func select(_ scored: [BestScored], settings: BestOfDaySettings) -> [BestScored] {
        let order: (BestScored, BestScored) -> Bool = { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.id < rhs.id
        }
        var selected = scored.filter(\.pinned).sorted(by: order)
        var pool = scored.filter { !$0.pinned }
        let window = spreadWindow(scored.compactMap(\.candidate.time), listLength: settings.listLength)
        var picked = 0
        while picked < settings.listLength && !pool.isEmpty {
            let adjusted: [(index: Int, value: Double)] = pool.indices.map { index in
                let candidate = pool[index]
                let near = candidate.candidate.time.map { time in
                    selected.filter { other in
                        guard let otherTime = other.candidate.time else { return false }
                        return abs(otherTime.timeIntervalSince(time)) < window
                    }.count
                } ?? 0
                return (index, candidate.score - settings.spreadPenalty * Double(near))
            }.sorted { lhs, rhs in
                lhs.value != rhs.value ? lhs.value > rhs.value : pool[lhs.index].id < pool[rhs.index].id
            }
            guard let choice = adjusted.first(where: { sceneCount(pool[$0.index], in: selected, distance: settings.sceneDistance) < max(1, settings.perSceneCap) }) else {
                break
            }
            selected.append(pool[choice.index])
            pool.remove(at: choice.index)
            picked += 1
        }
        return selected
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

    static func suggestions(_ candidates: [BestCandidate], settings: BestOfDaySettings) -> [BestSuggestion] {
        let chosen = select(scored(candidates, settings: settings), settings: settings)
        return chosen.enumerated().map { index, entry in
            BestSuggestion(id: entry.id, position: index + 1, score: entry.score,
                           reason: BestOfDayExplainer.reason(entry, settings: settings),
                           alreadyPinned: entry.pinned)
        }
    }
}

/// One or two sentences per suggestion, from measured signals and recorded facts only.
enum BestOfDayExplainer {
    /// "the day's best" for the top value, else "the day's top 15%".
    static func standing(_ normalised: Double) -> String {
        if normalised >= 0.999 { return "the best of the day" }
        let percent = min(100, max(1, Int((1 - normalised) * 100 + 0.999)))
        return "in the day's top \(percent)%"
    }

    static func signalSentence(_ signal: BestSignal, value: Double, facts: BestFacts) -> String? {
        switch signal {
        case .aesthetics:
            return "Vision's aesthetics score is \(standing(value))."
        case .sharpness:
            return (facts.headMeasured ? "Sharpness on the eye / head is " : "Subject sharpness is ") + "\(standing(value))."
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
            return "The subject is whole, not cut off by the frame."
        case .exposure:
            guard let clipped = facts.clippedShare else { return nil }
            let percent = clipped * 100
            return percent < 1 ? "Well exposed: under 1% of pixels clipped." : String(format: "Well exposed: %.0f%% of pixels clipped.", percent)
        default:
            return "\(signal.title) is \(standing(value))."
        }
    }

    static func reason(_ entry: BestScored, settings: BestOfDaySettings) -> String {
        let candidate = entry.candidate
        var lead: [String] = []
        if candidate.user.favorite {
            lead.append("Already a Favorite.")
        } else if candidate.user.stars >= 5 {
            lead.append("Rated 5 stars.")
        }
        if candidate.groupSize > 1 {
            lead.append(candidate.isSimilarShots ? "Best of \(candidate.groupSize) similar shots." : "Best of a burst of \(candidate.groupSize).")
        }
        // Strongest measured signals: high standing, weighted.
        let strong = entry.normalised
            .filter { $0.value >= 0.6 && settings.weight($0.key) > 0 }
            .sorted { lhs, rhs in
                let l = lhs.value * settings.weight(lhs.key)
                let r = rhs.value * settings.weight(rhs.key)
                return l != r ? l > r : lhs.key < rhs.key
            }
            .compactMap { signalSentence($0.key, value: $0.value, facts: candidate.assessment.facts) }
        var extras: [String] = []
        if let blur = candidate.assessment.facts.intentionalBlur { extras.append("\(blur): its blur is not held against it.") }
        if candidate.user.edited { extras.append("You edited it.") }

        var sentences: [String] = []
        if let first = lead.first { sentences.append(first) }
        if let best = strong.first { sentences.append(best) }
        for sentence in lead.dropFirst() + strong.dropFirst() + extras where sentences.count < 2 {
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
