import Foundation

// Which region is the subject, and whether focus landed on it.
//
// 1. Subject choice: Vision gives several candidate regions (foreground instances, objectness saliency
//    boxes, a cat / dog pose box). The largest is not always the subject: a small bird in front of a wall
//    of sharp roots is a few percent of the frame, the roots are most of it. When Vision's image
//    classifier, run on a candidate's region, says the region shows a creature (an animal or a person),
//    that candidate is the subject however small it is. Otherwise the old order applies (largest
//    foreground instance, then pose, then the largest salient box).
// 2. Missed focus: the subject's edge acuity (`EdgeAcuity`: how crisp its strongest edges are, which does
//    not depend on how much texture it has) is compared with the crispest grid cell elsewhere in the
//    frame, both measured on the same working-size image. A subject clearly softer than the crispest
//    area outside it means focus is somewhere else (usually the background).
//
// Pure and unit-tested; the Vision calls live in `VisionFrameAnalyzer`. Every threshold is a first guess.

/// Thresholds for subject choice and the missed-focus rule.
struct SubjectFocusConfig: Equatable, Sendable {
    /// A candidate region whose own classification names a creature at least this confidently is the subject.
    var regionCreatureMinConfidence = 0.3
    /// ... or this confidently, when the whole frame's classification also mentions a creature.
    var regionCreatureMinWithFrameEvidence = 0.15
    /// Whole-frame creature score that counts as "the frame mentions a creature".
    var frameCreatureEvidence = 0.1
    /// Candidates smaller than this (fraction of the frame) are too small to measure (about 30 × 30 px on a
    /// 2048 px working image). Kept far below the old 0.0005 so small birds are not dropped.
    var minCandidateArea = 0.0002
    /// At most this many candidate regions are classified per frame (cost).
    var maxClassifiedCandidates = 4
    /// The subject's acuity below this fraction of the crispest area elsewhere: focus missed the subject.
    /// Acuity runs from about 0.5 (edges several pixels wide) to 1 (crisp), so 0.8 is a clear gap.
    var missedFocusRatio = 0.8
    /// The area elsewhere must be at least this crisp to count as "in focus" (a soft frame with a slightly
    /// less soft background is not a missed-focus frame, just a soft one).
    var elsewhereMinAcuity = 0.85
    /// ... and have real edges: a peak gradient (luma per pixel, at the coarse scale) of at least this and
    /// at least `noiseFactor` × the noise level, so grain on flat water does not count as crisp.
    var elsewhereMinPeak = 0.03
    var noiseFactor = 5.0
    /// The subject needs this much structure at 4x (see `EdgeAcuity.Result.structure`): at least
    /// `elsewhereMinPeak` and `structureNoiseFactor` x the noise level. Smaller than `noiseFactor` because at 4x
    /// grain is averaged over 16 pixels (its strongest gradients there are under 1 x the noise level).
    var structureNoiseFactor = 2.0
    /// Score taken off a frame whose focus missed the subject.
    var missedFocusPenalty = 0.3
    /// Grid used for "the sharpest area elsewhere" (cells per side).
    var gridCells = 4
    /// A grid cell overlapping the (padded) subject box by more than this share of the cell is not "elsewhere".
    var maxCellOverlap = 0.02
    /// Plant / object kinds below this confidence are not named as the subject in reasons.
    var namedKindMinConfidence = 0.6
    /// A foreground instance outlines a box-shaped subject when at least this share of the instance's box lies
    /// inside the subject box ...
    var outlineInside = 0.6
    /// ... and the shared part covers at least this share of the subject box.
    var outlineCover = 0.25

    static let standard = SubjectFocusConfig()
}

/// Where a subject candidate came from.
enum SubjectCandidateSource: String, Codable, Hashable, Sendable {
    case foregroundInstance
    case animalPose
    case saliency
    /// A model detector's box (Cull Settings › Subject detector).
    case detector
    /// The burst's second look (a small moving subject; SmallSubjectSearch.swift).
    case burstTrack
}

