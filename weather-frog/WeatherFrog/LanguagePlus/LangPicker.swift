import Foundation

// Language Animals "plus": choosing what to practise, what the other choices are, and filling a sentence
// pattern with words (specification 3.5). Everything here is plain logic with no screen and no saved state
// of its own, so it is all unit-tested.

/// A generator that always gives the same numbers for the same seed (SplitMix64), for tests.
struct LangRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// How the other choices are picked.
enum LangDistractorMode: String, Equatable {
    /// Choices that mean something else: easy ones (other groups) at first, harder (same group) later.
    case meaning
    /// Choices that sound most like the word.
    case sound
}

/// One piece of a filled sentence. `key` is the item the piece came from, or nil for a word of the pattern itself.
struct LangToken: Equatable {
    var t: String
    var key: String?
}

/// A sentence pattern with its gaps filled.
struct LangFilled: Equatable {
    /// In the language being learned.
    var t: String
    var en: String
    /// The sentence split on spaces, in reading order (for Hebrew: logical order, first word first).
    /// Punctuation stays on its word. A name of several words gives several tokens with the same key.
    var tokens: [LangToken]
}

enum LangPicker {

    // MARK: A session

    /// The items for one session: ready ones first (up to `size`), then new ones (up to `maxNew`, and
    /// never more than are left for today), then met ones that are not ready yet, lowest box first.
    /// Neighbours do not share a group where that can be avoided. No item comes twice.
    static func pickSession(_ ctx: LangPlusContext, pool: [String], size: Int = 8, maxNew: Int = 3) -> [String] {
        pickSession(store: ctx.store, code: ctx.code, pool: pool, size: size, maxNew: maxNew) { ctx.get($0)?.group ?? "" }
    }

    static func pickSession(store: LangProgressStore, code: String, pool: [String], size: Int = 8, maxNew: Int = 3,
                            group: (String) -> String) -> [String] {
        guard size > 0 else { return [] }
        var unique: [String] = []
        var used = Set<String>()
        for key in pool where !used.contains(key) {
            used.insert(key)
            unique.append(key)
        }

        var picked = store.due(code, keys: unique, limit: size)
        var taken = Set(picked)

        if picked.count < size {
            let allowed = min(max(0, maxNew), store.newLeftToday(code), size - picked.count)
            if allowed > 0 {
                for key in store.fresh(code, keys: unique, limit: allowed) where !taken.contains(key) {
                    picked.append(key)
                    taken.insert(key)
                }
            }
        }

        if picked.count < size {
            var waiting: [(key: String, box: Int, due: Int64, order: Int)] = []
            for (order, key) in unique.enumerated() where !taken.contains(key) {
                let item = store.item(code, key)
                if item.b >= 1 { waiting.append((key, item.b, item.due, order)) }
            }
            waiting.sort { a, b in
                if a.box != b.box { return a.box < b.box }
                if a.due != b.due { return a.due < b.due }
                return a.order < b.order
            }
            for entry in waiting.prefix(size - picked.count) {
                picked.append(entry.key)
                taken.insert(entry.key)
            }
        }
        return spread(picked, group: group)
    }

    /// Reorders so that two neighbours do not share a group where that can be avoided, keeping the
    /// given order as far as possible.
    static func spread(_ keys: [String], group: (String) -> String) -> [String] {
        var left = keys
        var result: [String] = []
        var last: String?
        while !left.isEmpty {
            var index = 0
            if let last = last, let other = left.firstIndex(where: { group($0) != last }) { index = other }
            let key = left.remove(at: index)
            result.append(key)
            last = group(key)
        }
        return result
    }

    // MARK: Other choices

