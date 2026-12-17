import Foundation

/// One sentence that matches a search.
struct StorySearchMatch: Hashable, Sendable, Identifiable {
    /// Seconds from the start of the video (the first matched word).
    var time: Double
    var sentence: String
    /// Ranges of the matched words in `sentence` (UTF-16, for bold and underline).
    var highlights: [NSRange]

    var id: String { "\(time)|\(sentence)" }
}

/// The matches in one video's transcript.
struct StorySearchHit: Hashable, Sendable, Identifiable {
    /// The video's cache key (StoryTranscript.key).
    var key: String
    var matches: [StorySearchMatch]

    var id: String { key }
}

/// Pure: searching what was said in the videos (cached transcripts only; nothing leaves the device).
/// Whole words and simple variants (rock, rocks), not case sensitive, phrases in quotes. A sentence
/// matches when it holds every word or phrase of the search.
enum StorySearch {
    /// Lowercased, without surrounding punctuation, simple plural / possessive endings removed.
    static func stem(_ word: String) -> String {
        var w = word.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        for suffix in ["\u{2019}s", "'s"] where w.hasSuffix(suffix) { w = String(w.dropLast(2)) }
        if w.count > 4, w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        if w.count > 4, w.hasSuffix("es"), ["s", "x", "z", "ch", "sh"].contains(where: { w.dropLast(2).hasSuffix($0) }) {
            return String(w.dropLast(2))
        }
        if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss") { return String(w.dropLast()) }
        return w
    }

    /// Words and quoted phrases: `boat "coming back"` → [["boat"], ["coming", "back"]] (stemmed).
    static func terms(_ query: String) -> [[String]] {
        var result: [[String]] = []
        let parts = query.replacingOccurrences(of: "\u{201C}", with: "\"").replacingOccurrences(of: "\u{201D}", with: "\"")
            .components(separatedBy: "\"")
        for (index, part) in parts.enumerated() {
            let words = part.split(whereSeparator: { $0.isWhitespace }).map { stem(String($0)) }.filter { !$0.isEmpty }
            if index % 2 == 1 {
                if !words.isEmpty { result.append(words) }
            } else {
                result += words.map { [$0] }
            }
        }
        return result
    }

    static func search(_ query: String, transcripts: [StoryTranscript]) -> [StorySearchHit] {
        let wanted = terms(query)
        guard !wanted.isEmpty else { return [] }
        var hits: [StorySearchHit] = []
        for transcript in transcripts where !transcript.words.isEmpty {
            var matches: [StorySearchMatch] = []
            for sentence in StorySentences.sentences(transcript.words) {
                let words = Array(transcript.words[sentence.firstWord...sentence.lastWord])
                let stems = words.map { stem($0.text) }
                // UTF-16 ranges of each word inside "w1 w2 w3".
                var ranges: [NSRange] = []
                var offset = 0
                for word in words {
                    let length = (word.text as NSString).length
                    ranges.append(NSRange(location: offset, length: length))
                    offset += length + 1
                }
                var marked: [Int] = []
                var all = true
                for term in wanted {
                    var found = false
                    if term.count <= stems.count {
                        for start in 0...(stems.count - term.count) where Array(stems[start..<(start + term.count)]) == term {
                            marked += Array(start..<(start + term.count))
                            found = true
                        }
                    }
                    if !found { all = false; break }
                }
                guard all, let first = marked.min() else { continue }
                matches.append(StorySearchMatch(time: words[first].start, sentence: sentence.text,
                                                highlights: Array(Set(marked)).sorted().map { ranges[$0] }))
            }
            if !matches.isEmpty { hits.append(StorySearchHit(key: transcript.key, matches: matches)) }
        }
        return hits
    }

    /// "6 moments in 3 videos"
    static func summary(_ hits: [StorySearchHit]) -> String {
        let moments = hits.reduce(0) { $0 + $1.matches.count }
        let videos = hits.count
        return "\(moments == 1 ? "1 moment" : "\(moments) moments") in \(videos == 1 ? "1 video" : "\(videos) videos")"
    }
}

/// Pure: the wording of a long listening job.
enum StoryProgressText {
    /// "3 min 5 s of 7 min"
    static func amount(done: Double, total: Double) -> String {
        "\(StoryText.length(done)) of \(StoryText.length(total))"
    }

    /// "About 2 min left" once there is enough to judge (nil before).
    static func remaining(done: Double, total: Double, elapsed: TimeInterval) -> String? {
        guard done > 0, elapsed >= 5, total > done else { return nil }
        let left = elapsed / done * (total - done)
        if left < 60 { return "Less than a minute left" }
        return "About \(Int(saturating: (left / 60).rounded())) min left"
    }
}