/// One candidate region and, when it was classified, what Vision's classifier said about it.
struct SubjectCandidate: Hashable, Sendable {
    var box: NormRect
    /// Mask area (instances) or box area, as a fraction of the frame.
    var area: Double
    var source: SubjectCandidateSource
    /// Foreground instance label in Vision's mask (instances only).
    var instance: Int?
    /// Best animal / person score of the region's classification (nil: not classified).
    var creature: SubjectCreature?
}

/// A creature named by the classifier: animal or person, how sure, and a noun for reasons ("bird").
struct SubjectCreature: Codable, Hashable, Sendable {
    var kind: SubjectKind
    var confidence: Double
    /// "bird", "animal", "person".
    var noun: String

    /// The strongest animal or person reading of classifier labels; nil when there is none.
    static func from(_ labels: [SubjectLabel]) -> SubjectCreature? {
        let scores = SubjectKindClassifier.scores(labels)
        let animal = scores[.animal] ?? 0
        let person = scores[.person] ?? 0
        guard max(animal, person) > 0 else { return nil }
        if person > animal { return SubjectCreature(kind: .person, confidence: person, noun: "person") }
        return SubjectCreature(kind: .animal, confidence: animal, noun: birdLike(labels) ? "bird" : "animal")
    }

    /// Words that make an animal label a bird label.
    static let birdWords: Set<String> = ["bird", "heron", "egret", "duck", "goose", "swan", "owl", "eagle", "hawk",
                                         "raptor", "parrot", "penguin", "gull", "seagull", "hummingbird", "songbird",
                                         "pigeon", "crow", "kingfisher", "stork", "crane", "pelican", "flamingo",
                                         "sparrow", "finch", "woodpecker", "falcon", "vulture", "cormorant", "ibis"]

    /// The best animal label is a bird label (a bird label at least as strong as any other animal label).
    static func birdLike(_ labels: [SubjectLabel]) -> Bool {
        func parts(_ label: SubjectLabel) -> [String] {
            label.identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" })
                .map { SubjectKindClassifier.singular(String($0)) }
        }
        let table = SubjectKindClassifier.words[.animal] ?? [:]
        let animalLabels = labels.filter { label in parts(label).contains { table[$0] != nil || birdWords.contains($0) } }
        guard let best = animalLabels.max(by: { $0.confidence < $1.confidence }) else { return false }
        let bird = animalLabels.filter { parts($0).contains { birdWords.contains($0) } }.map(\.confidence).max() ?? 0
        return bird > 0 && bird >= best.confidence - 1e-9
    }
}

enum SubjectChooser {
    /// Candidates worth classifying: big enough to measure, near-duplicates (IoU above 0.5) merged, salient
    /// boxes and the pose box first (they tend to find animals), then instances, largest first. Small
    /// candidates are not dropped for being small.
    static func classificationOrder(_ candidates: [SubjectCandidate], config: SubjectFocusConfig = .standard) -> [SubjectCandidate] {
        let usable = candidates.filter { $0.area >= config.minCandidateArea && $0.box.area > 0 }
        func priority(_ source: SubjectCandidateSource) -> Int {
            switch source {
            case .animalPose: return 0
            case .saliency: return 1
            case .foregroundInstance: return 2
            case .detector, .burstTrack: return 3
            }
        }
        let ordered = usable.sorted { lhs, rhs in
            priority(lhs.source) != priority(rhs.source) ? priority(lhs.source) < priority(rhs.source) : lhs.area > rhs.area
        }
        var kept: [SubjectCandidate] = []
        for candidate in ordered where !kept.contains(where: { VisionFrameAnalyzer.overlap($0.box, candidate.box) > 0.5 }) {
            kept.append(candidate)
        }
        return Array(kept.prefix(config.maxClassifiedCandidates))
    }

