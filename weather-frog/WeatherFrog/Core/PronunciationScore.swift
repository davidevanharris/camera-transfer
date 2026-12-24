import Foundation

/// Pure scoring for Language Animals speaking practice. Foundation only: no audio, no speech frameworks,
/// so every rule here is unit-tested (see SpeechCoachTests).
///
/// The scoring is deliberately kind: a child never gets zero stars, a quiet or unrecognised try is
/// "let's try once more", and the recogniser's confidence can only move an exact match between 2 and 3 stars.
enum PronunciationScore {

    // MARK: Types

    /// How forgiving a comparison is.
    enum Leniency: Equatable {
        /// Lowercased, punctuation removed, Hebrew nikud and Russian stress marks removed. Accents are KEPT.
        case exact
        /// As `exact`, and accents are removed too (búho = buho, ё = е), which is how a child's try is compared.
        case lenient
    }

    /// What the screen should say next.
    enum Hint: String, Equatable {
        case great
        case soClose
        case tryOnceMore

        /// Kind words for the child. English, short, never a failure message.
        var kindWords: String {
            switch self {
            case .great: return "Great!"
            case .soClose: return "So close! Listen again:"
            case .tryOnceMore: return "Let's try once more"
            }
        }
    }

    /// One recognised piece of speech, copied out of the recogniser so nothing here needs the Speech framework.
    struct Segment: Equatable {
        let substring: String
        let timestamp: Double
        let duration: Double
        /// 0...1. Zero means the recogniser gave no confidence.
        let confidence: Double
    }

    struct Result: Equatable {
        /// Always 1, 2 or 3. Never 0.
        let stars: Int
        /// The target split into words as written (accents and nikud kept), for showing and replaying.
        let targetWords: [String]
        /// One flag per entry of `targetWords`: did the child's try contain that word.
        let matchedWords: [Bool]
        /// The recognised text that came closest to the target, as the recogniser wrote it. Empty when nothing was heard.
        let closestHeard: String
        let hint: Hint
        /// 0...1 character likeness between the target and `closestHeard` (1 means equal, ignoring accents and case).
        let likeness: Double

        /// False when the try was silent or the recogniser returned nothing.
        var heardSomething: Bool { !closestHeard.isEmpty }

        /// The words that did not match, as written in the target, in order.
        var wordsToPractise: [String] {
            zip(targetWords, matchedWords).filter { !$0.1 }.map { $0.0 }
        }

        /// True when some words matched and some did not, which is when highlighting single words is useful.
        var hasWordsToPractise: Bool {
            matchedWords.contains(true) && matchedWords.contains(false)
        }
    }

    // MARK: Languages

    /// "es-MX" -> "es", "iw" -> "he", "BZJ" -> "bzj".
    static func baseLanguageCode(_ languageCode: String) -> String {
        let lower = languageCode.lowercased()
        let base = lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? lower
        return base == "iw" ? "he" : base
    }

    /// Locales to try for on-device speech recognition, best first. Belize Kriol has none.
    static func recognitionLocales(for languageCode: String) -> [String] {
        switch baseLanguageCode(languageCode) {
        case "en": return ["en-US", "en-GB", "en-AU"]
        case "es": return ["es-MX", "es-US", "es-ES"]
        case "pt": return ["pt-BR"]
        case "fr": return ["fr-FR", "fr-CA"]
        case "it": return ["it-IT"]
        case "ru": return ["ru-RU"]
        case "he": return ["he-IL"]
        case "zh": return ["zh-CN"]
        case "hi": return ["hi-IN"]
        case "ar": return ["ar-SA"]
        case "id": return ["id-ID"]
        case "de": return ["de-DE"]
        case "ja": return ["ja-JP"]
        case "vi": return ["vi-VN"]
        case "tr": return ["tr-TR"]
        default: return []   // and none for Nigerian Pidgin, Egyptian Arabic, Hausa, or where the system has no recogniser
        }
    }

