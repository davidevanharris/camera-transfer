import Foundation

// Focus stacks / focus brackets. The frames of a stack are focused at different depths on purpose, so they
// are not ranked like a burst. Detection uses documented metadata where it exists and an image heuristic
// otherwise:
// - Camera mode: Olympus / OM System cameras record focus bracketing in the maker note's DriveMode, and
//   mark the in-camera stacked result ("focus-stacked from N images"). The app reads those bytes itself
//   (`OlympusMakerNote`); these cameras write no EXIF SubjectDistance, so this is what identifies their
//   stacks. ImageIO's own Olympus maker-note dictionary has no documented keys and is not used.
// - Metadata: EXIF SubjectDistance (when the camera writes it) stepping monotonically with the same
//   exposure (EXIF ExposureTime, FNumber, ISOSpeedRatings, FocalLength); the in-camera stacked result is
//   recognised by its pixel size differing from the source frames (the camera crops it slightly).
// - Heuristic: a quick sequence with the same framing (feature prints and subject position) and the same
//   exposure, whose sharpest region (3×3 grid of detail) moves steadily in one direction.

enum FocusStackOption: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Keep every source frame and the stacked result.
    case keepAll
    /// Keep the stacked result and the single best source frame; set the other sources aside.
    case resultAndBest

    var id: String { rawValue }

    var label: String {
        switch self {
        case .keepAll: return "Keep all frames"
        case .resultAndBest: return "Keep stacked result + best source"
        }
    }
}

enum FocusStackEvidence: String, Codable, Sendable {
    /// The camera recorded focus bracketing / a focus-stacked result for these frames.
    case cameraMode
    /// Focus distance in EXIF steps through the set.
    case metadata
    /// Same framing and exposure, the sharp region moves steadily: "Looks like a focus stack".
    case heuristic
    /// The user chose "Treat as focus stack".
    case manual
}

/// A detected focus-stack set within a burst.
struct FocusStackSet: Hashable, Sendable {
    /// Source frames in capture order.
    var sources: [CullContentID]
    /// The stacked result, when found.
    var result: CullContentID?
    /// The result was recognised from metadata (its size), not only guessed as the last, most evenly sharp frame.
    var resultCertain: Bool
    var evidence: FocusStackEvidence

    var count: Int { sources.count + (result == nil ? 0 : 1) }
    var frameIDs: [CullContentID] { sources + (result.map { [$0] } ?? []) }
}

/// One frame as stack detection sees it.
struct FocusStackFrame: Sendable {
    let id: CullContentID
    let time: Double?
    let shot: CullShotInfo?
    /// 3×3 detail grid, row-major (see `FrameAnalysis.focusGrid`).
    let focusGrid: [Double]?
    let subjectCentre: NormPoint?
    let featurePrint: Data?
}

enum FocusStackDetector {
    /// Frames closer than this in time (s) can be one stack.
    static let maxGap = 2.0
    /// Same framing: feature-print distance between consecutive frames at most this.
    static let sameFraming = 0.2
    /// The subject box centre moves at most this (fraction of the frame) across the set.
    static let maxSubjectShift = 0.05
    /// The sharp region must travel at least this far (fraction of the frame) ...
    static let minFocusTravel = 0.15
    /// ... never stepping back by more than this.
    static let maxFocusReversal = 0.03
    /// A stacked result is cropped by up to this fraction of the source size.
    static let maxResultCrop = 0.2

    /// Detects a focus stack among `frames` (one burst, any order). Nil when it does not look like one.
    static func detect(_ frames: [FocusStackFrame]) -> FocusStackSet? {
        let ordered = sorted(frames)
        if let set = fromCameraMode(ordered) { return set }
        guard ordered.count >= 3 else { return nil }
        let (result, certain) = stackedResult(ordered)
        let sources = ordered.filter { $0.id != result }
        guard sources.count >= 2, timesAreClose(sources), exposureIsConstant(sources) else { return nil }
        if focusDistanceSteps(sources) {
            return FocusStackSet(sources: sources.map(\.id), result: result, resultCertain: certain, evidence: .metadata)
        }
        guard sources.count >= 3, sameFraming(sources), focusTravels(sources) else { return nil }
        return FocusStackSet(sources: sources.map(\.id), result: result, resultCertain: certain, evidence: .heuristic)
    }