    /// The candidate that is the subject. A classified creature wins (most confident first, then the
    /// larger); without one: the largest foreground instance, then the pose box, then the largest salient
    /// box. nil when nothing is usable (the analyser then measures the centre).
    static func choose(_ candidates: [SubjectCandidate], frameCreature: Double,
                       config: SubjectFocusConfig = .standard) -> SubjectCandidate? {
        let usable = candidates.filter { $0.area >= config.minCandidateArea && $0.box.area > 0 }
        let threshold = frameCreature >= config.frameCreatureEvidence
            ? config.regionCreatureMinWithFrameEvidence : config.regionCreatureMinConfidence
        let creatures = usable.filter { ($0.creature?.confidence ?? 0) >= threshold }
        if let best = creatures.max(by: { lhs, rhs in
            let l = lhs.creature?.confidence ?? 0, r = rhs.creature?.confidence ?? 0
            return l != r ? l < r : lhs.area < rhs.area
        }) {
            return best
        }
        for source in [SubjectCandidateSource.foregroundInstance, .animalPose, .saliency] {
            // The old minimum size applies to the fallback order, as before.
            if let largest = usable.filter({ $0.source == source && $0.area >= 0.0005 }).max(by: { $0.area < $1.area }) {
                return largest
            }
        }
        return nil
    }

    /// The foreground instance that outlines a subject chosen as a box (salient object or pose): most of the
    /// instance lies inside the box (`outlineInside`) and it fills a fair share of it (`outlineCover`). The
    /// best covering one; nil when the subject is itself an instance or no instance matches.
    static func outline(for chosen: SubjectCandidate, among candidates: [SubjectCandidate],
                        config: SubjectFocusConfig = .standard) -> Int? {
        guard chosen.source != .foregroundInstance, chosen.box.area > 0 else { return nil }
        let matches = candidates.compactMap { candidate -> (instance: Int, cover: Double)? in
            guard candidate.source == .foregroundInstance, let instance = candidate.instance, candidate.box.area > 0 else { return nil }
            let shared = MissedFocus.intersection(candidate.box, chosen.box)
            guard shared >= config.outlineInside * candidate.box.area else { return nil }
            let cover = shared / chosen.box.area
            return cover >= config.outlineCover ? (instance, cover) : nil
        }
        return matches.max { $0.cover < $1.cover }?.instance
    }

    /// Whether `candidates` are worth classifying at all: two or more usable regions to choose between, or
    /// one small region in a frame whose classification mentions a creature.
    static func worthClassifying(_ candidates: [SubjectCandidate], frameCreature: Double,
                                 config: SubjectFocusConfig = .standard) -> Bool {
        let usable = classificationOrder(candidates, config: config)
        if usable.count >= 2 { return true }
        return usable.count == 1 && frameCreature >= config.frameCreatureEvidence
    }
}

/// What the analyser measured for the missed-focus rule (cached with the analysis).
struct SubjectFocusMeasure: Codable, Hashable, Sendable {
    /// Edge acuity of the subject (0.5 soft ... 1 crisp; nil when it has too few edges to judge).
    var subject: Double?
    /// The acuity of the crispest grid cell outside the subject on the same image (nil: no such cell).
    var elsewhere: Double?
    /// That cell (frame coordinates), for Details.
    var elsewhereBox: NormRect?
    /// How the subject was chosen: a classified creature region (`creature` set) or the fallback order.
    var creature: SubjectCreature?
    /// Best creature score of the whole frame's classification (0 when none).
    var frameCreature: Double = 0
}

enum MissedFocus {
    /// Grid cells (row-major, `cells` per side) that overlap `subject` by at most `maxCellOverlap` of their
    /// own area.
    static func cellsOutside(_ subject: NormRect, cells: Int, config: SubjectFocusConfig = .standard) -> [Int] {
        guard cells > 0 else { return [] }
        let side = 1 / Double(cells)
        return (0..<(cells * cells)).filter { index in
            let cell = NormRect(x: Double(index % cells) * side, y: Double(index / cells) * side, width: side, height: side)
            return intersection(cell, subject) <= config.maxCellOverlap * cell.area
        }
    }