    /// `n` other items of the same kind as `key` (words with words, animals with animals) to offer beside it.
    /// Never an item whose words are the same as the target's. For "meaning", never two with the same
    /// picture. `requirePicture` keeps only items that have a picture, for picture tiles.
    static func distractors(_ ctx: LangPlusContext, _ key: String, n: Int, mode: LangDistractorMode = .meaning,
                            requirePicture: Bool = false) -> [String] {
        var generator = SystemRandomNumberGenerator()
        return distractors(ctx, key, n: n, mode: mode, requirePicture: requirePicture, using: &generator)
    }

    static func distractors<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ key: String, n: Int, mode: LangDistractorMode = .meaning,
                                                      requirePicture: Bool = false, using generator: inout G) -> [String] {
        guard let target = ctx.get(key) else { return [] }
        // Words the content file marks "avoid" for each other are never offered together.
        let candidates = ctx.keys(target.kind).compactMap { ctx.get($0) }.filter { !ctx.content.mustNotMeet(key, $0.key) }
        let picked = distractors(target: target, candidates: candidates, n: n, mode: mode, box: ctx.store.item(ctx.code, key).b,
                                 languageCode: ctx.code, requirePicture: requirePicture, using: &generator)
        var kept: [String] = []
        for other in picked {
            if kept.contains(where: { ctx.content.mustNotMeet($0, other) }) { continue }
            kept.append(other)
        }
        return kept
    }

    static func distractors<G: RandomNumberGenerator>(target: LangEntry, candidates: [LangEntry], n: Int, mode: LangDistractorMode,
                                                      box: Int, languageCode: String, requirePicture: Bool = false,
                                                      using generator: inout G) -> [String] {
        guard n > 0 else { return [] }
        let targetText = plain(target.t)
        var pool: [LangEntry] = []
        var texts: Set<String> = [targetText]
        for entry in candidates {
            guard entry.key != target.key, entry.kind == target.kind, !entry.t.isEmpty else { continue }
            if requirePicture && !entry.hasPicture { continue }
            // Two cards with the same words would both be right.
            let text = plain(entry.t)
            guard !texts.contains(text) else { continue }
            texts.insert(text)
            pool.append(entry)
        }

        switch mode {
        case .sound:
            let wanted = soundForm(target.t, languageCode: languageCode)
            var ranked: [(key: String, distance: Double, order: Int)] = []
            for (order, entry) in pool.enumerated() {
                let distance = soundDistance(wanted, soundForm(entry.t, languageCode: languageCode))
                ranked.append((entry.key, distance, order))
            }
            ranked.sort { a, b in
                if a.distance != b.distance { return a.distance < b.distance }
                return a.order < b.order
            }
            return ranked.prefix(n).map { $0.key }
        case .meaning:
            let same = pool.filter { $0.group == target.group }.shuffled(using: &generator)
            let other = pool.filter { $0.group != target.group }.shuffled(using: &generator)
            // Early on the other choices come from other groups (easy); later from the same group (harder).
            let ordered = box <= 2 ? other + same : same + other
            var icons = Set<String>()
            if !target.icon.isEmpty { icons.insert(target.icon) }
            var result: [String] = []
            for entry in ordered {
                if result.count >= n { break }
                if !entry.icon.isEmpty {
                    guard !icons.contains(entry.icon) else { continue }
                    icons.insert(entry.icon)
                }
                result.append(entry.key)
            }
            return result
        }
    }

    // MARK: Comparing words

    /// Lower-cased and trimmed, for telling whether two cards have the same words.
    static func plain(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The words as they are compared by sound: lower-cased, accents and marks removed, punctuation
    /// removed, and a leading "the" or "a" of the language dropped. Used for comparing only, never shown.
    static func soundForm(_ text: String, languageCode: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var cleaned = ""
        for character in folded {
            if character.isLetter || character.isNumber {
                cleaned.append(character)
            } else {
                cleaned.append(" ")
            }
        }
        var words = cleaned.split(separator: " ").map(String.init)
        if words.count > 1, PronunciationScore.articles(for: languageCode).contains(words[0]) {
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }

    /// How far apart two sound forms are, from 0 (the same) to 1 (nothing alike): the number of letter
    /// changes divided by the longer length.
    static func soundDistance(_ a: String, _ b: String) -> Double {
        let left = Array(a), right = Array(b)
        let longest = max(left.count, right.count)
        guard longest > 0 else { return 0 }
        return Double(editDistance(left, right)) / Double(longest)
    }

    /// As `soundDistance`, for two items' words as written.
    static func soundDistance(_ a: String, _ b: String, languageCode: String) -> Double {
        soundDistance(soundForm(a, languageCode: languageCode), soundForm(b, languageCode: languageCode))
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let change = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(change, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    // MARK: Sentences

    /// Fills a phrase pattern ("wears", "does", "here", "almost", "yes"). Each of `animal`, `clothes`,
    /// `action` and `word` is an item key ("a:golden", "w:sunhat"); plain text is used as it is, with no key.
    /// Gives nil when the language has no such phrase or a gap is left unfilled.
    static func fill(_ ctx: LangPlusContext, _ phraseId: String, animal: String? = nil, clothes: String? = nil,
                     action: String? = nil, word: String? = nil) -> LangFilled? {
        guard let pattern = ctx.phrase(phraseId) else { return nil }
        var slots: [String: String] = [:]
        if let animal = animal { slots["animal"] = animal }
        if let clothes = clothes { slots["clothes"] = clothes }
        if let action = action { slots["action"] = action }
        if let word = word { slots["word"] = word }
        return fill(t: pattern.t, en: pattern.en, slots: slots, code: ctx.code,
                    known: LangScript.knownWords(ctx.content)) { ctx.get($0) }
    }

    /// False for a word that is not the name of a thing: an action ("walks"), a greeting, a weather sentence,
    /// a command or a sound. "The answer is {word}" and "Can you find {word}?" read badly with these.
    static func isNaming(_ ctx: LangPlusContext, _ key: String) -> Bool {
        guard let entry = ctx.get(key) else { return false }
        return !["actions", "hello", "moods", "commands", "sounds"].contains(entry.group)
    }

    /// The line for a near miss. The name of a thing fills the language's "almost" sentence. Any other word
    /// gets only the sentence's opening ("Almost!") and then the word itself, so the line never reads
    /// "The answer is walks." Nil when the language has no such phrase.
    static func almost(_ ctx: LangPlusContext, _ key: String) -> LangFilled? {
        if isNaming(ctx, key) { return fill(ctx, "almost", word: key) }
        guard let pattern = ctx.phrase("almost"), let entry = ctx.get(key), !entry.t.isEmpty,
              let opening = almostOpening(pattern.t) else { return nil }
        let word = capitalised(entry.t)
        let english = (almostOpening(pattern.en) ?? "Almost!") + " " + capitalised(entry.en)
        return LangFilled(t: opening + " " + word, en: english,
                          tokens: [LangToken(t: opening, key: nil), LangToken(t: word, key: entry.key)])
    }

    /// The start of a pattern up to its first "!" or "." before the gap ("¡Casi!" from "¡Casi! Es {word}."), or nil.
    private static func almostOpening(_ pattern: String) -> String? {
        guard let gap = pattern.range(of: "{") else { return nil }
        let before = pattern[pattern.startIndex..<gap.lowerBound]
        guard let end = before.firstIndex(where: { $0 == "!" || $0 == "." }) else { return nil }
        let opening = String(before[before.startIndex...end]).trimmingCharacters(in: .whitespaces)
        return opening.isEmpty ? nil : opening
    }

    /// Fills any pattern, such as one of the plus file's prompts ("¿Dónde está {word}?"). `slots` maps a
    /// gap's name to an item key or to plain text.
    /// In Chinese and Japanese (`code`, or a pattern written in Chinese characters or kana when no code is given)
    /// there are no spaces to cut at: each filled slot is a word of its own and the fixed text between slots is cut
    /// at the content's own words (`known`), punctuation staying on the word before it.
    static func fill(t template: String, en english: String, slots: [String: String], code: String? = nil,
                     known: [String] = [], lookup: (String) -> LangEntry?) -> LangFilled? {
        let spaceless = code.map { LangScript.noSpaces($0) } ?? LangScript.looksSpaceless(template)
        var tokens: [LangToken] = []
        if spaceless {
            guard let made = spacelessTokens(template, slots: slots, code: code ?? "zh", known: known, lookup: lookup) else { return nil }
            tokens = made
        }
        for piece in (spaceless ? [] : template.split(separator: " ").map(String.init)) {
            var found: (name: String, value: String)?
            for (name, value) in slots where piece.contains("{\(name)}") {
                found = (name, value)
                break
            }
            guard let slot = found else {
                // A gap nobody filled.
                if piece.contains("{") || piece.contains("}") { return nil }
                tokens.append(LangToken(t: piece, key: nil))
                continue
            }
            let entry = lookup(slot.value)
            let words = (entry?.t ?? slot.value).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return nil }
            let filled = piece.replacingOccurrences(of: "{\(slot.name)}", with: words)
            if filled.contains("{") || filled.contains("}") { return nil }
            for part in filled.split(separator: " ").map(String.init) {
                tokens.append(LangToken(t: part, key: entry?.key))
            }
        }
        guard !tokens.isEmpty else { return nil }
        // A sentence starts with a capital letter, as the first version's sentences do.
        tokens[0].t = capitalised(tokens[0].t)

        var meaning = english
        for (name, value) in slots {
            let entry = lookup(value)
            meaning = meaning.replacingOccurrences(of: "{\(name)}", with: entry?.en ?? value)
        }
        if meaning.contains("{") || meaning.contains("}") { meaning = "" }
        return LangFilled(t: tokens.map { $0.t }.joined(separator: spaceless ? "" : " "),
                          en: capitalised(meaning.trimmingCharacters(in: .whitespacesAndNewlines)),
                          tokens: tokens)
    }

    /// The tokens of a Chinese or Japanese pattern: one for each filled slot, the fixed text cut at the
    /// content's own words. Nil when a gap is left unfilled.
    private static func spacelessTokens(_ template: String, slots: [String: String], code: String, known: [String],
                                        lookup: (String) -> LangEntry?) -> [LangToken]? {
        var tokens: [LangToken] = []
        func add(_ word: String, _ key: String?) {
            let isPunctuation = !word.contains(where: { $0.isLetter || $0.isNumber })
            if isPunctuation, !tokens.isEmpty { tokens[tokens.count - 1].t += word } else { tokens.append(LangToken(t: word, key: key)) }
        }
        var rest = Substring(template)
        while !rest.isEmpty {
            guard let open = rest.firstIndex(of: "{") else {
                for word in LangScript.words(String(rest), code: code, known: known) { add(word, nil) }
                break
            }
            for word in LangScript.words(String(rest[rest.startIndex..<open]), code: code, known: known) { add(word, nil) }
            guard let close = rest[open...].firstIndex(of: "}") else { return nil }
            let name = String(rest[rest.index(after: open)..<close])
            guard let value = slots[name] else { return nil }
            let entry = lookup(value)
            let words = (entry?.t ?? value).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return nil }
            for word in words.split(whereSeparator: { $0.isWhitespace }).map(String.init) { add(word, entry?.key) }
            rest = rest[rest.index(after: close)...]
        }
        return tokens
    }

    /// The text with its first letter as a capital; marks such as "¡" before it are left alone.
    static func capitalised(_ text: String) -> String {
        guard let index = text.firstIndex(where: { $0.isLetter }) else { return text }
        var result = text
        result.replaceSubrange(index...index, with: String(text[index]).uppercased())
        return result
    }
}