    /// What the camera recorded: the frames it took in focus bracketing are the sources, the frame it marked
    /// as focus-stacked is the result. Frames of the burst taken in another mode are left out of the set.
    /// When only the stacked result is marked (no bracketing flag on the others), the frames just before
    /// it are its sources, as many as the camera says it stacked.
    static func fromCameraMode(_ ordered: [FocusStackFrame]) -> FocusStackSet? {
        let marked = ordered.last(where: { $0.shot?.drive?.stackedFrom != nil })
        var sources = ordered.filter { $0.shot?.drive?.isFocusBracketSource == true && $0.id != marked?.id }
        if sources.count < 2, let marked, let stacked = marked.shot?.drive?.stackedFrom {
            let others = ordered.filter { $0.id != marked.id && $0.shot?.drive?.stackedFrom == nil }
            guard others.count >= 2, others.count <= stacked, timesAreClose(others) else { return nil }
            sources = others
        }
        guard sources.count >= 2 else { return nil }
        var result = marked?.id
        var certain = marked != nil
        // No marked result: a single following frame the camera cropped is the stacked result.
        if result == nil, let last = ordered.last, last.shot?.drive?.isFocusBracketSource != true,
           ordered.filter({ $0.shot?.drive?.isFocusBracketSource != true }).count == 1 {
            let (found, sure) = stackedResult(sources + [last])
            if sure, found == last.id {
                result = found
                certain = true
            }
        }
        return FocusStackSet(sources: sources.map(\.id), result: result, resultCertain: certain, evidence: .cameraMode)
    }

    /// The user's "Treat as focus stack": every frame is a source except a recognisable result.
    static func manual(_ frames: [FocusStackFrame]) -> FocusStackSet {
        let ordered = sorted(frames)
        var result: CullContentID?
        var certain = false
        if ordered.count >= 3 { (result, certain) = stackedResult(ordered) }
        return FocusStackSet(sources: ordered.filter { $0.id != result }.map(\.id), result: result,
                             resultCertain: certain, evidence: .manual)
    }

    static func sorted(_ frames: [FocusStackFrame]) -> [FocusStackFrame] {
        frames.sorted { lhs, rhs in
            switch (lhs.time, rhs.time) {
            case let (l?, r?) where l != r: return l < r
            case (nil, _?): return false
            case (_?, nil): return true
            default: return lhs.id < rhs.id
            }
        }
    }

    /// The last frame, when its pixel size is a little smaller than every other frame's (certain), or when
    /// it is clearly the most evenly sharp frame of the set (probable). Nil otherwise.
    static func stackedResult(_ ordered: [FocusStackFrame]) -> (CullContentID?, Bool) {
        guard let last = ordered.last, ordered.count >= 3 else { return (nil, false) }
        let others = ordered.dropLast()
        if let size = pixelSize(last), others.allSatisfy({ pixelSize($0) != nil }) {
            let cropped = others.allSatisfy { other in
                guard let source = pixelSize(other) else { return false }
                let w = Double(size.0) / Double(source.0)
                let h = Double(size.1) / Double(source.1)
                return w <= 1 && h <= 1 && (w < 1 || h < 1) && w >= 1 - maxResultCrop && h >= 1 - maxResultCrop
            }
            if cropped { return (last.id, true) }
        }
        // Probable: the last frame is sharp across far more of the grid than any source.
        guard let lastSpread = spread(last.focusGrid) else { return (nil, false) }
        let spreads = others.compactMap { spread($0.focusGrid) }
        guard spreads.count == others.count, let best = spreads.max(), lastSpread >= best * 1.5, lastSpread >= 0.5 else {
            return (nil, false)
        }
        return (last.id, false)
    }

    static func pixelSize(_ frame: FocusStackFrame) -> (Int, Int)? {
        guard let w = frame.shot?.pixelWidth, let h = frame.shot?.pixelHeight, w > 0, h > 0 else { return nil }
        return (w, h)
    }

    static func timesAreClose(_ frames: [FocusStackFrame]) -> Bool {
        for index in 1..<frames.count {
            guard let a = frames[index - 1].time, let b = frames[index].time, b - a >= 0, b - a <= maxGap else { return false }
        }
        return true
    }

    /// Every pair of frames with exposure data has the same exposure (frames without data do not count against).
    static func exposureIsConstant(_ frames: [FocusStackFrame]) -> Bool {
        let shots = frames.compactMap(\.shot)
        guard let first = shots.first else { return true }
        return shots.dropFirst().allSatisfy { first.sameExposure(as: $0) != false }
    }

    /// EXIF SubjectDistance known for every source, at least 3 distinct values, strictly monotonic.
    static func focusDistanceSteps(_ frames: [FocusStackFrame]) -> Bool {
        let distances = frames.compactMap { $0.shot?.subjectDistance }
        guard distances.count == frames.count, Set(distances).count >= 3 else { return false }
        let steps = zip(distances, distances.dropFirst()).map { $1 - $0 }
        return steps.allSatisfy { $0 > 0 } || steps.allSatisfy { $0 < 0 }
    }

    static func sameFraming(_ frames: [FocusStackFrame]) -> Bool {
        for index in 1..<frames.count {
            guard let a = frames[index - 1].featurePrint, let b = frames[index].featurePrint,
                  let d = FeaturePrintMath.distance(a, b), d <= sameFraming else { return false }
        }
        let centres = frames.compactMap(\.subjectCentre)
        guard centres.count == frames.count, let first = centres.first else { return false }
        return centres.allSatisfy { $0.distance(to: first) <= maxSubjectShift }
    }

