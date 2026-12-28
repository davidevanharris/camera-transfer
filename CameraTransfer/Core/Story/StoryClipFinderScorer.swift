import Foundation
import AVFoundation

/// Story Edit's highlight windows from the clip finder (ClipHighlightProviding): its per-step timeline
/// score becomes the per-second curve, its suggested clips the windows. Analyses are shared with Find
/// Clips through ClipCache; a video not measured yet is measured here, on this device only.
struct StoryClipFinderScorer: StoryHighlightScoring {
    var provider: ClipHighlightProviding = ClipHighlights()
    var cache: ClipCache = .shared

    func scores(for video: StoryVideo) async throws -> StoryVideoScores {
        let analysis: ClipAnalysis
        if let cached = cache.analysis(forKey: video.item.cacheKey) {
            analysis = cached
        } else {
            let asset = try await BestVideoLibrary.asset(for: video.item, allowNetwork: false)
            analysis = try await ClipAnalyzer().analyze(asset, progress: { _, _ in })
            cache.store(analysis, forKey: video.item.cacheKey)
        }
        let count = Int.clamped(analysis.duration / 20, to: 0...7) + 1
        return Self.scores(analysis: analysis, suggestions: provider.highlights(for: analysis, maxCount: count))
    }

    /// Pure: per-second curve from the clip finder's timeline, windows from its suggestions.
    static func scores(analysis: ClipAnalysis, suggestions: [ClipSuggestion]) -> StoryVideoScores {
        let timeline = ClipScoring.timeline(analysis)
        let seconds = Int.clamped(analysis.duration.rounded(.up), to: 1...VideoSeconds.maximum)
        let steps = timeline.score.count
        var curve: [Double] = []
        for second in 0..<seconds {
            // A zero or non-finite step gives NaN or infinity here; clamping keeps the slice inside the score.
            let lo = Int.clamped(Double(second) / timeline.step, to: 0...steps)
            let hi = min(steps, max(lo + 1, Int.clamped(Double(second + 1) / timeline.step, to: 0...steps)))
            let slice = lo < hi ? Array(timeline.score[lo..<hi]) : []
            let value = slice.isEmpty ? 0.5 : slice.reduce(0, +) / Double(slice.count)
            curve.append(value.isFinite ? max(0, min(1, value)) : 0)
        }
        var tags: [String] = []
        let facts = suggestions.map(\.facts)
        if facts.contains(where: { $0.isPeople }) { tags.append("faces") }
        if facts.contains(where: { $0.isAnimal }) { tags.append("animal") }
        if facts.contains(where: { $0.laughter }) { tags.append("laughter") }
        if facts.contains(where: { $0.steady || $0.smoothPan }) { tags.append("steady") }
        if facts.contains(where: { $0.shaky }) { tags.append("shaky") }
        if facts.contains(where: { $0.dark }) { tags.append("dark") }
        if facts.contains(where: { $0.loudPeak || $0.cheering }) { tags.append("lively") }
        let windows = suggestions.map(\.range).sorted { $0.start < $1.start }
        return StoryVideoScores(curve: curve, windows: windows, tags: tags)
    }
}
