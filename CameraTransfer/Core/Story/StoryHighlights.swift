import Foundation
import AVFoundation

/// Scored highlight windows per video: the seam between Story Edit and whatever measures the footage.
/// The stand-in below reuses Best of the Day's video analysis (already on the device, cached). The clip
/// finder's per-second scorer can implement this protocol once both are merged, without changing the
/// story code.
protocol StoryHighlightScoring: Sendable {
    func scores(for video: StoryVideo) async throws -> StoryVideoScores
}

/// Neutral scores (tests, and videos that cannot be measured).
struct StoryFlatScorer: StoryHighlightScoring {
    func scores(for video: StoryVideo) async throws -> StoryVideoScores {
        StoryVideoScores.flat(duration: video.duration)
    }
}

/// Stand-in: Best of the Day's sampled frames and sound levels (BestVideoAnalyzer, cached in
/// BestVideoCache), its per-second interest curve and its highlight windows.
struct StoryBestOfDayScorer: StoryHighlightScoring {
    var analyzer: VideoAnalyzing = BestVideoAnalyzer()
    var cache: BestVideoCache = .shared
    /// Longest time spent measuring one video.
    var budget: TimeInterval = 25

    func scores(for video: StoryVideo) async throws -> StoryVideoScores {
        let item = video.item
        let analysis: VideoAnalysis
        if let cached = cache.analysis(forKey: item.cacheKey) {
            analysis = cached
        } else {
            // Only footage already on this device: the check below never allows a download, so the
            // analyser that follows finds the video locally.
            _ = try await BestVideoLibrary.asset(for: item, allowNetwork: false)
            analysis = try await analyzer.analyze(item, budget: budget)
            cache.store(analysis, forKey: item.cacheKey)
        }
        return Self.scores(from: analysis)
    }

    /// Pure: windows and tags from an analysis.
    static func scores(from analysis: VideoAnalysis) -> StoryVideoScores {
        let summary = BestVideo.summarize(analysis)
        let duration = analysis.duration
        let count = Int.clamped(duration / 25, to: 1...6)
        var windows = BestVideo.highlights(summary.curve, duration: duration, count: count, multiFrom: 40,
                                           minLength: 3, maxLength: 10, gap: 3, keep: 0.7)
        if windows.isEmpty, duration.isFinite, duration >= 2 { windows = [summary.facts.stretch] }
        var tags: [String] = []
        let facts = summary.facts
        if facts.faces > 0 { tags.append("faces") }
        if facts.steady { tags.append("steady") }
        if facts.lively { tags.append("lively") }
        if facts.dark { tags.append("dark") }
        if facts.heavyShake { tags.append("shaky") }
        if summary.isPeople && facts.faces == 0 { tags.append("people") }
        let curve = summary.curve.isEmpty ? StoryVideoScores.flat(duration: duration).curve : summary.curve
        return StoryVideoScores(curve: curve.map { $0.isFinite ? max(0, min(1, $0)) : 0 }, windows: windows, tags: tags)
    }
}

/// The scorer Story Edit uses: the clip finder's highlights (one video analysis engine for Find
/// Highlights, Search Videos and Story). The Best of the Day stand-in stays for tests and comparison.
enum StoryDefaultScorer {
    static func make() -> StoryHighlightScoring { StoryClipFinderScorer() }
}