    /// Voices to try for the model voice, best first. Belize Kriol has none.
    static func voiceCandidates(for languageCode: String) -> [String] {
        switch baseLanguageCode(languageCode) {
        case "en": return ["en-US", "en-GB", "en-AU", "en"]
        case "es": return ["es-MX", "es-US", "es-ES", "es"]
        case "pt": return ["pt-BR", "pt"]
        case "fr": return ["fr-FR", "fr-CA", "fr"]
        case "it": return ["it-IT", "it"]
        case "ru": return ["ru-RU", "ru"]
        case "he": return ["he-IL", "he"]
        default:
            // The newer languages: the app's own list (none for Nigerian Pidgin, Egyptian Arabic, Hausa).
            let code = baseLanguageCode(languageCode)
            return LangScript.isVoiceless(code) ? [] : LanguageInfo.builtIn(code).voices
        }
    }

    static func isRightToLeft(_ languageCode: String) -> Bool {
        LangScript.isRightToLeft(languageCode) // Hebrew, Arabic, Egyptian Arabic, Urdu
    }

    /// Leading words that a child may leave off without it counting against them.
    static func articles(for languageCode: String) -> Set<String> {
        switch baseLanguageCode(languageCode) {
        case "en": return ["the", "a", "an", "some"]
        case "es": return ["el", "la", "los", "las", "un", "una", "unos", "unas"]
        case "pt": return ["o", "a", "os", "as", "um", "uma", "uns", "umas"]
        case "fr": return ["le", "la", "les", "l", "un", "une", "des"]
        case "it": return ["il", "lo", "la", "i", "gli", "le", "l", "un", "uno", "una"]
        case "bzj": return ["di", "wan", "wahn", "a"]
        case "de": return ["der", "die", "das", "den", "dem", "ein", "eine", "einen"]
        case "pcm": return ["di", "one"]
        default: return []   // Russian has none; the Hebrew article is a prefix and is left alone.
        }
    }

    // MARK: Normalising

    /// The text ready for comparison: lowercased, punctuation removed, single spaces.
    /// Hebrew nikud and Russian stress marks are always removed. Accents are removed only when `leniency` is `.lenient`.
    static func normalise(_ text: String, languageCode: String, leniency: Leniency = .lenient,
                          dropLeadingArticle: Bool = false) -> String {
        var result = words(text, languageCode: languageCode, leniency: leniency)
        if dropLeadingArticle { result = droppingLeadingArticle(result, languageCode: languageCode) }
        return result.joined(separator: " ")
    }

    /// `normalise` as separate words.
    static func words(_ text: String, languageCode: String, leniency: Leniency = .lenient) -> [String] {
        let source = text.precomposedStringWithCanonicalMapping.lowercased()
        var kept = String.UnicodeScalarView()
        var lastBaseIsCyrillic = false
        for scalar in source.unicodeScalars {
            let value = scalar.value
            // Hebrew cantillation marks and nikud. The maqaf (U+05BE) joins words like a hyphen.
            if (0x0591...0x05C7).contains(value) {
                if value == 0x05BE { kept.append(" ") }
                continue
            }
            // Hebrew geresh and gershayim.
            if value == 0x05F3 || value == 0x05F4 { continue }
            // Russian stress marks: a combining grave or acute accent after a Cyrillic letter.
            if (value == 0x0300 || value == 0x0301) && lastBaseIsCyrillic { continue }
            if CharacterSet.alphanumerics.contains(scalar) {
                kept.append(scalar)
                if !CharacterSet.nonBaseCharacters.contains(scalar) {
                    lastBaseIsCyrillic = (0x0400...0x04FF).contains(value)
                }
            } else {
                // Punctuation, apostrophes, hyphens, symbols and every kind of space.
                kept.append(" ")
                lastBaseIsCyrillic = false
            }
        }
        let pieces = String(kept).split(separator: " ").map(String.init)
        guard leniency == .lenient else { return pieces }
        return pieces.map(removingAccents)
    }

