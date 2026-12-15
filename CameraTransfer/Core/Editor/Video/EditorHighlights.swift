import Foundation
import AVFoundation

// Video editor: Find Highlights inside a clip, with the app's one video analysis engine (the clip finder's
// `ClipAnalyzer` + `ClipHighlightProviding`), on this device. The result is either markers at the
// suggested moments (nothing removed) or the clip cut down to only those moments (one undo step).

struct EditorHighlight: Hashable, Sendable {
    /// Source seconds.
    var start: Double
    var end: Double
    var reason: String
}

enum EditorHighlights {
    /// Pure: the suggested parts that fall inside the clip's source range, in source order, cut to it, and
    /// at least `minimum` seconds long.
    static func inside(_ clip: EditorClip, highlights: [EditorHighlight], minimum: Double = 0.5) -> [EditorHighlight] {
        let low = clip.sourceRange.start.seconds, high = clip.sourceRange.end.seconds
        return highlights.compactMap { item in
            let start = max(low, item.start), end = min(high, item.end)
            return end - start >= minimum ? EditorHighlight(start: start, end: end, reason: item.reason) : nil
        }.sorted { $0.start < $1.start }
    }

    /// Pure: the clip as one clip per highlight (same settings, transitions cleared between them).
    static func cut(_ clip: EditorClip, to parts: [EditorHighlight]) -> [EditorClip] {
        parts.enumerated().map { index, part in
            var piece = clip
            piece.id = index == 0 ? clip.id : UUID()
            piece.sourceRange = EditorTimeRange(start: EditorTime(seconds: part.start), end: EditorTime(seconds: part.end))
            piece.transitionToNext = index == parts.count - 1 ? clip.transitionToNext : nil
            piece.audio.keyframes = []
            piece.transform.keyframes = []
            piece.note = part.reason
            if clip.reversed { piece.reversed = false }
            return piece
        }
    }

    /// Analyses the whole video once (cached by the clip finder) and returns its suggested highlights.
    static func find(_ asset: AVAsset, cacheKey: String, progress: @escaping @Sendable (Double) -> Void) async throws -> [EditorHighlight] {
        let key = "editor|" + cacheKey
        let analysis: ClipAnalysis
        if let cached = ClipCache.shared.analysis(forKey: key) {
            analysis = cached
        } else {
            analysis = try await ClipAnalyzer().analyze(asset) { fraction, _ in progress(fraction) }
            ClipCache.shared.store(analysis, forKey: key)
        }
        return ClipHighlights().highlights(for: analysis, maxCount: nil).map {
            EditorHighlight(start: $0.range.start, end: $0.range.end, reason: $0.reason)
        }
    }
}
