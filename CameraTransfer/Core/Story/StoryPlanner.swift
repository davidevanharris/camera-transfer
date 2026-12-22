import Foundation
import NaturalLanguage

/// Keywords and similarity of short texts. Injected so tests are deterministic.
protocol StoryTextAnalyzing: Sendable {
    /// Content words (lowercased lemmas where available), most telling first.
    func keywords(_ text: String) -> [String]
    /// 0...1 (1 = same meaning).
    func similarity(_ a: String, _ b: String) -> Double
}

/// Plain word overlap: no models, same answer everywhere.
struct StoryWordOverlapAnalyzer: StoryTextAnalyzing {
    func keywords(_ text: String) -> [String] {
        var seen = Set<String>()
        return StoryText.tokens(text).filter { $0.count > 2 && !StoryText.stopWords.contains($0) && seen.insert($0).inserted }
    }

    func similarity(_ a: String, _ b: String) -> Double {
        let x = Set(keywords(a)), y = Set(keywords(b))
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        return Double(x.intersection(y).count) / Double(x.union(y).count)
    }
}

/// Apple's NaturalLanguage framework (on the device): lemmas and nouns from NLTagger, meaning from the
/// built-in sentence embedding when the system has it for the language; word overlap otherwise.
final class StoryNaturalLanguageAnalyzer: StoryTextAnalyzing, @unchecked Sendable {
    private let embedding: NLEmbedding?
    private let fallback = StoryWordOverlapAnalyzer()
    private let lock = NSLock()
    /// Planning asks for the same pairs many times; each embedding comparison is costly.
    private var cache: [String: Double] = [:]
    static let cacheLimit = 20_000

    init(language: NLLanguage = .english) {
        embedding = NLEmbedding.sentenceEmbedding(for: language)
    }

    var hasSentenceEmbedding: Bool { embedding != nil }

    func keywords(_ text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        var nouns: [String] = []
        var others: [String] = []
        var seen = Set<String>()
        let options: NLTagger.Options = [.omitWhitespace, .omitPunctuation, .joinNames]
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass, options: options) { tag, range in
            guard let tag, tag == .noun || tag == .verb || tag == .adjective || tag == .placeName || tag == .organizationName else { return true }
            let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue ?? String(text[range])
            let word = lemma.lowercased()
            if word.count > 2, !StoryText.stopWords.contains(word), seen.insert(word).inserted {
                // Nouns first: they carry topics.
                if tag == .noun || tag == .placeName { nouns.append(word) } else { others.append(word) }
            }
            return true
        }
        let result = nouns + others
        return result.isEmpty ? fallback.keywords(text) : result
    }

    func similarity(_ a: String, _ b: String) -> Double {
        guard let embedding, !a.isEmpty, !b.isEmpty else { return fallback.similarity(a, b) }
        let key = a < b ? "\(a)\u{0}\(b)" : "\(b)\u{0}\(a)"
        lock.lock()
        if let known = cache[key] {
            lock.unlock()
            return known
        }
        let distance = embedding.distance(between: a, and: b, distanceType: .cosine)
        lock.unlock()
        // Cosine distance 0...2 → similarity 1...0.
        let value = distance.isFinite ? max(0, min(1, 1 - distance / 2)) : fallback.similarity(a, b)
        lock.lock()
        if cache.count >= Self.cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[key] = value
        lock.unlock()
        return value
    }
}

/// What the built-in planner aims for.
struct StoryPlannerSettings: Hashable, Sendable {
    var target: Double
    /// 0 = all action, 1 = all talking; 0.5 balanced.
    var talkBias = 0.5
    /// Use quiet high-scoring moments without speech between the talking.
    var includeBRoll = true
    /// Moments the user removed.
    var excluded: Set<Int> = []
    /// Openings already tried ("Different opening").
    var avoidOpenings: Set<Int> = []
    /// Whole videos left out of this story ("Clips in This Story").
    var excludedVideos: Set<String> = []

    func allows(_ c: StoryCandidate) -> Bool {
        !excluded.contains(c.id) && !excludedVideos.contains(c.videoID)
    }

    var limits: StoryLimits { StoryLimits(target: target) }
}

/// Why a plan was refused.
enum StoryValidationError: Error, Equatable, Sendable {
    case empty
    case unknownID(Int)
    case duplicate(Int)
    case overlap(Int, Int)
    case itemTooShort(Int)
    case itemTooLong(Int)
    case tooLong(Double)
    case tooShort(Double)
    case tooMany(Int)
}