    static func intersection(_ a: NormRect, _ b: NormRect) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
        let h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        return w > 0 && h > 0 ? w * h : 0
    }

    /// Whether focus missed the subject: the subject measured, the crispest area elsewhere clearly in focus,
    /// and the subject's acuity below `missedFocusRatio` of it.
    static func isMissed(_ measure: SubjectFocusMeasure?, config: SubjectFocusConfig = .standard) -> Bool {
        guard let measure, let subject = measure.subject, let elsewhere = measure.elsewhere,
              elsewhere >= config.elsewhereMinAcuity else { return false }
        return subject < config.missedFocusRatio * elsewhere
    }

    /// The least edge strength a region needs before its acuity counts: `elsewhereMinPeak`, and at least
    /// `noiseFactor` x the noise level.
    static func edgeFloor(noiseSigma: Double, config: SubjectFocusConfig = .standard) -> Double {
        max(config.elsewhereMinPeak, config.noiseFactor * noiseSigma)
    }

    /// The subject's acuity, or nil when it has too little structure to judge (a smooth white egret, smooth
    /// skin). Like the area elsewhere it needs real edges above the grain, but judged on the 4x structure:
    /// focus blur lowers the subject's fine edges and must not itself make the subject "unjudgeable". Without
    /// a structure value (too small a subject at 4x) the coarse peak and the elsewhere floor are used.
    static func subjectAcuity(_ result: EdgeAcuity.Result?, noiseSigma: Double, config: SubjectFocusConfig = .standard) -> Double? {
        guard let result else { return nil }
        if let structure = result.structure {
            let floor = max(config.elsewhereMinPeak, config.structureNoiseFactor * noiseSigma)
            return structure >= floor ? result.acuity : nil
        }
        return result.peak >= edgeFloor(noiseSigma: noiseSigma, config: config) ? result.acuity : nil
    }

    /// The whole measure on a frame image (`inside`: the subject's pixels, frame coordinates; `box`: its box).
    static func measure(_ image: LumaImage, inside: (Double, Double) -> Bool, box: NormRect,
                        config: SubjectFocusConfig = .standard) -> SubjectFocusMeasure {
        let measured = EdgeAcuity.measure(image, inside: inside, cells: config.gridCells)
        let noise = EdgeAcuity.flattestNoise(FocusMeasure.downsample2(image), cells: config.gridCells)
        let elsewhere = crispestElsewhere(measured.cells, subject: box, noiseSigma: noise, config: config)
        return SubjectFocusMeasure(subject: subjectAcuity(measured.subject, noiseSigma: noise, config: config),
                                   elsewhere: elsewhere?.acuity,
                                   elsewhereBox: elsewhere.map { cellBox($0.index, cells: config.gridCells) })
    }

    /// The crispest grid cell outside the subject with real edges (see `elsewhereMinPeak`): its index and
    /// acuity. Ties (crisp cells all read 1) go to the cell with the stronger edges.
    static func crispestElsewhere(_ cells: [EdgeAcuity.Result?], subject: NormRect, noiseSigma: Double,
                                  config: SubjectFocusConfig = .standard) -> (index: Int, acuity: Double)? {
        let side = Int(Double(cells.count).squareRoot().rounded())
        guard side > 0, side * side == cells.count else { return nil }
        let floor = edgeFloor(noiseSigma: noiseSigma, config: config)
        let eligible = cellsOutside(subject.padded(by: 0.1), cells: side, config: config).compactMap { index -> (Int, EdgeAcuity.Result)? in
            guard let result = cells[index], result.peak >= floor else { return nil }
            return (index, result)
        }
        guard let best = eligible.max(by: { lhs, rhs in
            lhs.1.acuity != rhs.1.acuity ? lhs.1.acuity < rhs.1.acuity : lhs.1.peak < rhs.1.peak
        }) else { return nil }
        return (best.0, best.1.acuity)
    }

    /// The box of grid cell `index` (`cells` per side).
    static func cellBox(_ index: Int, cells: Int) -> NormRect {
        let side = 1 / Double(cells)
        return NormRect(x: Double(index % cells) * side, y: Double(index / cells) * side, width: side, height: side)
    }

    /// The analysis-level rule: never for scenes or frames without a subject.
    static func isMissed(_ analysis: FrameAnalysis, kind: SubjectKind?, config: SubjectFocusConfig = .standard) -> Bool {
        if let kind, kind.isScene { return false }
        guard analysis.subjectMethod != .centre else { return false }
        return isMissed(analysis.subjectFocus, config: config)
    }

    /// The noun for missed-focus wording: "bird", "animal", "person", else "subject".
    static func noun(kind: SubjectKind?, noun: String?) -> String {
        switch kind {
        case .animal?: return noun ?? "animal"
        case .person?: return "person"
        default: return "subject"
        }
    }

    /// Caption of the one frame kept when every frame of a burst missed focus.
    static func allMissedSentence(noun: String, burstSize: Int) -> String {
        let first = "The \(noun) is soft in every frame; focus is on the background."
        return burstSize > 1 ? first + " This is the least soft of the \(burstSize) frames." : first
    }

    /// Short reason for a frame whose focus missed the subject.
    static func rejectReason(noun: String) -> String {
        "Focus is on the background, not the \(noun)."
    }
}

