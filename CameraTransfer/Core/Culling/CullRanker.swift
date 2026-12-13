import Foundation

/// A frame's standing within its burst.
struct FrameRank: Hashable, Sendable {
    /// Relative score (best usable frame ≈ 1 + bonuses); only comparable within the burst.
    var score: Double
    /// Subject sharpness relative to the sharpest frame of the burst (0...1).
    var relativeSharpness: Double
    /// 1 = sharpest subject in the burst.
    var sharpnessRank: Int
    var suggestion: CullSuggestion
    /// Why points were taken off (or why it is unusable).
    var reasons: [String]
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

    /// Ranks `frameIDs`. Frames without analysis are `.pending` (or `.failed` when listed in `failed`).
    static func rank(frameIDs: [CullContentID],
                     analyses: [CullContentID: FrameAnalysis],
                     failed: Set<CullContentID> = [],
                     config: CullConfig) -> [CullContentID: FrameRank] {
        var result: [CullContentID: FrameRank] = [:]
        let analysed = frameIDs.compactMap { id in analyses[id].map { (id, $0) } }
        for id in frameIDs where analyses[id] == nil {
            result[id] = FrameRank(score: -10, relativeSharpness: 0, sharpnessRank: frameIDs.count,
                                   suggestion: failed.contains(id) ? .failed : .pending, reasons: [])
        }
        guard !analysed.isEmpty else { return result }

        let maxSharpness = analysed.map { $0.1.subjectSharpness }.max() ?? 0
        let maxArea = analysed.map { $0.1.subjectArea }.max() ?? 0
        let medianAnisotropy = BurstGrouper.median(analysed.map { $0.1.motionAnisotropy }) ?? 0
        let hasAesthetics = analysed.allSatisfy { $0.1.aesthetics != nil }

        var scored: [(id: CullContentID, analysis: FrameAnalysis, score: Double, relative: Double, reasons: [String], unusable: Bool)] = []
        for (id, analysis) in analysed {
            var reasons: [String] = []
            let relative = maxSharpness > 0 ? analysis.subjectSharpness / maxSharpness : 0
            // Halving the sharpness costs 0.5.
            var score = 1 + 0.5 * log2(max(relative, 1.0 / 64))

            let motionExcess = analysis.motionAnisotropy - medianAnisotropy - config.motionTolerance
            if analysed.count > 1, motionExcess > 0 {
                score -= min(0.3, motionExcess * 1.5)
                reasons.append("Possible motion blur")
            }
            if analysis.clippedHighlights > config.clippedTolerance {
                score -= min(0.2, analysis.clippedHighlights - config.clippedTolerance)
                reasons.append("Clipped highlights on the subject")
            }
            if analysis.subjectMethod != .centre && analysis.subjectTouchesEdge {
                score -= 0.08
                reasons.append("Subject cut off by the frame edge")
            }
            if analysis.subjectMethod != .centre, let ratio = analysis.subjectToBackground, ratio < config.backgroundFocusRatio {
                score -= 0.1
                reasons.append("Background sharper than the subject")
            }
            if maxArea > 0 {
                score += 0.05 * analysis.subjectArea / maxArea
            }
            if hasAesthetics, let aesthetics = analysis.aesthetics {
                score += 0.04 * (min(1, max(-1, aesthetics)) + 1) / 2
            }
            if let face = analysis.faceQuality {
                score += 0.1 * min(1, max(0, face))
            }
            var unusable = false
            if let reason = unusableReason(analysis, config: config) {
                unusable = true
                reasons.insert(reason, at: 0)
            }
            if analysis.lowConfidence {
                reasons.append("Judged from a small preview")
            }
            scored.append((id: id, analysis: analysis, score: score, relative: relative, reasons: reasons, unusable: unusable))
        }

        // Sharpness rank (1 = sharpest).
        let bySharpness = scored.sorted { lhs, rhs in
            lhs.analysis.subjectSharpness != rhs.analysis.subjectSharpness
                ? lhs.analysis.subjectSharpness > rhs.analysis.subjectSharpness
                : lhs.id < rhs.id
        }
        var sharpnessRank: [CullContentID: Int] = [:]
        for (index, entry) in bySharpness.enumerated() {
            sharpnessRank[entry.id] = index + 1
        }

        let byScore = scored.sorted { lhs, rhs in
            if lhs.unusable != rhs.unusable { return !lhs.unusable }
            return lhs.score != rhs.score ? lhs.score > rhs.score : lhs.id < rhs.id
        }
        let wanted = keeperCount(burstSize: frameIDs.count, config: config)
        let bestScore = byScore.first { !$0.unusable }?.score
        var picks: [(id: CullContentID, analysis: FrameAnalysis)] = []

        for entry in byScore {
            var suggestion: CullSuggestion
            if entry.unusable {
                suggestion = .unusable
            } else if let bestScore {
                if picks.count < wanted && (picks.isEmpty || entry.score >= bestScore - config.pickMaxDrop) {
                    suggestion = .best
                } else if entry.score >= bestScore - config.keepMargin {
                    let duplicate = picks.contains { pick in
                        guard let a = pick.analysis.featurePrint, let b = entry.analysis.featurePrint,
                              let d = FeaturePrintMath.distance(a, b) else { return false }
                        return d < config.nearDuplicateDistance
                    }
                    suggestion = duplicate ? .nearDuplicate : .keep
                } else {
                    suggestion = .soft
                }
            } else {
                suggestion = .unusable
            }
            if suggestion == .best {
                picks.append((id: entry.id, analysis: entry.analysis))
            }
            result[entry.id] = FrameRank(score: entry.score,
                                         relativeSharpness: entry.relative,
                                         sharpnessRank: sharpnessRank[entry.id] ?? frameIDs.count,
                                         suggestion: suggestion,
                                         reasons: entry.reasons)
        }
        return result
    }
}