    /// The sharp region's centroid moves at least `minFocusTravel` in one direction without stepping back.
    static func focusTravels(_ frames: [FocusStackFrame]) -> Bool {
        let centroids = frames.compactMap { centroid($0.focusGrid) }
        guard centroids.count == frames.count, let first = centroids.first, let last = centroids.last else { return false }
        let dx = last.x - first.x
        let dy = last.y - first.y
        let travel = (dx * dx + dy * dy).squareRoot()
        guard travel >= minFocusTravel else { return false }
        let ux = dx / travel, uy = dy / travel
        let projections = centroids.map { ($0.x - first.x) * ux + ($0.y - first.y) * uy }
        return zip(projections, projections.dropFirst()).allSatisfy { $1 - $0 >= -maxFocusReversal }
    }

    /// Detail-weighted centre of a 3×3 grid (cells above the grid's minimum), in frame coordinates.
    static func centroid(_ grid: [Double]?) -> NormPoint? {
        guard let grid, grid.count == 9, let low = grid.min() else { return nil }
        var sx = 0.0, sy = 0.0, total = 0.0
        for (index, value) in grid.enumerated() {
            let w = max(0, value - low)
            sx += w * (Double(index % 3) + 0.5) / 3
            sy += w * (Double(index / 3) + 0.5) / 3
            total += w
        }
        guard total > 0 else { return nil }
        return NormPoint(x: sx / total, y: sy / total)
    }

    /// Fraction of cells at least half as sharp as the sharpest cell (1 = evenly sharp everywhere).
    static func spread(_ grid: [Double]?) -> Double? {
        guard let grid, grid.count == 9, let high = grid.max(), high > 0 else { return nil }
        return Double(grid.filter { $0 >= high / 2 }.count) / 9
    }
}

/// Facts about a frame's role in a focus stack, for the explanation.
struct CullStackWhy: Hashable, Sendable {
    var count: Int
    var evidence: FocusStackEvidence
    var option: FocusStackOption
    var isResult: Bool
    var resultCertain: Bool
    var hasResult: Bool
    var isBestSource: Bool
}

enum FocusStackDecider {
    /// Suggestions for a stack set. The stacked result is the best pick; the best source frame (by the
    /// usual measures, `bestSource`) is a pick too; other sources are kept (`keepAll`) or set aside.
    static func suggestions(_ set: FocusStackSet, option: FocusStackOption, bestSource: CullContentID?) -> [CullContentID: CullSuggestion] {
        var result: [CullContentID: CullSuggestion] = [:]
        if let stacked = set.result { result[stacked] = .best }
        for id in set.sources {
            if id == bestSource {
                result[id] = .best
            } else {
                result[id] = option == .keepAll ? .keep : .stackExtra
            }
        }
        return result
    }

    static func why(for id: CullContentID, in set: FocusStackSet, option: FocusStackOption, bestSource: CullContentID?) -> CullStackWhy {
        CullStackWhy(count: set.count, evidence: set.evidence, option: option, isResult: id == set.result,
                     resultCertain: set.resultCertain, hasResult: set.result != nil, isBestSource: id == bestSource)
    }
}

/// Re-ranks a focus stack: the best source frame is chosen among the sources by the usual measures
/// (sharpness on the subject, eye, motion...), then the stack choice decides the suggestions.
enum FocusStackRanking {
    static func bestSource(_ set: FocusStackSet, sourceRanks: [CullContentID: FrameRank]) -> CullContentID? {
        set.sources.filter { sourceRanks[$0]?.suggestion == .best }
            .max { (sourceRanks[$0]?.score ?? -10) < (sourceRanks[$1]?.score ?? -10) }
    }

    static func apply(_ set: FocusStackSet,
                      option: FocusStackOption,
                      ranks: [CullContentID: FrameRank],
                      analyses: [CullContentID: FrameAnalysis],
                      failed: Set<CullContentID>,
                      config: CullConfig) -> [CullContentID: FrameRank] {
        var result = ranks
        let sourceRanks = CullRanker.rank(frameIDs: set.sources, analyses: analyses, failed: failed, config: config)
        let best = bestSource(set, sourceRanks: sourceRanks)
        let suggestions = FocusStackDecider.suggestions(set, option: option, bestSource: best)
        for id in set.frameIDs {
            guard var rank = sourceRanks[id] ?? ranks[id] else { continue }
            if rank.suggestion != .pending && rank.suggestion != .failed, let suggestion = suggestions[id] {
                rank.suggestion = suggestion
            }
            rank.why.stack = FocusStackDecider.why(for: id, in: set, option: option, bestSource: best)
            result[id] = rank
        }
        return result
    }
}
