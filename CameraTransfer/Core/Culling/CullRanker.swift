import Foundation

/// Something that cost a frame points.
enum CullPenalty: String, Hashable, Sendable, CaseIterable {
    case eyeClosed
    case motionBlur
    case clippedHighlights
    case cutOff
    case backgroundSharper
    case noSubject
    case smallPreview

    var text: String {
        switch self {
        case .eyeClosed: return "Eye closed"
        case .motionBlur: return "Possible motion blur"
        case .clippedHighlights: return "Clipped highlights on the subject"
        case .cutOff: return "Subject cut off by the frame edge"
        case .backgroundSharper: return "Background sharper than the subject"
        case .noSubject: return "No subject found"
        case .smallPreview: return "Judged from a small preview"
        }
    }
}

/// The measured facts behind a frame's suggestion, relative to its burst. `CullExplainer` turns them
/// into plain language; nothing in an explanation may come from anywhere else.
struct CullWhy: Hashable, Sendable {
    var burstSize: Int = 1
    /// 1 = sharpest subject in the burst.
    var sharpnessRank: Int = 1
    /// Subject sharpness relative to the sharpest frame of the burst (0...1).
    var relativeSharpness: Double = 1
    /// Subject sharpness relative to the best pick (non-picks only).
    var relativeToPick: Double?
    /// nil: no eye evidence. `.uncertain` is never presented as open or closed.
    var eye: EyeState?
    /// Frames sharper than this one whose eye is closed (only counted when this frame's eye is open).
    var sharperWithClosedEye: Int = 0
    /// Picks: frames suggested as near-duplicates of this one (similar, slightly softer).
    var similarSofter: Int = 0
    /// Near-duplicates: the pick this frame duplicates.
    var duplicateOf: CullContentID?
    /// No subject was found: measured on the centre of the frame.
    var noSubject: Bool = false
    var penalties: [CullPenalty] = []
    /// Why the frame is unusable whatever its siblings look like.
    var unusable: String?
    /// Deliberate-blur judgement (nil when not judged).
    var blur: CullBlurVerdict?
    /// The frame belongs to a focus stack (ranked differently).
    var stack: CullStackWhy?
    /// People in the frame (only when faces were found).
    var people: CullPeopleWhy?
}

/// A frame's standing within its burst.
struct FrameRank: Hashable, Sendable {
    /// Relative score (best usable frame ≈ 1 + bonuses); only comparable within the burst.
    var score: Double
    /// Subject sharpness relative to the sharpest frame of the burst (0...1).
    var relativeSharpness: Double
    /// 1 = sharpest subject in the burst.
    var sharpnessRank: Int
    var suggestion: CullSuggestion
    /// Eye state after the burst-level decision (nil: no eye evidence).
    var eye: EyeState? = nil
    var why: CullWhy = CullWhy()

    /// Why points were taken off (or why it is unusable), short phrases.
    var reasons: [String] {
        (why.unusable.map { [$0] } ?? []) + why.penalties.map(\.text)
    }
}

/// Ranks the frames of one burst. Pure: scores are relative to the burst's own sharpest frame, with an
/// absolute floor only for clearly unusable frames.
enum CullRanker {
    /// Suggested best picks for a burst of `count` frames (default 1 up to 5, 2 up to 20, 3 beyond).
    static func keeperCount(burstSize count: Int, config: CullConfig) -> Int {
        if count <= config.smallBurstMax { return max(1, config.keepersSmall) }
        if count <= config.mediumBurstMax { return max(1, config.keepersMedium) }
        return max(1, config.keepersLarge)
    }

    /// Absolute floor (independent of siblings).
    static func unusableReason(_ analysis: FrameAnalysis, config: CullConfig) -> String? {
        if analysis.meanLuma < config.unusableDarkLuma { return "Almost black" }
        if analysis.meanLuma > config.unusableBrightLuma { return "Almost white" }
        if analysis.subjectSharpness < config.unusableSharpness { return "No detail on the subject" }
        return nil
    }

    private struct Scored {
        let id: CullContentID
        let analysis: FrameAnalysis
        var score: Double
        let relative: Double
        var penalties: [CullPenalty]
        let unusable: String?
        let eye: EyeState?
        let sharpness: Double
        let blur: CullBlurVerdict
    }