enum StoryValidator {
    /// Strict checks of an ordered selection of candidate ids. Returns the candidates in the given order.
    static func validate(_ ids: [Int], candidates: [StoryCandidate], limits: StoryLimits) throws -> [StoryCandidate] {
        guard !ids.isEmpty else { throw StoryValidationError.empty }
        guard ids.count <= limits.maxItems else { throw StoryValidationError.tooMany(ids.count) }
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var chosen: [StoryCandidate] = []
        var seen = Set<Int>()
        for id in ids {
            guard let candidate = byID[id] else { throw StoryValidationError.unknownID(id) }
            guard seen.insert(id).inserted else { throw StoryValidationError.duplicate(id) }
            guard candidate.duration >= limits.minItem else { throw StoryValidationError.itemTooShort(id) }
            guard candidate.duration <= limits.maxItem else { throw StoryValidationError.itemTooLong(id) }
            if let clash = chosen.first(where: { overlaps($0, candidate) }) {
                throw StoryValidationError.overlap(clash.id, id)
            }
            chosen.append(candidate)
        }
        let total = chosen.reduce(0) { $0 + $1.duration }
        guard total <= limits.maxTotal + 1e-6 else { throw StoryValidationError.tooLong(total) }
        let available = candidates.reduce(0) { $0 + $1.duration }
        guard total >= limits.undershoot * min(limits.target, available) - 1e-6 else { throw StoryValidationError.tooShort(total) }
        return chosen
    }

    /// Same video and overlapping time.
    static func overlaps(_ a: StoryCandidate, _ b: StoryCandidate) -> Bool {
        a.videoID == b.videoID && a.range.start < b.range.end - 0.05 && b.range.start < a.range.end - 0.05
    }

    /// A finished plan: no item overlaps another, and no cut lies inside a word.
    static func check(_ plan: StoryPlan, wordsByVideo: [String: [StoryWord]]) -> Bool {
        for (i, a) in plan.items.enumerated() {
            for b in plan.items[(i + 1)...] where a.videoID == b.videoID {
                if a.range.start < b.range.end - 0.05 && b.range.start < a.range.end - 0.05 { return false }
            }
            if !StorySentences.cutsCleanly(a.range, words: wordsByVideo[a.videoID] ?? []) { return false }
        }
        return true
    }
}

/// The built-in story: no language model, the same result for the same footage.
enum StoryPlanner {
    static let greetingWords: Set<String> = ["hello", "hi", "hey", "welcome", "morning", "today", "here", "arrived", "start", "starting", "first"]
    static let closingWords: Set<String> = ["bye", "goodbye", "night", "goodnight", "end", "finally", "done", "home", "last", "thanks", "thank", "over", "tomorrow"]

    enum Role: String, Sendable { case opening, peak, closing, development }

    static func value(_ c: StoryCandidate, settings: StoryPlannerSettings, centrality: [Int: Double]) -> Double {
        let kindWeight = c.kind == .speech ? 0.6 + 0.8 * settings.talkBias : 0.6 + 0.8 * (1 - settings.talkBias)
        return c.score * kindWeight + 0.15 * (centrality[c.id] ?? 0)
    }

    /// How central each speech moment is to what is talked about (mean similarity to the others).
    static func centrality(_ pool: [StoryCandidate], analyzer: StoryTextAnalyzing) -> [Int: Double] {
        let speech = pool.filter { $0.kind == .speech && !$0.text.isEmpty }
        guard speech.count > 1 else { return [:] }
        // Bounded work: compare with at most 40 others.
        let sample = Array(speech.prefix(40))
        var result: [Int: Double] = [:]
        for c in speech {
            let others = sample.filter { $0.id != c.id }
            let total = others.reduce(0.0) { $0 + analyzer.similarity(c.text, $1.text) }
            result[c.id] = others.isEmpty ? 0 : total / Double(others.count)
        }
        return result
    }