/// Edge acuity: how crisp a region's strongest edges are, independent of how much texture it has.
///
/// The strongest gradients (Sobel, per pixel) of the region are compared at two scales: as given and 2×
/// box-downsampled. A crisp edge (or crisp texture) has about the same peak gradient per pixel at both
/// scales (ratio about 1); an edge spread over w pixels has peak h / w at the fine scale and 2h / w at the
/// coarse one (ratio about 0.5). The mean of the top 1% of coarse gradients is compared with the mean of
/// the same number of edge pixels at the fine scale (twice as many: an edge is twice as long there).
/// Values are capped at 1, so fine texture does not read as "crisper than crisp".
enum EdgeAcuity {
    struct Result: Codable, Hashable, Sendable {
        /// 0.5 (soft) ... 1 (crisp).
        var acuity: Double
        /// Mean of the strongest coarse-scale gradients (luma per pixel): how much edge there is to judge.
        var peak: Double
        /// The same at 4x downsampling (nil when not measured): how much structure the region has. Focus blur
        /// barely lowers it (a blurred edge is still an edge at that scale), a smooth region (white feathers,
        /// smooth skin, sky) has little at any scale. Decides whether the subject can be judged at all.
        var structure: Double? = nil
    }

    /// Gradient magnitudes 0...0.75 in 512 bins.
    struct Histogram {
        static let binCount = 512
        static let top: Float = 0.75
        var bins = [Int](repeating: 0, count: Histogram.binCount)
        var count = 0

        mutating func add(_ magnitude: Float) {
            // Clamped before the conversion: Int(_:) of NaN, infinity or a huge value stops the app.
            guard magnitude.isFinite else { return }
            let index = Int(min(Float(Histogram.binCount - 1), max(0, magnitude / Histogram.top * Float(Histogram.binCount))))
            bins[index] += 1
            count += 1
        }

        /// Mean of the `n` largest values (bin centres).
        func topMean(_ n: Int) -> Double {
            guard n > 0, count > 0 else { return 0 }
            var remaining = min(n, count)
            let wanted = remaining
            var sum = 0.0
            for index in stride(from: Histogram.binCount - 1, through: 0, by: -1) where bins[index] > 0 {
                let take = min(remaining, bins[index])
                sum += Double(take) * (Double(index) + 0.5) / Double(Histogram.binCount) * Double(Histogram.top)
                remaining -= take
                if remaining == 0 { break }
            }
            return sum / Double(wanted)
        }
    }

    /// Minimum coarse-scale pixels in a region to judge it.
    static let minPixels = 64
    /// The most grid cells a side.
    static let maxCells = 32

    /// Acuity of the subject (`inside` true for its pixels, in normalised frame coordinates) and of each
    /// cell of a `cells` × `cells` grid, on `image` (a whole frame).
    static func measure(_ image: LumaImage, inside: (Double, Double) -> Bool, cells: Int) -> (subject: Result?, cells: [Result?]) {
        let cells = min(max(0, cells), maxCells)
        let fine = histograms(image, inside: inside, cells: cells)
        let half = FocusMeasure.downsample2(image)
        let coarse = histograms(half, inside: inside, cells: cells)
        let cellResults = (0..<(cells * cells)).map { result(fine: fine.cells[$0], coarse: coarse.cells[$0]) }
        var subject = result(fine: fine.subject, coarse: coarse.subject)
        // Structure of the subject at 4x (a sixteenth of the pixels: cheap), only where the coarse stencil stays
        // inside the subject (8 px in), so the outline and the background next to it do not count. Too few
        // pixels there: unknown.
        let dx = 8 / Double(max(1, image.width)), dy = 8 / Double(max(1, image.height))
        let deepInside: (Double, Double) -> Bool = { x, y in
            inside(x, y) && inside(x - dx, y) && inside(x + dx, y) && inside(x, y - dy) && inside(x, y + dy)
        }
        let quarter = histograms(FocusMeasure.downsample2(half), inside: deepInside, cells: 1).subject
        if quarter.count >= minPixels / 4 { subject?.structure = quarter.topMean(max(2, quarter.count / 100)) }
        return (subject, cellResults)
    }