    /// Ranks `frameIDs`. Frames without analysis are `.pending` (or `.failed` when listed in `failed`).
    static func rank(frameIDs: [CullContentID],
                     analyses: [CullContentID: FrameAnalysis],
                     failed: Set<CullContentID> = [],
                     shots: [CullContentID: CullShotInfo] = [:],
                     intentionalBlur: Set<CullContentID> = [],
                     config: CullConfig) -> [CullContentID: FrameRank] {
        var result: [CullContentID: FrameRank] = [:]
        let analysed = frameIDs.compactMap { id in analyses[id].map { (id, $0) } }
        for id in frameIDs where analyses[id] == nil {
            result[id] = FrameRank(score: -10, relativeSharpness: 0, sharpnessRank: frameIDs.count,
                                   suggestion: failed.contains(id) ? .failed : .pending,
                                   why: CullWhy(burstSize: frameIDs.count, sharpnessRank: frameIDs.count, relativeSharpness: 0))
        }
        guard !analysed.isEmpty else { return result }

        // Ranked on the head / eye region when one was measured (the whole subject in strict mode).
        let rankSharpness = CullBlurJudge.rankingSharpness(Dictionary(analysed, uniquingKeysWith: { first, _ in first }),
                                                           config: config.blur)
        let maxSharpness = rankSharpness.values.max() ?? 0
        let bestHead = analysed.compactMap { $0.1.regions?.head }.max()
        let maxArea = analysed.map { $0.1.subjectArea }.max() ?? 0
        let medianAnisotropy = BurstGrouper.median(analysed.map { $0.1.motionAnisotropy }) ?? 0
        let hasAesthetics = analysed.allSatisfy { $0.1.aesthetics != nil }
        let burstHasSubject = analysed.contains { $0.1.subjectMethod != .centre }
        var faces: [CullContentID: [CullFace]] = [:]
        for (id, analysis) in analysed { faces[id] = analysis.faces ?? [] }
        let people = CullPeopleScoring.bonuses(faces, frameCount: analysed.count, config: config)
        let eyeStates = EyeClassifier.burstStates(analysed.map { id, analysis in
            EyeFrame(id: id, eye: analysis.eye, featurePrint: analysis.featurePrint, sharpness: analysis.subjectSharpness)
        }, config: config)

        var scored: [Scored] = []
        for (id, analysis) in analysed {
            var penalties: [CullPenalty] = []
            let sharpness = rankSharpness[id] ?? analysis.subjectSharpness
            let relative = maxSharpness > 0 ? sharpness / maxSharpness : 0
            let blur = CullBlurJudge.classify(CullBlurInputs(regions: analysis.regions,
                                                             subjectSharpness: analysis.subjectSharpness,
                                                             subjectAtFrameScale: analysis.subjectAtFrameScale,
                                                             backgroundSharpness: analysis.backgroundSharpness,
                                                             exposureTime: shots[id]?.exposureTime,
                                                             focalLength: shots[id]?.focalLength,
                                                             burstBestHead: bestHead,
                                                             markedIntentional: intentionalBlur.contains(id)),
                                              config: config.blur)
            // Halving the sharpness costs 0.5.
            var score = 1 + 0.5 * log2(max(relative, 1.0 / 64))

            // Eyes: a tie-breaker. Uncertain changes nothing.
            let eye = eyeStates[id]
            switch eye {
            case .closed?:
                score -= config.eyeClosedPenalty
                penalties.append(.eyeClosed)
            case .open?:
                score += config.eyeOpenBonus
            case .uncertain?, nil:
                break
            }
            let motionExcess = analysis.motionAnisotropy - medianAnisotropy - config.motionTolerance
            if analysed.count > 1, motionExcess > 0, !CullBlurJudge.waivesMotionPenalty(blur, config: config.blur) {
                score -= min(0.3, motionExcess * 1.5)
                penalties.append(.motionBlur)
            }
            if analysis.clippedHighlights > config.clippedTolerance {
                score -= min(0.2, analysis.clippedHighlights - config.clippedTolerance)
                penalties.append(.clippedHighlights)
            }
            if analysis.subjectMethod != .centre && analysis.subjectTouchesEdge {
                score -= 0.08
                penalties.append(.cutOff)
            }
            if analysis.subjectMethod != .centre, let ratio = analysis.subjectToBackground, ratio < config.backgroundFocusRatio {
                score -= 0.1
                penalties.append(.backgroundSharper)
            }
            if config.noSubjectPenaltyEnabled, analysed.count > 1, burstHasSubject, analysis.subjectMethod == .centre {
                score -= config.noSubjectPenalty
                penalties.append(.noSubject)
            }
            if maxArea > 0 {
                score += 0.05 * analysis.subjectArea / maxArea
            }
            if hasAesthetics, let aesthetics = analysis.aesthetics {
                score += 0.04 * (min(1, max(-1, aesthetics)) + 1) / 2
            }
            if let bonus = people[id]?.bonus {
                score += bonus
            }
            if analysis.lowConfidence {
                penalties.append(.smallPreview)
            }
            var unusable = unusableReason(analysis, config: config)
            if unusable == "No detail on the subject", !config.blur.strictSharpness, sharpness >= config.unusableSharpness {
                unusable = nil  // the head / eye region has detail
            }
            if unusable == "No detail on the subject", CullBlurJudge.protectsFromSoftSuggestion(blur, config: config.blur) {
                unusable = nil
            }
            scored.append(Scored(id: id, analysis: analysis, score: score, relative: relative, penalties: penalties,
                                 unusable: unusable, eye: eye, sharpness: sharpness, blur: blur))
        }

        // Sharpness rank (1 = sharpest).
        let bySharpness = scored.sorted { lhs, rhs in
            lhs.sharpness != rhs.sharpness ? lhs.sharpness > rhs.sharpness : lhs.id < rhs.id
        }
        var sharpnessRank: [CullContentID: Int] = [:]
        for (index, entry) in bySharpness.enumerated() {
            sharpnessRank[entry.id] = index + 1
        }

        let byScore = scored.sorted { lhs, rhs in
            if (lhs.unusable != nil) != (rhs.unusable != nil) { return lhs.unusable == nil }
            return lhs.score != rhs.score ? lhs.score > rhs.score : lhs.id < rhs.id
        }
        let wanted = keeperCount(burstSize: frameIDs.count, config: config)
        let bestScore = byScore.first { $0.unusable == nil }?.score
        var picks: [Scored] = []
        var suggestions: [CullContentID: CullSuggestion] = [:]
        var duplicateOf: [CullContentID: CullContentID] = [:]

        for entry in byScore {
            var suggestion: CullSuggestion
            if entry.unusable != nil {
                suggestion = .unusable
            } else if let bestScore {
                if picks.count < wanted && (picks.isEmpty || entry.score >= bestScore - config.pickMaxDrop) {
                    suggestion = .best
                } else if entry.score >= bestScore - config.keepMargin {
                    let duplicate = picks.first { pick in
                        guard let a = pick.analysis.featurePrint, let b = entry.analysis.featurePrint,
                              let d = FeaturePrintMath.distance(a, b) else { return false }
                        return d < config.nearDuplicateDistance
                    }
                    if let duplicate {
                        suggestion = .nearDuplicate
                        duplicateOf[entry.id] = duplicate.id
                    } else {
                        suggestion = .keep
                    }
                } else {
                    suggestion = .soft
                }
            } else {
                suggestion = .unusable
            }
            // Deliberate blur (panning, long exposure, wings with a sharp head, or marked by you) is never
            // suggested as soft only for its blur.
            if suggestion == .soft && CullBlurJudge.protectsFromSoftSuggestion(entry.blur, config: config.blur) {
                suggestion = .keep
            }
            if suggestion == .best {
                picks.append(entry)
            }
            suggestions[entry.id] = suggestion
        }

        let bestPickSharpness = picks.first?.sharpness
        for entry in scored {
            let suggestion = suggestions[entry.id] ?? .soft
            let rankNumber = sharpnessRank[entry.id] ?? frameIDs.count
            var why = CullWhy(burstSize: frameIDs.count,
                              sharpnessRank: rankNumber,
                              relativeSharpness: entry.relative,
                              eye: entry.eye,
                              duplicateOf: duplicateOf[entry.id],
                              noSubject: entry.analysis.subjectMethod == .centre,
                              penalties: entry.penalties,
                              unusable: entry.unusable)
            if suggestion != .best, let bestPickSharpness, bestPickSharpness > 0 {
                why.relativeToPick = entry.sharpness / bestPickSharpness
            }
            if entry.eye == .open {
                why.sharperWithClosedEye = scored.filter {
                    $0.sharpness > entry.sharpness && $0.eye == .closed
                }.count
            }
            if suggestion == .best {
                why.similarSofter = duplicateOf.values.filter { $0 == entry.id }.count
            }
            why.people = people[entry.id]?.why
            why.blur = entry.blur.kind == .none ? nil : entry.blur
            result[entry.id] = FrameRank(score: entry.score,
                                         relativeSharpness: entry.relative,
                                         sharpnessRank: rankNumber,
                                         suggestion: suggestion,
                                         eye: entry.eye,
                                         why: why)
        }
        return result
    }
}