    static func plan(_ candidates: [StoryCandidate], settings: StoryPlannerSettings,
                     analyzer: StoryTextAnalyzing = StoryWordOverlapAnalyzer()) -> StoryPlan {
        var pool = candidates.filter { settings.allows($0) }.sorted(by: StoryCandidates.chronological)
        if !settings.includeBRoll, pool.contains(where: { $0.kind == .speech }) {
            pool = pool.filter { $0.kind == .speech }
        }
        let limits = settings.limits
        pool = pool.filter { $0.duration >= limits.minItem && $0.duration <= limits.maxItem }
        guard !pool.isEmpty else { return StoryPlan(items: [], summary: "No usable moments were found.", source: .builtIn) }
        let central = centrality(pool, analyzer: analyzer)
        func v(_ c: StoryCandidate) -> Double { value(c, settings: settings, centrality: central) }
        func words(_ c: StoryCandidate) -> Set<String> { Set(StoryText.tokens(c.text)) }
        func better(_ a: (StoryCandidate, Double), _ b: (StoryCandidate, Double)) -> Bool {
            a.1 != b.1 ? a.1 < b.1 : a.0.id > b.0.id
        }

        let n = pool.count
        let edge = max(3, Int((Double(n) * 0.25).rounded(.up)))
        // Opening: early, sets the scene (a wide quiet shot or a greeting).
        let openingPool = pool.prefix(edge).filter { !settings.avoidOpenings.contains($0.id) }
        let opening = (openingPool.isEmpty ? Array(pool.prefix(edge)) : Array(openingPool))
            .map { c -> (StoryCandidate, Double) in
                var score = v(c)
                if c.kind == .action { score += 0.2 }
                if !words(c).isDisjoint(with: greetingWords) { score += 0.15 }
                return (c, score)
            }
            .max(by: better)?.0
        // Closing: late, prefers a goodbye or a wrap-up line.
        let closing = pool.suffix(edge).filter { $0.id != opening?.id }
            .map { c -> (StoryCandidate, Double) in
                var score = v(c)
                if !words(c).isDisjoint(with: closingWords) { score += 0.2 }
                // The very last moment of the day closes best.
                if c.id == pool.last?.id { score += 0.1 }
                return (c, score)
            }
            .max(by: better)?.0
        // Peak: the strongest moment in between.
        let peak = pool.filter { $0.id != opening?.id && $0.id != closing?.id }
            .map { ($0, $0.score + 0.05 * (central[$0.id] ?? 0)) }
            .max(by: better)?.0

        var roles: [Int: Role] = [:]
        var chosen: [StoryCandidate] = []
        var total = 0.0
        let roleOrder: [(StoryCandidate?, Role)] = [(opening, .opening), (peak, .peak), (closing, .closing)]
        for (candidate, role) in roleOrder {
            guard let candidate, roles[candidate.id] == nil,
                  !chosen.contains(where: { StoryValidator.overlaps($0, candidate) }),
                  total + candidate.duration <= limits.maxTotal else { continue }
            roles[candidate.id] = role
            chosen.append(candidate)
            total += candidate.duration
        }
        // Development: best remaining moments, spread over the videos.
        var perVideo: [String: Int] = [:]
        for c in chosen { perVideo[c.videoID, default: 0] += 1 }
        var remaining = pool.filter { roles[$0.id] == nil }
        while total < limits.target * 0.95, chosen.count < limits.maxItems {
            let scored = remaining
                .filter { c in total + c.duration <= limits.maxTotal && !chosen.contains { StoryValidator.overlaps($0, c) } }
                .map { c -> (StoryCandidate, Double) in
                    let repeats = perVideo[c.videoID, default: 0]
                    var score = v(c) * pow(0.85, Double(repeats))
                    if repeats == 0 { score += 0.08 }
                    return (c, score)
                }
            guard let best = scored.max(by: better)?.0 else { break }
            roles[best.id] = .development
            chosen.append(best)
            total += best.duration
            perVideo[best.videoID, default: 0] += 1
            remaining.removeAll { $0.id == best.id }
        }
        // Story order: as it happened, with the opening first and the closing last.
        var ordered = chosen.sorted(by: StoryCandidates.chronological)
        if let opening, let index = ordered.firstIndex(where: { $0.id == opening.id }), roles[opening.id] == .opening {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        if let closing, let index = ordered.firstIndex(where: { $0.id == closing.id }), roles[closing.id] == .closing {
            ordered.append(ordered.remove(at: index))
        }
        let items = ordered.map { StoryItem($0, reason: reason($0, role: roles[$0.id] ?? .development)) }
        return StoryPlan(items: items, summary: summary(ordered, analyzer: analyzer), source: .builtIn)
    }

    static func reason(_ c: StoryCandidate, role: Role) -> String {
        let quote = c.text.isEmpty ? nil : "\u{201C}\(StoryText.shorten(c.text, limit: 48))\u{201D}"
        switch role {
        case .opening:
            return quote.map { "Opens the story: \($0)" } ?? "Opens the story: sets the scene"
        case .peak:
            return quote.map { "The high point: \($0)" } ?? "The high point: the liveliest moment"
        case .closing:
            return quote.map { "Closes the story: \($0)" } ?? "Closes the story: the last good moment"
        case .development:
            if let quote { return "Moves the story on: \(quote)" }
            let tags = c.tags.filter { ["faces", "steady", "lively"].contains($0) }
            return tags.isEmpty ? "A strong moment without speech" : "A strong moment without speech (\(tags.joined(separator: ", ")))"
        }
    }

    static func summary(_ items: [StoryCandidate], analyzer: StoryTextAnalyzing) -> String {
        let videos = Set(items.map(\.videoID)).count
        let moments = items.count == 1 ? "1 moment" : "\(items.count) moments"
        let from = videos == 1 ? "1 video" : "\(videos) videos"
        var counts: [String: Int] = [:]
        for item in items where item.kind == .speech {
            for word in Set(analyzer.keywords(item.text)) { counts[word, default: 0] += 1 }
        }
        let top = counts.filter { $0.value >= 2 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(3).map(\.key)
        if top.isEmpty { return "\(moments) from \(from), in the order they happened" }
        return "\(moments) from \(from), about \(top.joined(separator: ", "))"
    }
}
