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
    /// Landscape / architecture: horizon or verticals tilted.
    case tilted
    /// Architecture: verticals converge (keystoning).
    case convergingVerticals
    /// Landscape: sky clipped to white.
    case skyClipped
    /// Plant / macro: the sharpest area is elsewhere than in most frames of the burst.
    case focusShifted

    var text: String {
        switch self {
        case .tilted: return "Tilted"
        case .convergingVerticals: return "Verticals lean inwards"
        case .skyClipped: return "Clipped highlights in the sky"
        case .focusShifted: return "Focus on a different spot than in most frames"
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
    /// Near-duplicates: a keeper candidate set aside because it looks like `duplicateOf`, which scored
    /// higher (one moment, one or two keepers; see `CullRanker.capSameShotKeeps`).
    var sameShot: Bool = false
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
    /// What the burst shows and the kind-specific measures (nil: not classified, hand-made test data).
    var kind: CullKindWhy?
    /// Focus landed somewhere else than on the subject in this frame (`MissedFocus`).
    var focusMissed = false
    /// Every usable frame of the burst missed focus on the subject; this frame is the least soft one kept.
    var allMissedFocus = false
    /// "bird", "animal", "person" or "subject", for missed-focus wording.
    var subjectNoun = "subject"
    /// False when the burst's kind (a plant, an object) is too unsure to be named as the subject in reasons,
    /// or a creature was seen in the frame but not chosen as the subject: reasons then say "overall".
    var subjectConfident = true
    /// Your taste moved this frame to the top (nil: it did not change the pick).
    var taste: CullTasteWhy?
    /// When your taste changed the group's pick: the pick without it (for Details).
    var unlearnedPick: CullContentID?
    /// The score before your taste was applied (nil when it was not applied).
    var unlearnedScore: Double?
    /// How this frame's subject was found on the burst's second look (a small moving subject; nil: not by it).
    var secondLook: SecondLook.Source?
    /// The burst was searched for a small moving subject and none was found: frames were compared across the
    /// whole frame, and the top frame is not presented as a confident best pick.
    var noSubjectSearched = false

    /// Words for the subject of this burst ("the flower", "across the frame").
    var words: SubjectWords { SubjectWords(kind: kind?.kind, noun: kind?.noun) }
}

/// Kind-specific facts for the explanation, all measured (nil / false when not measured).
struct CullKindWhy: Hashable, Sendable {
    var kind: SubjectKind
    var noun: String?
    var source: SubjectKindSource
    /// Plant / macro: the cleanest background blur (highest subject / background ratio) of the burst.
    var cleanestSeparation = false
    /// Plant / macro: sharpest area elsewhere than in most frames.
    var focusShifted = false
    /// Landscape / architecture: tilt in degrees (horizon, or verticals for architecture) and whether it
    /// is within tolerance; how many other frames were measured and how many of them tilt.
    var tilt: Double?
    var level: Bool?
    var othersMeasured = 0
    var othersTilted = 0
    /// Landscape: share of the sky clipped (nil when not a landscape or not measured).
    var skyClipped: Double?
    var skyClean: Bool?
    /// Architecture: converging verticals in degrees and whether they are within tolerance.
    var convergence: Double?
    var verticalsStraight: Bool?
    /// Landscape: the most contrast (least haze) in the burst.
    var mostContrast = false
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
                     kindOverride: SubjectKind? = nil,
                     species: SpeciesEvidence? = nil,
                     taste: TasteModel? = nil,
                     config: CullConfig) -> [CullContentID: FrameRank] {
        var result: [CullContentID: FrameRank] = [:]
        let raw = frameIDs.compactMap { id in analyses[id].map { (id, $0) } }
        // What the burst shows, decided before any head / eye logic; head / eye evidence the kind does not
        // support is removed from the analyses (a dark berry is never an eye).
        var burstKind = effectiveKind(raw.map { $0.1 }, override: kindOverride, species: species)
        // A small subject found moving across the burst (SmallSubjectSearch.swift): the burst is not judged as a
        // scene any more, even when the frames read as a building or a landscape around it.
        let tracked = raw.contains { $0.1.subjectMethod == .burstTrack }
        if tracked, let found = burstKind, found.kind.isScene, found.source != .you {
            burstKind = SubjectKindEvidence(kind: .unknown, confidence: 0, source: .none, labels: found.labels)
        }
        let analysed = raw.map { ($0.0, $0.1.gated(for: burstKind, config: config.kinds)) }
        let kind = burstKind?.kind
        let isScene = kind?.isScene ?? false
        let noSubjectSearched = honestFallback(raw.map { $0.1 }, kind: burstKind)
        for id in frameIDs where analyses[id] == nil {
            result[id] = FrameRank(score: -10, relativeSharpness: 0, sharpnessRank: frameIDs.count,
                                   suggestion: failed.contains(id) ? .failed : .pending,
                                   why: CullWhy(burstSize: frameIDs.count, sharpnessRank: frameIDs.count, relativeSharpness: 0))
        }
        guard !analysed.isEmpty else { return result }

        // Ranked on the head / eye region when one was measured (the whole subject in strict mode).
        var rankSharpness = CullBlurJudge.rankingSharpness(Dictionary(analysed, uniquingKeysWith: { first, _ in first }),
                                                           config: config.blur)
        if noSubjectSearched {
            // Searched and nothing found: compared across the whole frame, plainly (see `honestFallback`).
            let whole = analysed.map { ($0.0, sceneSharpness($0.1, kind: .architecture, config: config.kinds)) }
            if whole.allSatisfy({ $0.1 != nil }) {
                for (id, value) in whole { rankSharpness[id] = value }
            }
        } else if isScene, let kind {
            // Scenes are judged across the whole frame (landscapes: corners count too).
            let scene = analysed.map { ($0.0, sceneSharpness($0.1, kind: kind, config: config.kinds)) }
            if scene.allSatisfy({ $0.1 != nil }) {
                for (id, value) in scene { rankSharpness[id] = value }
            }
        }
        // Focus somewhere else than on the subject (see SubjectFocus.swift).
        let focusConfig = SubjectFocusConfig.standard
        let missed = Set(analysed.filter { MissedFocus.isMissed($0.1, kind: kind, config: focusConfig) }.map { $0.0 })
        let subjectNoun = MissedFocus.noun(kind: kind, noun: burstKind?.noun)
        let subjectConfident = namesSubject(burstKind, analyses: analysed.map { $0.1 }, config: focusConfig)
        // A subject followed across the burst by its movement moves, whatever its kind reads as.
        let movingSubject = tracked || CullBlurJudge.movingSubject(burstKind, config: config.kinds)
        let kindFacts = kindMeasures(analysed, kind: burstKind, missed: missed, config: config.kinds)
        let modelTieBreaks = modelTieBreak(analysed, kind: kind)
        let maxSharpness = rankSharpness.values.max() ?? 0
        // Heads that are not in the same place in every frame are not compared (see `CullBlurJudge.headsAgree`).
        let bestHead = CullBlurJudge.headsAgree(analysed.map { $0.1 }, config: config.blur)
            ? analysed.compactMap { $0.1.regions?.head }.max() : nil
        let maxArea = analysed.map { $0.1.subjectArea }.max() ?? 0
        let medianAnisotropy = BurstGrouper.median(analysed.map { $0.1.motionAnisotropy }) ?? 0
        let hasAesthetics = analysed.allSatisfy { $0.1.aesthetics != nil }
        let burstHasSubject = analysed.contains { $0.1.subjectMethod != .centre }
        var faces: [CullContentID: [CullFace]] = [:]
        for (id, analysis) in analysed { faces[id] = analysis.faces ?? [] }
        let people = CullPeopleScoring.bonuses(faces, frameCount: analysed.count, config: config, allowGroup: kind != .animal)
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
                                                             markedIntentional: intentionalBlur.contains(id),
                                                             movingSubject: movingSubject,
                                                             subjectFound: analysis.subjectMethod != .centre,
                                                             subjectAnisotropy: analysis.motionAnisotropy),
                                              config: config.blur)
                .with(kind: kind)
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
            if !isScene, analysis.clippedHighlights > config.clippedTolerance {
                score -= min(0.2, analysis.clippedHighlights - config.clippedTolerance)
                penalties.append(.clippedHighlights)
            }
            if !isScene, analysis.subjectMethod != .centre && analysis.subjectTouchesEdge {
                score -= 0.08
                penalties.append(.cutOff)
            }
            if missed.contains(id) {
                // The subject is clearly softer than the crispest area elsewhere: focus is on the background.
                score -= focusConfig.missedFocusPenalty
                penalties.append(.backgroundSharper)
            } else if !isScene, analysis.subjectMethod != .centre, let ratio = analysis.subjectToBackground, ratio < config.backgroundFocusRatio {
                score -= 0.1
                penalties.append(.backgroundSharper)
            }
            if !isScene, config.noSubjectPenaltyEnabled, analysed.count > 1, burstHasSubject, analysis.subjectMethod == .centre {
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
            if let facts = kindFacts[id] {
                let adjust = kindAdjustment(facts.why, config: config.kinds)
                score += adjust.score
                penalties.append(contentsOf: adjust.penalties)
            }
            if relative >= 0.97, let tie = modelTieBreaks[id] {
                // Learned aesthetic score: only between frames that are technically equal.
                score += config.modelTieBreak * tie
            }
            if analysis.lowConfidence {
                penalties.append(.smallPreview)
            }
            var unusable = unusableReason(analysis, config: config)
            if unusable == "No detail on the subject", isScene, sharpness >= config.unusableSharpness {
                unusable = nil  // scenes are judged across the frame
            }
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
        // Frames whose focus missed the subject are never picks. When every usable frame missed, only the
        // least soft one is kept (labelled honestly), the rest are soft; nothing is called unusable for it.
        let usableEntries = byScore.filter { $0.unusable == nil }
        let allMissed = !usableEntries.isEmpty && usableEntries.allSatisfy { missed.contains($0.id) }
        let leastSoftMissed = allMissed ? usableEntries.first?.id : nil
        let bestScore = byScore.first { $0.unusable == nil && !missed.contains($0.id) }?.score
        var picks: [Scored] = []
        var suggestions: [CullContentID: CullSuggestion] = [:]
        var duplicateOf: [CullContentID: CullContentID] = [:]

        for entry in byScore {
            var suggestion: CullSuggestion
            if entry.unusable != nil {
                suggestion = .unusable
            } else if missed.contains(entry.id) {
                suggestions[entry.id] = entry.id == leastSoftMissed ? .keep : .soft
                continue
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

        // One moment, one or two keepers: frames that look like a better keeper are not all suggested.
        var capped = capSameShotKeeps(byScore.map { entry in
            SameShotFrame(id: entry.id, featurePrint: entry.analysis.featurePrint, sharpness: entry.sharpness,
                          eye: entry.eye, people: people[entry.id]?.bonus ?? 0)
        }, suggestions: suggestions, protected: intentionalBlur, config: config)
        for (id, anchor) in capped {
            suggestions[id] = .nearDuplicate
            duplicateOf[id] = anchor
        }
        picks.removeAll { capped[$0.id] != nil }

        // Softness is only claimed past the measure's own noise, and a frame clearly sharper on the subject
        // than the pick is never set aside (see `softnessCheck`).
        let checked = softnessCheck(scored.map { entry in
            SoftnessFrame(id: entry.id, sharpness: entry.sharpness, subjectSharpness: entry.analysis.subjectSharpness,
                          hasSubject: entry.analysis.subjectMethod != .centre, featurePrint: entry.analysis.featurePrint,
                          usable: entry.unusable == nil && !missed.contains(entry.id) && entry.eye != .closed,
                          flaws: entry.penalties)
        }, pick: picks.first?.id, suggestions: suggestions, config: config)
        for (id, change) in checked {
            switch change {
            case .keep:
                suggestions[id] = .keep
                duplicateOf[id] = nil
                capped[id] = nil
            case .similar(let pick):
                suggestions[id] = .nearDuplicate
                duplicateOf[id] = pick
                capped[id] = pick
            }
        }

        let bestPickSharpness = picks.first?.sharpness
        for entry in scored {
            var suggestion = suggestions[entry.id] ?? .soft
            // Nothing found to judge: the top frame is a candidate, not a confident best pick.
            if noSubjectSearched, suggestion == .best { suggestion = .keep }
            let rankNumber = sharpnessRank[entry.id] ?? frameIDs.count
            var why = CullWhy(burstSize: frameIDs.count,
                              sharpnessRank: rankNumber,
                              relativeSharpness: entry.relative,
                              eye: entry.eye,
                              duplicateOf: duplicateOf[entry.id],
                              noSubject: !isScene && entry.analysis.subjectMethod == .centre,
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
                why.similarSofter = duplicateOf.filter { $0.value == entry.id && capped[$0.key] == nil }.count
            }
            why.sameShot = capped[entry.id] != nil
            why.people = people[entry.id]?.why
            // "Head soft" only on a frame set aside for softness: a pick, a keeper or a frame that looks like the
            // pick is not called soft in any words.
            let softFlag = suggestion == .soft || suggestion == .unusable
            why.blur = entry.blur.kind == .none || (entry.blur.kind == .headSoft && !softFlag) ? nil : entry.blur
            why.kind = kindFacts[entry.id]?.why ?? burstKind.map { CullKindWhy(kind: $0.kind, noun: $0.noun, source: $0.source) }
            why.focusMissed = missed.contains(entry.id)
            why.allMissedFocus = allMissed && entry.id == leastSoftMissed
            why.subjectNoun = subjectNoun
            why.subjectConfident = subjectConfident
            why.noSubjectSearched = noSubjectSearched
            if entry.analysis.subjectMethod == .burstTrack { why.secondLook = entry.analysis.secondLook?.source ?? .motion }
            result[entry.id] = FrameRank(score: entry.score,
                                         relativeSharpness: entry.relative,
                                         sharpnessRank: rankNumber,
                                         suggestion: suggestion,
                                         eye: entry.eye,
                                         why: why)
        }
        // Your taste: only reorders the frames already suggested as keepers (see TasteRanking).
        if let kind, let model = taste?.kinds[kind] {
            var features: [CullContentID: [String: Double]] = [:]
            for (id, analysis) in analysed {
                features[id] = TasteFeature.extract(analysis, eye: eyeStates[id], kind: kind, config: config)
            }
            result = TasteRanking.apply(result, features: features, sharpness: rankSharpness, kind: kind, model: model).ranks
        }
        return result
    }

    // MARK: Softness past the noise

    /// What the softness check needs to know about a frame.
    struct SoftnessFrame {
        let id: CullContentID
        /// The sharpness the burst is ranked by (head region or whole subject).
        let sharpness: Double
        /// The whole subject's own pixels (comparable across frames whatever the ranking used).
        let subjectSharpness: Double
        let hasSubject: Bool
        let featurePrint: Data?
        /// Not unusable, focus not missed, eye not closed.
        let usable: Bool
        let flaws: [CullPenalty]
    }

    enum SoftnessChange: Equatable {
        /// Kept: clearly sharper on the subject than the pick.
        case keep
        /// Set aside as looking like the pick, without any claim of softness.
        case similar(CullContentID)
    }

    /// Penalties that are a real reason to set a frame aside, whatever its sharpness.
    static let decisiveFlaws: Set<CullPenalty> = [.eyeClosed, .motionBlur, .noSubject, .focusShifted]

    /// Two rules on top of the score. (1) A frame clearly sharper on the subject than the pick
    /// (`clearlySharper` × its whole-subject sharpness) is never set aside: the head region can mislead, the
    /// subject's own pixels are the check. (2) A frame suggested as soft only for sharpness that is still at
    /// least `softMinRelative` of the pick is within what the measure varies between equally good frames of a
    /// burst (16 frames a photographer kept all of spread from 73% to 100%): it is set aside as looking like
    /// the pick when it does (feature-print distance at most `sameShotDistance`), else kept. Returns the
    /// changed frames.
    static func softnessCheck(_ frames: [SoftnessFrame], pick: CullContentID?, suggestions: [CullContentID: CullSuggestion],
                              config: CullConfig) -> [CullContentID: SoftnessChange] {
        guard let pick, let best = frames.first(where: { $0.id == pick }), best.sharpness > 0 else { return [:] }
        var changes: [CullContentID: SoftnessChange] = [:]
        for frame in frames where frame.id != pick && frame.usable {
            guard let suggestion = suggestions[frame.id], suggestion == .soft || suggestion == .nearDuplicate else { continue }
            if frame.hasSubject, best.hasSubject, best.subjectSharpness > 0,
               frame.subjectSharpness >= config.clearlySharper * best.subjectSharpness {
                changes[frame.id] = .keep
                continue
            }
            guard suggestion == .soft, frame.sharpness >= config.softMinRelative * best.sharpness,
                  decisiveFlaws.isDisjoint(with: frame.flaws) else { continue }
            let alike: Bool
            if let a = frame.featurePrint, let b = best.featurePrint, let d = FeaturePrintMath.distance(a, b) {
                alike = d <= config.sameShotDistance
            } else {
                alike = true  // a burst without feature prints: one moment
            }
            changes[frame.id] = alike ? .similar(pick) : .keep
        }
        return changes
    }

    // MARK: One moment, one or two keepers

    /// What the same-shot cap needs to know about a frame.
    struct SameShotFrame {
        let id: CullContentID
        let featurePrint: Data?
        let sharpness: Double
        let eye: EyeState?
        /// People bonus (smiles with eyes open); 0 without faces.
        let people: Double
    }

    /// Frames suggested as keepers that look like a better keeper (feature-print distance at most
    /// `sameShotDistance`) are capped at `burstKeepCap` per look: the best frame, plus a second only when
    /// it looks clearly different (pose or framing, `CullRunnerUpExplainer.differentLookDistance`) or beats
    /// the first on something it measurably lacks (sharper subject, eye open, more people smiling). The
    /// rest become near-duplicates of that best frame. Frames without a feature print, frames that look
    /// different from every keeper (distinct shots grouped together) and frames you marked as deliberately
    /// blurred are left as they are. `frames` must be best first. Returns capped frame → its better keeper.
    static func capSameShotKeeps(_ frames: [SameShotFrame], suggestions: [CullContentID: CullSuggestion],
                                 protected: Set<CullContentID>, config: CullConfig) -> [CullContentID: CullContentID] {
        let cap = max(1, config.burstKeepCap)
        var anchors: [(frame: SameShotFrame, count: Int)] = []
        var capped: [CullContentID: CullContentID] = [:]
        for frame in frames {
            guard let suggestion = suggestions[frame.id], suggestion == .best || suggestion == .keep,
                  let print = frame.featurePrint else { continue }
            let nearest = anchors.indices.compactMap { index -> (index: Int, distance: Double)? in
                guard let other = anchors[index].frame.featurePrint,
                      let d = FeaturePrintMath.distance(other, print), d <= config.sameShotDistance else { return nil }
                return (index, d)
            }.min { $0.distance < $1.distance }
            guard let nearest else {
                anchors.append((frame, 1))  // a look of its own
                continue
            }
            let anchor = anchors[nearest.index].frame
            if protected.contains(frame.id) {
                anchors[nearest.index].count += 1
            } else if anchors[nearest.index].count < cap && addsSomething(frame, to: anchor, distance: nearest.distance) {
                anchors[nearest.index].count += 1
            } else {
                capped[frame.id] = anchor.id
            }
        }
        return capped
    }

    /// A second keeper of the same look must bring something the better one lacks.
    static func addsSomething(_ frame: SameShotFrame, to anchor: SameShotFrame, distance: Double) -> Bool {
        if distance >= CullRunnerUpExplainer.differentLookDistance { return true }  // a different pose or framing
        if anchor.sharpness > 0, frame.sharpness >= anchor.sharpness * 1.03 { return true }  // sharper subject
        if frame.eye == .open && anchor.eye != .open { return true }
        if frame.people > anchor.people + 1e-9 { return true }
        return false
    }

    // MARK: Second look

    /// Whether a burst falls back honestly: it was searched for a small moving subject (every frame carries the
    /// second look's mark) and nothing was found, it is not a person or animal burst, and either it is not a scene and
    /// no frame has any subject (measured on the centre stand-in), or it reads as a scene in which something compact
    /// moved (a subject was there but could not be followed). A still landscape keeps its scene judgement. Pure.
    static func honestFallback(_ analyses: [FrameAnalysis], kind: SubjectKindEvidence?) -> Bool {
        guard analyses.count > 1, analyses.allSatisfy({ $0.secondLook != nil }),
              analyses.allSatisfy({ $0.secondLook?.burstFound == false }) else { return false }
        if let kind, kind.kind == .person || kind.kind == .animal { return false }
        let scene = kind?.kind.isScene ?? false
        // A still landscape or building judged across the frame is what it should be; a scene only falls back when
        // something compact moved in it that could not be followed.
        if scene { return kind?.source != .you && analyses.contains { $0.secondLook?.movement == true } }
        return analyses.allSatisfy { $0.subjectMethod == .centre }
    }

    // MARK: Subject kinds

    /// Whether reasons may name the burst's kind as the subject ("on the plant"): not for a plant or object
    /// classified with less than `namedKindMinConfidence`, nor when a frame's classification mentions a
    /// creature that was not chosen as the subject (the plant is then probably the background).
    static func namesSubject(_ kind: SubjectKindEvidence?, analyses: [FrameAnalysis], config: SubjectFocusConfig) -> Bool {
        guard let kind, kind.source != .you else { return true }
        switch kind.kind {
        case .plant, .object:
            guard kind.confidence >= config.namedKindMinConfidence else { return false }
            let creature = analyses.compactMap { $0.subjectFocus?.frameCreature }.max() ?? 0
            return creature < config.frameCreatureEvidence
        default:
            return true
        }
    }

    /// The burst's kind: your "Treat as" choice, else the frames' evidence (nil when no frame has any), with the
    /// burst's stored species result applied (`SpeciesKindRule`; nil when identification is off).
    static func effectiveKind(_ analyses: [FrameAnalysis], override: SubjectKind?, species: SpeciesEvidence? = nil) -> SubjectKindEvidence? {
        let detected = SubjectKindClassifier.burstKind(analyses.compactMap(\.kind))
        guard let override else { return SpeciesKindRule.apply(detected: detected, frames: analyses, species: species) }
        var chosen = SubjectKindEvidence(kind: override, confidence: 1, source: .you)
        if override == .plant {
            chosen.noun = detected?.kind == .plant ? detected?.noun : SubjectKindClassifier.plantNoun(analyses.flatMap { $0.kind?.labels ?? [] })
        }
        return chosen
    }

    /// Landscape: whole-frame detail × (1 − w + w × min(1, corners / centre)); architecture: whole-frame
    /// detail. nil without scene measures or detail.
    static func sceneSharpness(_ analysis: FrameAnalysis, kind: SubjectKind, config: SubjectKindConfig) -> Double? {
        guard let scene = analysis.scene, scene.frameDetail > 0 else { return nil }
        guard kind == .landscape else { return scene.frameDetail }
        let corners = min(1, max(0, scene.cornerToCentre ?? 1))
        return scene.frameDetail * (1 - config.cornerWeight + config.cornerWeight * corners)
    }

    /// Tilt used for a kind: the horizon for landscapes; verticals (else the horizon) for architecture.
    static func tilt(_ analysis: FrameAnalysis, kind: SubjectKind) -> Double? {
        guard let scene = analysis.scene else { return nil }
        switch kind {
        case .landscape: return scene.horizonTilt
        case .architecture: return scene.verticalTilt ?? scene.horizonTilt
        default: return nil
        }
    }

    /// Kind-specific facts per frame, relative to the burst.
    static func kindMeasures(_ analysed: [(CullContentID, FrameAnalysis)], kind evidence: SubjectKindEvidence?,
                             missed: Set<CullContentID> = [],
                             config: SubjectKindConfig) -> [CullContentID: (why: CullKindWhy, analysis: FrameAnalysis)] {
        guard let evidence else { return [:] }
        let kind = evidence.kind
        var result: [CullContentID: (why: CullKindWhy, analysis: FrameAnalysis)] = [:]
        let count = analysed.count
        // Plants: cleanest separation and where focus landed.
        let ratios = analysed.compactMap { $0.1.subjectMethod != .centre ? $0.1.subjectToBackground : nil }
        let bestRatio = ratios.max()
        let peaks: [CullContentID: Int] = Dictionary(analysed.compactMap { (id, analysis) -> (CullContentID, Int)? in
            guard let grid = analysis.focusGrid, grid.count == 9,
                  let best = grid.indices.max(by: { grid[$0] < grid[$1] }), grid[best] > 0 else { return nil }
            return (id, best)
        }, uniquingKeysWith: { first, _ in first })
        var peakCounts: [Int: Int] = [:]
        for cell in peaks.values { peakCounts[cell, default: 0] += 1 }
        let modeCell = peakCounts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
        // Scenes: tilt of every frame.
        let tilts: [CullContentID: Double] = Dictionary(analysed.compactMap { (id, analysis) -> (CullContentID, Double)? in
            tilt(analysis, kind: kind).map { (id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        let bestContrast = analysed.compactMap { $0.1.scene?.contrastRange }.max()

        for (id, analysis) in analysed {
            var why = CullKindWhy(kind: kind, noun: evidence.noun, source: evidence.source)
            switch kind {
            case .plant:
                // Never for a frame whose focus missed the subject (its background is the sharp part).
                if count > 1, !missed.contains(id), let ratio = analysis.subjectToBackground, analysis.subjectMethod != .centre,
                   let bestRatio, ratio >= bestRatio, ratio > 1, ratios.count > 1 {
                    why.cleanestSeparation = true
                }
                if count >= 3, let cell = peaks[id], let mode = modeCell, mode.value * 2 >= count, cell != mode.key {
                    why.focusShifted = true
                }
            case .landscape, .architecture:
                if let t = tilts[id] {
                    why.tilt = t
                    why.level = abs(t) <= config.tiltTolerance
                    let others = tilts.filter { $0.key != id }
                    why.othersMeasured = others.count
                    why.othersTilted = others.values.filter { abs($0) > config.tiltTolerance }.count
                }
                if kind == .landscape, let scene = analysis.scene {
                    why.skyClipped = scene.skyClipped
                    why.skyClean = scene.skyClipped <= config.skyClipTolerance
                    if count > 1, let bestContrast, bestContrast > 0, scene.contrastRange >= bestContrast {
                        why.mostContrast = true
                    }
                }
                if kind == .architecture, let convergence = analysis.scene?.verticalConvergence {
                    why.convergence = convergence
                    why.verticalsStraight = convergence <= config.convergenceTolerance && (why.level ?? true)
                }
            default:
                break
            }
            result[id] = (why, analysis)
        }
        return result
    }

    /// Score change and penalties from the kind-specific facts (weights in `SubjectKindConfig`).
    static func kindAdjustment(_ why: CullKindWhy, config: SubjectKindConfig) -> (score: Double, penalties: [CullPenalty]) {
        var score = 0.0
        var penalties: [CullPenalty] = []
        if why.cleanestSeparation { score += config.separationBonus }
        if why.focusShifted {
            score -= config.focusShiftPenalty
            penalties.append(.focusShifted)
        }
        if let tilt = why.tilt, abs(tilt) > config.tiltTolerance {
            score -= min(config.maxTiltPenalty, config.tiltPenaltyPerDegree * (abs(tilt) - config.tiltTolerance))
            penalties.append(.tilted)
        }
        if let convergence = why.convergence, convergence > config.convergenceTolerance {
            score -= min(config.maxConvergencePenalty, config.convergencePenaltyPerDegree * (convergence - config.convergenceTolerance))
            penalties.append(.convergingVerticals)
        }
        if let sky = why.skyClipped, sky > config.skyClipTolerance {
            score -= config.skyClipPenalty * min(1, (sky - config.skyClipTolerance) / 0.05)
            penalties.append(.skyClipped)
        }
        if why.mostContrast { score += config.contrastBonus }
        return (score, penalties)
    }

    /// The learned aesthetic score's rank within the burst (0...1), for frames that all have it; only for
    /// kinds without people (faces rule people photos).
    static func modelTieBreak(_ analysed: [(CullContentID, FrameAnalysis)], kind: SubjectKind?) -> [CullContentID: Double] {
        guard analysed.count > 1, kind != .person else { return [:] }
        let key = BestSignal.learnedAesthetic.rawValue
        let values = analysed.compactMap { (id, analysis) -> (CullContentID, Double)? in analysis.modelScores?[key].map { (id, $0) } }
        guard values.count == analysed.count else { return [:] }
        return BestOfDay.rankNormalise(Dictionary(values, uniquingKeysWith: { first, _ in first }))
    }
}
