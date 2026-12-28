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

    /// Pure: the clip `clipID` cut down to the highlights inside its range as it is now (it may have been
    /// trimmed while the analysis ran), one clip per part. Items attached to it (connected clips, audio,
    /// markers, captions) move to the part that shows their moment, or to the next part when that moment
    /// was left out, so none floats over the wrong picture or past the end. Returns how many parts.
    @discardableResult
    static func keep(_ project: inout EditorProject, clipID: UUID, highlights: [EditorHighlight]) -> Int {
        guard let index = project.clipIndex(clipID) else { return 0 }
        let clip = project.clips[index]
        let parts = inside(clip, highlights: highlights)
        guard !parts.isEmpty else { return 0 }
        let pieces = cut(clip, to: parts)
        project.clips.remove(at: index)
        project.clips.insert(contentsOf: pieces, at: index)
        func moved(_ anchor: EditorAnchor) -> EditorAnchor {
            guard anchor.clipID == clipID, let last = pieces.last else { return anchor }
            let source = clip.sourceTime(atLocal: anchor.offset)
            if let piece = pieces.first(where: { source >= $0.sourceRange.start && source < $0.sourceRange.end }) {
                return EditorAnchor(clipID: piece.id, offset: piece.localTime(atSource: source))
            }
            if let next = pieces.first(where: { $0.sourceRange.start >= source }) {
                return EditorAnchor(clipID: next.id, offset: .zero)
            }
            return EditorAnchor(clipID: last.id, offset: EditorTime(ticks: max(0, last.timelineDuration.ticks - 1)))
        }
        for i in project.connected.indices { project.connected[i].anchor = moved(project.connected[i].anchor) }
        for i in project.audio.indices { project.audio[i].anchor = moved(project.audio[i].anchor) }
        for i in project.markers.indices { project.markers[i].anchor = moved(project.markers[i].anchor) }
        for i in project.captions.segments.indices { project.captions.segments[i].anchor = moved(project.captions.segments[i].anchor) }
        return parts.count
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
