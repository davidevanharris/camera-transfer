import Foundation

/// A sentence (or a phrase ended by a pause) of one video.
struct StorySentence: Hashable, Sendable {
    var start: Double
    var end: Double
    var text: String
    /// Index range into the transcript's words.
    var firstWord: Int
    var lastWord: Int
    var meanConfidence: Double?

    var duration: Double { max(0, end - start) }
}

/// Pure: sentences from timed words, and cut points that never fall inside a word or a sentence.
enum StorySentences {
    /// A pause at least this long ends a sentence even without punctuation.
    static let pauseBreak = 0.8
    /// Sentences longer than this are split at their longest pause.
    static let longest = 20.0

    static func isTerminal(_ word: String) -> Bool {
        guard let last = word.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".!?\u{3002}\u{FF01}\u{FF1F}\u{2026}".contains(last)
    }

    static func sentences(_ words: [StoryWord]) -> [StorySentence] {
        var result: [StorySentence] = []
        var startIndex: Int?
        for index in words.indices {
            if startIndex == nil { startIndex = index }
            let isLast = index == words.count - 1
            let pause = isLast ? .infinity : words[index + 1].start - words[index].end
            if isLast || isTerminal(words[index].text) || pause >= pauseBreak {
                result.append(contentsOf: make(words, from: startIndex!, to: index))
                startIndex = nil
            }
        }
        return result
    }

    /// One sentence, or several when it runs longer than `longest` (split at the longest pause).
    private static func make(_ words: [StoryWord], from first: Int, to last: Int) -> [StorySentence] {
        let span = words[last].end - words[first].start
        if span > longest && last > first {
            var bestGap = -1.0, split = first
            for index in first..<last {
                let gap = words[index + 1].start - words[index].end
                // Prefer the middle on ties so halves are balanced.
                if gap > bestGap + 1e-9 { bestGap = gap; split = index }
            }
            return make(words, from: first, to: split) + make(words, from: split + 1, to: last)
        }
        let slice = words[first...last]
        let confidences = slice.compactMap(\.confidence)
        return [StorySentence(start: words[first].start, end: words[last].end,
                              text: slice.map(\.text).joined(separator: " "),
                              firstWord: first, lastWord: last,
                              meanConfidence: confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count))]
    }

    /// Moves a cut time out of any word: to the nearest gap between words (the middle of the gap, or
    /// `pad` away from the word, whichever is closer to the word). Times outside all words stay.
    static func safeCut(_ time: Double, words: [StoryWord], preferEarlier: Bool, pad: Double = 0.15) -> Double {
        guard let inside = words.firstIndex(where: { time > $0.start && time < $0.end }) else { return time }
        if preferEarlier {
            let previousEnd = inside > 0 ? words[inside - 1].end : 0
            return max(previousEnd, words[inside].start - pad, (previousEnd + words[inside].start) / 2)
        } else {
            let nextStart = inside + 1 < words.count ? words[inside + 1].start : .infinity
            return min(nextStart, words[inside].end + pad, nextStart.isFinite ? (words[inside].end + nextStart) / 2 : words[inside].end + pad)
        }
    }

    /// Widens `range` to whole sentences: the start moves back to the start of the sentence it falls in,
    /// the end forward to the end of its sentence, then both are padded (up to `pad`, never into another
    /// word, never past the video). A range with no speech in it is only kept out of words.
    static func snap(_ range: VideoTimeRange, sentences: [StorySentence], words: [StoryWord],
                     duration: Double, pad: Double = 0.25) -> VideoTimeRange {
        var start = range.start, end = range.end
        for sentence in sentences where sentence.start < range.end && sentence.end > range.start {
            start = min(start, sentence.start)
            end = max(end, sentence.end)
        }
        // Pad into silence only: never past the middle of the gap to the neighbouring word.
        let previousEnd = words.last(where: { $0.end <= start + 1e-6 })?.end ?? 0
        let nextStart = words.first(where: { $0.start >= end - 1e-6 })?.start ?? duration
        start = max(0, start - pad, min(start, (previousEnd + start) / 2))
        end = min(duration, end + pad, max(end, (end + nextStart) / 2))
        start = StorySentences.safeCut(start, words: words, preferEarlier: true)
        end = StorySentences.safeCut(end, words: words, preferEarlier: false)
        return VideoTimeRange(start: max(0, start), end: min(duration, max(end, start)))
    }

    /// True when neither end of `range` is inside a word.
    static func cutsCleanly(_ range: VideoTimeRange, words: [StoryWord]) -> Bool {
        !words.contains { ($0.start < range.start && range.start < $0.end) || ($0.start < range.end && range.end < $0.end) }
    }
}

/// Per-second interest and suggested windows of one video (see StoryHighlightScoring).
struct StoryVideoScores: Hashable, Sendable {
    /// 0...1 per second.
    var curve: [Double]
    /// Suggested highlight stretches, time order.
    var windows: [VideoTimeRange]
    /// Tags for the whole video ("faces", "steady", "lively", "dark", "shaky").
    var tags: [String] = []

    func mean(_ range: VideoTimeRange) -> Double {
        guard !curve.isEmpty else { return 0.5 }
        let lo = Int.clamped(range.start.rounded(.down), to: 0...(curve.count - 1))
        let hi = max(lo + 1, Int.clamped(range.end.rounded(.up), to: 0...curve.count))
        let slice = curve[lo..<hi]
        return slice.reduce(0, +) / Double(slice.count)
    }