    static func result(fine: Histogram, coarse: Histogram) -> Result? {
        guard coarse.count >= minPixels else { return nil }
        let k = max(4, coarse.count / 100)
        let peakCoarse = coarse.topMean(k)
        guard peakCoarse > 0 else { return nil }
        let peakFine = fine.topMean(2 * k)
        return Result(acuity: min(1, peakFine / peakCoarse), peak: peakCoarse)
    }

    /// Noise level of the flattest cell of a `cells` × `cells` grid (Immerkær's estimate per cell, the
    /// lowest one): fine texture such as leaves reads as "noise" to the estimate, a flat patch of water or
    /// sky does not, so the minimum is the better guess of the real noise.
    static func flattestNoise(_ image: LumaImage, cells: Int) -> Double {
        let w = image.width, h = image.height
        guard w >= 3, h >= 3, cells > 0, cells <= maxCells else { return 0 }
        var sums = [Double](repeating: 0, count: cells * cells)
        var counts = [Int](repeating: 0, count: cells * cells)
        image.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                let row = y * w
                let cellRow = min(cells - 1, y * cells / h)
                for x in 1..<(w - 1) {
                    let index = row + x
                    let a = p[index - w - 1] - 2 * p[index - w] + p[index - w + 1]
                    let b = -2 * p[index - 1] + 4 * p[index] - 2 * p[index + 1]
                    let c = p[index + w - 1] - 2 * p[index + w] + p[index + w + 1]
                    let cell = cellRow * cells + min(cells - 1, x * cells / w)
                    sums[cell] += Double(abs(a + b + c))
                    counts[cell] += 1
                }
            }
        }
        let sigmas = sums.indices.compactMap { counts[$0] > 0 ? (Double.pi / 2).squareRoot() / 6 * sums[$0] / Double(counts[$0]) : nil }
        return sigmas.min() ?? 0
    }

    /// Sobel magnitude (÷ 8, so a step of height h reads h / 2) histograms for the subject and each cell.
    static func histograms(_ image: LumaImage, inside: (Double, Double) -> Bool, cells: Int) -> (subject: Histogram, cells: [Histogram]) {
        var subject = Histogram()
        // At most `maxCells` a side (the grid is 3 × 3): checked before `cells * cells` is multiplied or allocated.
        let cells = min(max(1, cells), maxCells)
        var grid = [Histogram](repeating: Histogram(), count: cells * cells)
        let w = image.width, h = image.height
        guard w >= 3, h >= 3 else { return (subject, grid) }
        image.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                let row = y * w
                let ny = (Double(y) + 0.5) / Double(h)
                let cellRow = min(cells - 1, y * cells / h)
                for x in 1..<(w - 1) {
                    let index = row + x
                    let tl = p[index - w - 1], tc = p[index - w], tr = p[index - w + 1]
                    let ml = p[index - 1], mr = p[index + 1]
                    let bl = p[index + w - 1], bc = p[index + w], br = p[index + w + 1]
                    let gx = ((tr + 2 * mr + br) - (tl + 2 * ml + bl)) / 8
                    let gy = ((bl + 2 * bc + br) - (tl + 2 * tc + tr)) / 8
                    let magnitude = (gx * gx + gy * gy).squareRoot()
                    grid[cellRow * cells + min(cells - 1, x * cells / w)].add(magnitude)
                    if inside((Double(x) + 0.5) / Double(w), ny) { subject.add(magnitude) }
                }
            }
        }
        return (subject, grid)
    }
}