    /// Removes a leading article when a word is left after it.
    static func droppingLeadingArticle(_ words: [String], languageCode: String) -> [String] {
        guard words.count > 1, let first = words.first else { return words }
        return articles(for: languageCode).contains(first) ? Array(words.dropFirst()) : words
    }

    /// Accents off. Cyrillic words only fold ё to е, so that й stays a different letter from и.
    private static func removingAccents(_ word: String) -> String {
        let isCyrillic = word.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        if isCyrillic { return word.replacingOccurrences(of: "\u{0451}", with: "\u{0435}") }
        return word.folding(options: .diacriticInsensitive, locale: nil)
    }

    // MARK: Distance

    /// Classic edit distance: the number of single insertions, deletions and replacements.
    static func editDistance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let replace = previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)
                current[j] = min(replace, previous[j] + 1, current[j - 1] + 1)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// Levenshtein ratio by letters: 1 for equal strings, 0 for nothing in common.
    static func similarity(_ a: String, _ b: String) -> Double {
        let left = Array(a), right = Array(b)
        let longest = max(left.count, right.count)
        guard longest > 0 else { return 1 }
        return 1 - Double(editDistance(left, right)) / Double(longest)
    }

    /// Lines the heard words up against the target words (word-level edit distance) and
    /// says, for each target word, whether the same word was heard in that place.
    static func alignedMatches(target: [String], heard: [String]) -> [Bool] {
        let n = target.count, m = heard.count
        var matched = [Bool](repeating: false, count: n)
        guard n > 0, m > 0 else { return matched }
        // Costs are doubled so a near word (cost 1) lines up in preference to an unrelated one (cost 2).
        func replaceCost(_ i: Int, _ j: Int) -> Int {
            if target[i] == heard[j] { return 0 }
            return similarity(target[i], heard[j]) >= 0.6 ? 1 : 2
        }
        var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { cost[i][0] = i * 2 }
        for j in 0...m { cost[0][j] = j * 2 }
        for i in 1...n {
            for j in 1...m {
                cost[i][j] = min(cost[i - 1][j - 1] + replaceCost(i - 1, j - 1),
                                 cost[i - 1][j] + 2,
                                 cost[i][j - 1] + 2)
            }
        }
        var i = n, j = m
        while i > 0 && j > 0 {
            let replace = replaceCost(i - 1, j - 1)
            if cost[i][j] == cost[i - 1][j - 1] + replace {
                if replace == 0 { matched[i - 1] = true }
                i -= 1
                j -= 1
            } else if cost[i][j] == cost[i - 1][j] + 2 {
                i -= 1
            } else {
                j -= 1
            }
        }
        return matched
    }

    // MARK: Scoring

    /// Below this, an exact match is given 2 stars instead of 3. Zero confidences are treated as "not given".
    static let lowConfidence = 0.2
    /// At or above this character likeness a try is a near miss (2 stars).
    static let nearMissLikeness = 0.6

    /// Scores a child's try.
    ///
    /// - Parameters:
    ///   - target: the word or phrase as written in the lesson.
    ///   - heard: the recogniser's best transcription. Empty when nothing was heard.
    ///   - alternatives: other transcriptions the recogniser offered; any of them may rescue a match.
    ///   - confidences: the recogniser's per-segment confidences, if it gave any. Used only to choose between 2 and 3 stars.
    static func score(target: String, heard: String, alternatives: [String] = [],
                      confidences: [Double] = [], languageCode: String) -> Result {
        // The target as written, one entry per word, each with its comparison form
        // (one written word can be two comparison words: l'oiseau -> l, oiseau).
        let trim = CharacterSet.punctuationCharacters.union(.symbols)
        var targetWords: [String] = []
        var targetParts: [[String]] = []
        for token in target.split(whereSeparator: { $0.isWhitespace }) {
            let parts = words(String(token), languageCode: languageCode, leniency: .lenient)
            guard !parts.isEmpty else { continue }
            targetWords.append(String(token).trimmingCharacters(in: trim))
            targetParts.append(parts)
        }
        let flatTarget = targetParts.flatMap { $0 }

        func tryOnceMore(_ closest: String = "") -> Result {
            Result(stars: 1, targetWords: targetWords,
                   matchedWords: [Bool](repeating: false, count: targetWords.count),
                   closestHeard: closest, hint: .tryOnceMore, likeness: 0)
        }
        guard !flatTarget.isEmpty else { return tryOnceMore() }

        // Every transcription we were given, best first, without blanks or repeats.
        var candidates: [(raw: String, words: [String])] = []
        for raw in [heard] + alternatives {
            let candidateWords = words(raw, languageCode: languageCode, leniency: .lenient)
            guard !candidateWords.isEmpty, !candidates.contains(where: { $0.words == candidateWords }) else { continue }
            candidates.append((raw.trimmingCharacters(in: .whitespacesAndNewlines), candidateWords))
        }
        guard !candidates.isEmpty else { return tryOnceMore() }

        var bestIndex = 0
        var bestLikeness = -1.0
        var bestFraction = -1.0
        var bestMatches: [Bool] = []
        for (index, candidate) in candidates.enumerated() {
            let value = likeness(target: flatTarget, heard: candidate.words, languageCode: languageCode)
            let matches = alignedMatches(target: flatTarget, heard: candidate.words)
            let fraction = Double(matches.filter { $0 }.count) / Double(flatTarget.count)
            if value > bestLikeness || (value == bestLikeness && fraction > bestFraction) {
                bestIndex = index
                bestLikeness = value
                bestFraction = fraction
                bestMatches = matches
            }
        }
        let closest = candidates[bestIndex].raw

        if bestLikeness >= 1 {
            let given = confidences.filter { $0 > 0 }
            let unsure = !given.isEmpty && given.reduce(0, +) / Double(given.count) < lowConfidence
            return Result(stars: unsure ? 2 : 3, targetWords: targetWords,
                          matchedWords: [Bool](repeating: true, count: targetWords.count),
                          closestHeard: closest, hint: unsure ? .soClose : .great, likeness: 1)
        }

        // A written word counts as matched when every comparison word inside it matched.
        var wordMatches: [Bool] = []
        var position = 0
        for parts in targetParts {
            wordMatches.append(bestMatches[position..<(position + parts.count)].allSatisfy { $0 })
            position += parts.count
        }
        let isNearMiss = bestLikeness >= nearMissLikeness || bestFraction >= 0.5
        return Result(stars: isNearMiss ? 2 : 1, targetWords: targetWords, matchedWords: wordMatches,
                      closestHeard: closest, hint: isNearMiss ? .soClose : .tryOnceMore,
                      likeness: max(0, bestLikeness))
    }

    /// 0...1 character likeness of two word lists. A missing leading article on either side is forgiven,
    /// and so is the recogniser joining or splitting words.
    private static func likeness(target: [String], heard: [String], languageCode: String) -> Double {
        func compare(_ a: [String], _ b: [String]) -> Double {
            max(similarity(a.joined(separator: " "), b.joined(separator: " ")),
                similarity(a.joined(), b.joined()))
        }
        let shortTarget = droppingLeadingArticle(target, languageCode: languageCode)
        let shortHeard = droppingLeadingArticle(heard, languageCode: languageCode)
        return max(compare(target, heard), compare(shortTarget, heard), compare(target, shortHeard))
    }

    // MARK: Rhythm likeness (for languages with no recogniser)

    /// Loudness over time: one RMS value per `windowSeconds` of audio samples (-1...1).
    static func loudnessEnvelope(samples: [Float], sampleRate: Double, windowSeconds: Double = 0.02) -> [Float] {
        let window = max(1, Int(sampleRate * windowSeconds))
        guard !samples.isEmpty else { return [] }
        var envelope: [Float] = []
        envelope.reserveCapacity(samples.count / window + 1)
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + window)
            var sum: Float = 0
            for index in start..<end { sum += samples[index] * samples[index] }
            envelope.append((sum / Float(end - start)).squareRoot())
            start = end
        }
        return envelope
    }

    /// How alike two loudness shapes are, 0...1. This is RHYTHM likeness only: the length of the saying,
    /// the number of loud beats (roughly syllables) and the overall rise and fall. It says nothing about
    /// whether the sounds were right, and must never be shown as a correctness score.
    ///
    /// Both arrays are RMS loudness values measured over the same window length; they may have any lengths.
    /// Returns 0 when either is empty or silent.
    static func rhythmLikeness(model: [Float], child: [Float]) -> Double {
        guard let a = trimmedToSound(model), let b = trimmedToSound(child) else { return 0 }
        let durationRatio = Double(min(a.count, b.count)) / Double(max(a.count, b.count))
        let shapeA = resampled(a, to: 48), shapeB = resampled(b, to: 48)
        var difference = 0.0
        for index in 0..<48 { difference += Double(abs(shapeA[index] - shapeB[index])) }
        let shape = max(0, 1 - difference / 48)
        let peaksA = beatCount(shapeA), peaksB = beatCount(shapeB)
        let beats = 1 - Double(abs(peaksA - peaksB)) / Double(max(peaksA, peaksB, 1))
        return min(1, max(0, 0.5 * shape + 0.25 * beats + 0.25 * durationRatio))
    }

    /// The number of loud beats in a loudness shape: a rough count of syllables.
    static func beatCount(_ envelope: [Float]) -> Int {
        guard let loudest = envelope.max(), loudest > 0 else { return 0 }
        let scaled = envelope.map { $0 / loudest }
        // Light smoothing so a wobble inside one syllable is not counted twice.
        var smooth = scaled
        if scaled.count >= 3 {
            for index in 1..<(scaled.count - 1) {
                smooth[index] = (scaled[index - 1] + scaled[index] + scaled[index + 1]) / 3
            }
        }
        let step: Float = 0.15, floor: Float = 0.25
        var count = 0
        var rising = true
        var extreme = smooth[0]
        for value in smooth {
            if rising {
                if value > extreme {
                    extreme = value
                } else if extreme - value >= step {
                    if extreme >= floor { count += 1 }
                    rising = false
                    extreme = value
                }
            } else {
                if value < extreme {
                    extreme = value
                } else if value - extreme >= step {
                    rising = true
                    extreme = value
                }
            }
        }
        if rising && extreme >= floor { count += 1 }
        return count
    }

    /// Cuts the quiet off both ends. Nil when there is no sound at all.
    private static func trimmedToSound(_ envelope: [Float]) -> [Float]? {
        guard let loudest = envelope.max(), loudest > 0.000_01 else { return nil }
        let threshold = loudest * 0.1
        guard let first = envelope.firstIndex(where: { $0 >= threshold }),
              let last = envelope.lastIndex(where: { $0 >= threshold }) else { return nil }
        return Array(envelope[first...last])
    }

    /// Stretches or squeezes to `count` values (straight-line between neighbours) and scales the loudest to 1.
    private static func resampled(_ values: [Float], to count: Int) -> [Float] {
        guard let loudest = values.max(), loudest > 0, count > 1 else { return [Float](repeating: 0, count: count) }
        guard values.count > 1 else { return [Float](repeating: 1, count: count) }
        var result = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let position = Float(index) * Float(values.count - 1) / Float(count - 1)
            let lower = min(values.count - 1, Int(position))
            let upper = min(values.count - 1, lower + 1)
            let fraction = position - Float(lower)
            result[index] = (values[lower] * (1 - fraction) + values[upper] * fraction) / loudest
        }
        return result
    }
}