    /// Plain, neutral scores for videos that could not be measured.
    static func flat(duration: Double) -> StoryVideoScores {
        let seconds = Int.clamped(duration.rounded(.up), to: 1...VideoSeconds.maximum)
        let windows = duration.isFinite && duration >= 3 ? [VideoTimeRange(start: duration * 0.2, end: min(duration, duration * 0.2 + min(8, duration * 0.6)))] : []
        return StoryVideoScores(curve: Array(repeating: 0.5, count: seconds), windows: windows)
    }
}

/// Pure: candidate moments from transcripts and highlight scores.
enum StoryCandidates {
    /// Sentences are grouped into moments up to this long.
    static let groupUpTo = 14.0
    /// Shortest speech moment worth keeping on its own.
    static let shortestSpeech = 1.2
    /// Shortest action moment.
    static let shortestAction = 2.0

    struct Input: Sendable {
        var video: StoryVideo
        var transcript: StoryTranscript?
        var scores: StoryVideoScores
    }

    static func build(_ inputs: [Input]) -> [StoryCandidate] {
        var candidates: [StoryCandidate] = []
        var nextID = 1
        for (order, input) in inputs.enumerated() {
            let video = input.video
            let words = input.transcript?.words ?? []
            let sentences = StorySentences.sentences(words)
            var speechRanges: [VideoTimeRange] = []
            // Speech: consecutive sentences grouped while short, never across a long pause.
            var group: [StorySentence] = []
            func flush() {
                guard let first = group.first, let last = group.last else { return }
                defer { group = [] }
                let raw = VideoTimeRange(start: first.start, end: last.end)
                guard raw.duration >= shortestSpeech || group.count > 1 || last.text.split(separator: " ").count >= 3 else { return }
                let range = StorySentences.snap(raw, sentences: sentences, words: words, duration: video.duration)
                let text = group.map(\.text).joined(separator: " ")
                let confidences = group.compactMap(\.meanConfidence)
                let clarity = confidences.isEmpty ? 0.7 : confidences.reduce(0, +) / Double(confidences.count)
                let wordCount = Double(text.split(separator: " ").count)
                let density = min(1, wordCount / max(1, range.duration) / 2.5)
                let picture = input.scores.mean(range)
                let score = min(1, 0.45 * picture + 0.35 * clarity + 0.2 * density)
                speechRanges.append(range)
                candidates.append(StoryCandidate(id: nextID, videoID: video.id, range: range, kind: .speech, text: text,
                                                 score: score, tags: input.scores.tags,
                                                 time: video.date?.addingTimeInterval(range.start),
                                                 order: Double(order) * 100_000 + range.start))
                nextID += 1
            }
            for sentence in sentences {
                if let last = group.last {
                    let span = sentence.end - (group.first?.start ?? sentence.start)
                    if sentence.start - last.end >= 1.5 || span > groupUpTo { flush() }
                }
                group.append(sentence)
            }
            flush()

            // Action: highlight windows outside speech, trimmed so they never cut a word.
            for window in input.scores.windows {
                for piece in subtract(window, speechRanges) where piece.duration >= shortestAction {
                    var range = piece
                    range.start = StorySentences.safeCut(range.start, words: words, preferEarlier: false)
                    range.end = StorySentences.safeCut(range.end, words: words, preferEarlier: true)
                    range.end = min(range.end, range.start + 10)
                    guard range.duration >= shortestAction else { continue }
                    let score = min(1, input.scores.mean(range))
                    candidates.append(StoryCandidate(id: nextID, videoID: video.id, range: range, kind: .action, text: "",
                                                     score: score, tags: input.scores.tags,
                                                     time: video.date?.addingTimeInterval(range.start),
                                                     order: Double(order) * 100_000 + range.start))
                    nextID += 1
                }
            }
            // A video with neither speech nor windows still offers its middle (so every video can appear).
            if !candidates.contains(where: { $0.videoID == video.id }), video.duration >= shortestAction {
                let length = min(6, video.duration)
                let start = max(0, (video.duration - length) / 2)
                let range = VideoTimeRange(start: start, end: start + length)
                candidates.append(StoryCandidate(id: nextID, videoID: video.id, range: range, kind: .action, text: "",
                                                 score: 0.3 * input.scores.mean(range), tags: input.scores.tags,
                                                 time: video.date?.addingTimeInterval(range.start),
                                                 order: Double(order) * 100_000 + range.start))
                nextID += 1
            }
        }
        return candidates.sorted(by: chronological)
    }

    /// Time order: absolute times when both are known, else video order and start.
    static func chronological(_ a: StoryCandidate, _ b: StoryCandidate) -> Bool {
        if let ta = a.time, let tb = b.time, ta != tb { return ta < tb }
        if a.order != b.order { return a.order < b.order }
        return a.id < b.id
    }

    /// `window` minus `cuts` (all within one video), as pieces in time order.
    static func subtract(_ window: VideoTimeRange, _ cuts: [VideoTimeRange]) -> [VideoTimeRange] {
        var pieces = [window]
        for cut in cuts {
            pieces = pieces.flatMap { piece -> [VideoTimeRange] in
                guard cut.end > piece.start && cut.start < piece.end else { return [piece] }
                var out: [VideoTimeRange] = []
                if cut.start > piece.start { out.append(VideoTimeRange(start: piece.start, end: cut.start)) }
                if cut.end < piece.end { out.append(VideoTimeRange(start: cut.end, end: piece.end)) }
                return out
            }
        }
        return pieces
    }
}
