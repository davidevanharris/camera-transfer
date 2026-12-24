import Foundation

// Search in the manuals' text indexes: one manual or all of them, and the best page for a phrase.

/// A page that matches a search.
struct LearnManualHit: Identifiable, Equatable, Sendable {
    var manualID: UUID
    /// 0-based.
    var page: Int
    var snippet: LearnManualSnippet
    /// How many times the words are on this page.
    var count: Int
    var id: String { "\(manualID.uuidString)|\(page)" }
}

/// The hits of one manual.
struct LearnManualHitGroup: Identifiable, Equatable, Sendable {
    var manual: LearnManual
    var hits: [LearnManualHit]
    /// More pages matched than are listed.
    var truncated: Bool
    var id: UUID { manual.id }
}

enum LearnManualIndexSearch {
    /// Pages of one manual that contain `query` (case, accents, punctuation and line breaks ignored), in page
    /// order, at most `limit`. Empty when the manual has no index yet.
    static func search(_ query: String, in id: UUID, store: LearnManualIndexStore, limit: Int = 200) -> (hits: [LearnManualHit], truncated: Bool) {
        let needle = LearnManualText.queryKey(query)
        guard !needle.isEmpty else { return ([], false) }
        let needleScalars = Array(needle.unicodeScalars)
        var hits: [LearnManualHit] = []
        var truncated = false
        store.forEachPage(id) { line in
            guard line.key.contains(needle) else { return true }
            if hits.count >= limit { truncated = true; return false }
            guard let found = matches(needleScalars, display: String(line.display)) else { return true }
            let snippet = LearnManualSnippet.make(display: found.display, match: found.ranges[0], others: Array(found.ranges.dropFirst()))
            hits.append(LearnManualHit(manualID: id, page: line.page, snippet: snippet, count: found.ranges.count))
            return true
        }
        return (hits, truncated)
    }

    /// Every manual's hits, grouped by manual (manuals without a hit left out), in the order given.
    static func searchAll(_ query: String, manuals: [LearnManual], store: LearnManualIndexStore,
                          limitPerManual: Int = 50) -> [LearnManualHitGroup] {
        manuals.compactMap { manual in
            let result = search(query, in: manual.id, store: store, limit: limitPerManual)
            return result.hits.isEmpty ? nil : LearnManualHitGroup(manual: manual, hits: result.hits, truncated: result.truncated)
        }
    }

    /// The match ranges (in characters of the display text) of `needle` on one page.
    static func matches(_ needle: [Unicode.Scalar], display: String) -> (display: [Character], ranges: [Range<Int>])? {
        let folded = LearnManualText.keyWithMap(display)
        let starts = LearnManualText.occurrences(of: needle, in: folded.key)
        guard !starts.isEmpty else { return nil }
        let characters = Array(display)
        // A needle that ends in a separator would map to that space; trim to the last letter.
        let ranges: [Range<Int>] = starts.map { start in
            let lower = folded.map[start]
            let upper = folded.map[start + needle.count - 1] + 1
            return lower..<min(upper, characters.count)
        }
        return (characters, ranges)
    }

    // MARK: Best page

    /// The page that best explains `phrase` in one manual.
    struct BestPage: Equatable, Sendable {
        var page: Int
        var snippet: LearnManualSnippet?
        /// True when the phrase itself is on the page (false: all its words are, apart).
        var exact: Bool
        var score: Double
    }

    /// Ranks pages for a phrase: the manual's own contents list naming it first, then a heading with it,
    /// then how often it appears as whole words. Contents and index pages (long lists of page numbers)
    /// count far less, so the answer is the page that explains it, not the page that lists it.
    static func bestPage(for phrase: String, in id: UUID, store: LearnManualIndexStore) -> BestPage? {
        let needle = LearnManualText.queryKey(phrase)
        guard !needle.isEmpty else { return nil }
        let needleScalars = Array(needle.unicodeScalars)
        let meta = store.meta(id)
        var outlinePages: [Int: Double] = [:]
        for entry in meta?.outline ?? [] where LearnManualText.queryKey(entry.title).contains(needle) {
            let title = LearnManualText.queryKey(entry.title)
            // A contents entry that is the phrase itself beats one that only contains it.
            let bonus = title == needle ? 14.0 : 10.0
            outlinePages[entry.page] = max(outlinePages[entry.page] ?? 0, bonus - Double(entry.depth) * 0.1)
        }
        var best: BestPage?
        var bestLoose: BestPage?
        let words = needle.split(separator: " ").map(String.init).filter { $0.count >= 2 }
        store.forEachPage(id) { line in
            let outlineBonus = outlinePages[line.page] ?? 0
            if line.key.contains(needle) {
                let display = String(line.display)
                let keyScalars = Array(line.key.unicodeScalars)
                let starts = LearnManualText.occurrences(of: needleScalars, in: keyScalars)
                let whole = starts.filter { LearnManualText.isWholeWord(keyScalars, start: $0, length: needleScalars.count) }
                var score = Double(min(whole.count, 6)) + Double(min(starts.count - whole.count, 3)) * 0.3
                if LearnManualText.queryKey(String(line.heading)).contains(needle) { score += 6 }
                if let first = whole.first ?? starts.first, first < 120 { score += 2 }
                if LearnManualText.looksLikeList(display) { score *= 0.15 }
                score += outlineBonus
                if score > (best?.score ?? -1) {
                    let snippet = matches(needleScalars, display: display).map {
                        LearnManualSnippet.make(display: $0.display, match: $0.ranges[0], others: Array($0.ranges.dropFirst()))
                    }
                    best = BestPage(page: line.page, snippet: snippet, exact: true, score: score)
                }
            } else if outlineBonus > 0 {
                // The contents list names it, though the page text does not (a heading drawn as a picture).
                if outlineBonus > (best?.score ?? -1) {
                    best = BestPage(page: line.page, snippet: nil, exact: true, score: outlineBonus)
                }
            } else if words.count > 1, best == nil {
                let keyWords = Set(line.key.split(separator: " ").map(String.init))
                guard words.allSatisfy({ keyWords.contains($0) }) else { return true }
                var score = 1.0
                if LearnManualText.looksLikeList(String(line.display)) { score *= 0.15 }
                if score > (bestLoose?.score ?? -1) {
                    let display = String(line.display)
                    let firstWord = Array(words[0].unicodeScalars)
                    let snippet = matches(firstWord, display: display).map {
                        LearnManualSnippet.make(display: $0.display, match: $0.ranges[0])
                    }
                    bestLoose = BestPage(page: line.page, snippet: snippet, exact: false, score: score)
                }
            }
            return true
        }
        return best ?? bestLoose
    }
}
