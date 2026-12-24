import Foundation

// Language Animals: the words, names and sentences for one language, read from WeatherFrog/Animals/lang-<code>.json.
// Everything in the files is optional, so a missing key, a wrong type or a missing file never stops the app:
// a language that cannot be read is simply not offered.

/// Decodes a value, or gives nil when that one value is malformed, so one bad entry never loses the whole list.
struct LanguageLossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// A key of any name, for reading objects whose keys are ids.
private struct LanguageKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
    init(_ name: String) { stringValue = name }
}

/// Reads a text field that may be missing, null or of the wrong type.
private func languageText(_ container: KeyedDecodingContainer<LanguageKey>, _ name: String) -> String {
    let value: String? = (try? container.decodeIfPresent(String.self, forKey: LanguageKey(name)))
    return value ?? ""
}

/// Reads a yes/no field that may be missing or of the wrong type.
private func languageFlag(_ container: KeyedDecodingContainer<LanguageKey>, _ name: String) -> Bool? {
    let value: Bool? = (try? container.decodeIfPresent(Bool.self, forKey: LanguageKey(name)))
    return value
}

/// The language itself: its code, its names, which way it is written and which voices can say it.
struct LanguageInfo: Decodable, Equatable {
    var code: String
    /// The name in English ("Spanish").
    var en: String
    /// The name in the language itself ("Español").
    var own: String
    /// "ltr" or "rtl".
    var dir: String
    /// Voice language codes to try, best first ("es-MX", "es-US", "es").
    var voices: [String]

    init(code: String, en: String = "", own: String = "", dir: String = "", voices: [String] = []) {
        self.code = code
        self.en = en
        self.own = own
        self.dir = dir
        self.voices = voices
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LanguageKey.self)
        code = languageText(c, "code")
        en = languageText(c, "en")
        own = languageText(c, "own")
        dir = languageText(c, "dir")
        let list: [LanguageLossy<String>]? = (try? c.decodeIfPresent([LanguageLossy<String>].self, forKey: LanguageKey("voices")))
        voices = (list ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
    }

    /// Names for the languages the app knows, used when a file leaves them out.
    static func builtIn(_ code: String) -> LanguageInfo {
        switch code {
        case "en": return LanguageInfo(code: code, en: "English", own: "English", dir: "ltr", voices: ["en-US", "en-GB", "en-AU", "en"])
        case "es": return LanguageInfo(code: code, en: "Spanish", own: "Español", dir: "ltr", voices: ["es-MX", "es-US", "es"])
        case "pt": return LanguageInfo(code: code, en: "Portuguese", own: "Português", dir: "ltr", voices: ["pt-BR", "pt"])
        case "fr": return LanguageInfo(code: code, en: "French", own: "Français", dir: "ltr", voices: ["fr-FR", "fr"])
        case "it": return LanguageInfo(code: code, en: "Italian", own: "Italiano", dir: "ltr", voices: ["it-IT", "it"])
        case "ru": return LanguageInfo(code: code, en: "Russian", own: "Русский", dir: "ltr", voices: ["ru-RU", "ru"])
        case "he": return LanguageInfo(code: code, en: "Hebrew", own: "עברית", dir: "rtl", voices: ["he-IL", "he"])
        case "bzj": return LanguageInfo(code: code, en: "Belize Kriol", own: "Kriol", dir: "ltr", voices: [])
        default: return LanguageInfo(code: code, en: code.uppercased(), own: code.uppercased(), dir: "ltr", voices: [])
        }
    }
}

/// An animal's name in the language.
struct LanguageAnimalName: Decodable, Equatable {
    /// The name in the language being learned.
    var t: String
    var en: String
    var kind: String
    /// How to say it, in letters an English reader can sound out.
    var say: String
    /// The name in Latin letters, for languages written in another alphabet.
    var tr: String
    /// "m" or "f" in a language whose action words change with the animal (Hebrew); otherwise empty.
    var g: String
    /// False when a translator is not yet sure of the entry (Belize Kriol); nil when the file does not say.
    var sure: Bool?

    init(t: String = "", en: String = "", kind: String = "", say: String = "", tr: String = "", g: String = "", sure: Bool? = nil) {
        self.t = t
        self.en = en
        self.kind = kind
        self.say = say
        self.tr = tr
        self.g = g
        self.sure = sure
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LanguageKey.self)
        t = languageText(c, "t")
        en = languageText(c, "en")
        kind = languageText(c, "kind")
        say = languageText(c, "say")
        tr = languageText(c, "tr")
        g = languageText(c, "g").lowercased()
        sure = languageFlag(c, "sure")
    }
}

/// A group of word cards ("Weather").
struct LanguageGroup: Decodable, Equatable, Identifiable {
    var id: String
    var en: String
    var t: String
    var tr: String
    var say: String

    init(id: String, en: String = "", t: String = "", tr: String = "", say: String = "") {
        self.id = id
        self.en = en
        self.t = t
        self.tr = tr
        self.say = say
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LanguageKey.self)
        id = languageText(c, "id")
        en = languageText(c, "en")
        t = languageText(c, "t")
        tr = languageText(c, "tr")
        say = languageText(c, "say")
    }
}

/// The picture on a word card, as the file names it: "wx:sun", "animal:golden:6", "land:choco",
/// "swatch:#f08a24", "dots:3", "pic:leaf", or nothing.
enum LanguageIcon: Equatable {
    /// An SF Symbol name. No icon in the files reads as this any more: weather signs are drawn (see `pic`).
    case symbol(String)
    /// A picture drawn in code by `LanguagePic`: a weather sign ("wx:sun") or a word's own picture ("pic:leaf").
    case pic(String)
    /// One of an animal's bundled pictures (cell 0 to 9).
    case animal(id: String, cell: Int)
    /// A landscape's bundled picture.
    case land(String)
    /// A plain colour, as 0xRRGGBB.
    case swatch(UInt32)
    /// That many dots, for a number.
    case dots(Int)
    /// Nothing usable: the card shows a coloured letter.
    case letter

    static func parse(_ text: String) -> LanguageIcon {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").map(String.init)
        guard parts.count >= 2, !parts[1].isEmpty else { return .letter }
        switch parts[0] {
        case "wx", "pic":
            // Both are drawn from the one table in LanguagePics; "wx" may only name a weather sign.
            guard parts.count == 2, let name = LanguagePics.name(for: parts[0] + ":" + parts[1]) else { return .letter }
            return .pic(name)
        case "animal":
            let cell = parts.count > 2 ? (Int(parts[2]) ?? 0) : 0
            return .animal(id: parts[1], cell: min(max(cell, 0), 9))
        case "land":
            return .land(parts[1])
        case "swatch":
            let hex = parts[1].hasPrefix("#") ? String(parts[1].dropFirst()) : parts[1]
            guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return .letter }
            return .swatch(value)
        case "dots":
            guard let count = Int(parts[1]), count >= 1, count <= 20 else { return .letter }
            return .dots(count)
        default:
            return .letter
        }
    }
}

/// One word card.
struct LanguageWord: Decodable, Equatable, Identifiable {
    var id: String
    var group: String
    var t: String
    var en: String
    var say: String
    var tr: String
    /// A picture for the card when the file gives one; otherwise the card shows a coloured letter.
    var icon: String
    /// The form of an action word used with a feminine animal (Hebrew), with its Latin spelling and how to say it.
    /// Empty when the word has one form only.
    var tf: String
    var trf: String
    var sayf: String
    /// False when a translator is not yet sure of the entry (Belize Kriol); nil when the file does not say.
    var sure: Bool?
    /// Ids of words that must not be offered beside this one as choices (Spanish "nada", swims, and "de nada").
    var avoid: [String]

    /// True when either word lists the other in "avoid".
    static func clash(_ a: LanguageWord, _ b: LanguageWord) -> Bool {
        a.avoid.contains(b.id) || b.avoid.contains(a.id)
    }

    init(id: String, group: String = "", t: String = "", en: String = "", say: String = "", tr: String = "", icon: String = "",
         tf: String = "", trf: String = "", sayf: String = "", sure: Bool? = nil, avoid: [String] = []) {
        self.id = id
        self.group = group
        self.t = t
        self.en = en
        self.say = say
        self.tr = tr
        self.icon = icon
        self.tf = tf
        self.trf = trf
        self.sayf = sayf
        self.sure = sure
        self.avoid = avoid
    }

    /// The word as it is used beside an animal of this gender ("m", "f" or empty): the feminine form when the
    /// animal is feminine and the word has one, otherwise the usual form.
    func form(gender: String) -> (t: String, tr: String, say: String) {
        if gender.lowercased() == "f", !tf.isEmpty {
            return (tf, trf, sayf)
        }
        return (t, tr, say)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LanguageKey.self)
        id = languageText(c, "id")
        group = languageText(c, "group")
        t = languageText(c, "t")
        en = languageText(c, "en")
        say = languageText(c, "say")
        tr = languageText(c, "tr")
        icon = languageText(c, "icon")
        tf = languageText(c, "tf")
        trf = languageText(c, "trf")
        sayf = languageText(c, "sayf")
        sure = languageFlag(c, "sure")
        let list: [LanguageLossy<String>]? = (try? c.decodeIfPresent([LanguageLossy<String>].self, forKey: LanguageKey("avoid")))
        avoid = (list ?? []).compactMap { $0.value }.filter { !$0.isEmpty }
    }
}

/// A sentence in the language with its English meaning: a weather sentence or a pattern such as "{animal} is wearing {clothes}."
struct LanguageSentence: Decodable, Equatable, Identifiable {
    var id: String
    var t: String
    var en: String
    var tr: String
    var say: String
    /// False when a translator is not yet sure of the entry (Belize Kriol); nil when the file does not say.
    var sure: Bool?

    init(id: String = "", t: String = "", en: String = "", tr: String = "", say: String = "", sure: Bool? = nil) {
        self.id = id
        self.t = t
        self.en = en
        self.tr = tr
        self.say = say
        self.sure = sure
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LanguageKey.self)
        id = languageText(c, "id")
        t = languageText(c, "t")
        en = languageText(c, "en")
        tr = languageText(c, "tr")
        say = languageText(c, "say")
        sure = languageFlag(c, "sure")
    }
}

/// One "Match it" question: a word and three different choices, one of which is its meaning.
struct LanguageMatchQuestion: Equatable {
    var answer: LanguageWord
    var choices: [LanguageWord]
}

/// A small generator that always gives the same numbers for the same seed (SplitMix64).
struct LanguageSeed {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A number from 0 up to, but not including, `count`.
    mutating func index(_ count: Int) -> Int {
        guard count > 1 else { return 0 }
        return Int(next() % UInt64(count))
    }
}

/// Everything the app knows in one language.
struct LanguagePack: Decodable, Equatable, Identifiable {
    var version: Int
    /// A note for people who edit the file. The app does not show it.
    var about: String
    var language: LanguageInfo
    /// Animal names by the animal's id in animals.json.
    var animals: [String: LanguageAnimalName]
    var groups: [LanguageGroup]
    var words: [LanguageWord]
    /// Weather sentences by mood id (a FrogMood raw value such as "sunny" or "clearNight").
    var moods: [String: LanguageSentence]
    var phrases: [LanguageSentence]
    /// True once speakers of the language have read the words. A file that does not say counts as not yet read.
    var reviewed: Bool

    var id: String { language.code }
    var code: String { language.code }

    init(language: LanguageInfo, animals: [String: LanguageAnimalName] = [:], groups: [LanguageGroup] = [],
         words: [LanguageWord] = [], moods: [String: LanguageSentence] = [:], phrases: [LanguageSentence] = [], version: Int = 1,
         reviewed: Bool = false) {
        self.version = version
        self.reviewed = reviewed
        self.about = ""
        self.language = language
        self.animals = animals
        self.groups = groups
        self.words = words
        self.moods = moods
        self.phrases = phrases
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: LanguageKey.self)
        let decodedVersion: Int? = (try? c.decodeIfPresent(Int.self, forKey: LanguageKey("version")))
        version = decodedVersion ?? 1
        reviewed = languageFlag(c, "reviewed") ?? false
        about = languageText(c, "about")
        let decodedLanguage: LanguageInfo? = (try? c.decodeIfPresent(LanguageInfo.self, forKey: LanguageKey("language")))
        language = decodedLanguage ?? LanguageInfo(code: "")

        let decodedAnimals: [String: LanguageLossy<LanguageAnimalName>]? =
            (try? c.decodeIfPresent([String: LanguageLossy<LanguageAnimalName>].self, forKey: LanguageKey("animals")))
        var names: [String: LanguageAnimalName] = [:]
        for (key, entry) in decodedAnimals ?? [:] {
            if let name = entry.value, !name.t.isEmpty { names[key] = name }
        }
        animals = names

        let decodedGroups: [LanguageLossy<LanguageGroup>]? =
            (try? c.decodeIfPresent([LanguageLossy<LanguageGroup>].self, forKey: LanguageKey("groups")))
        groups = (decodedGroups ?? []).compactMap { $0.value }.filter { !$0.id.isEmpty }

        let decodedWords: [LanguageLossy<LanguageWord>]? =
            (try? c.decodeIfPresent([LanguageLossy<LanguageWord>].self, forKey: LanguageKey("words")))
        words = (decodedWords ?? []).compactMap { $0.value }.filter { !$0.id.isEmpty && !$0.t.isEmpty }

        let decodedMoods: [String: LanguageLossy<LanguageSentence>]? =
            (try? c.decodeIfPresent([String: LanguageLossy<LanguageSentence>].self, forKey: LanguageKey("moods")))
        var sentences: [String: LanguageSentence] = [:]
        for (key, entry) in decodedMoods ?? [:] {
            if let sentence = entry.value, !sentence.t.isEmpty { sentences[key] = sentence }
        }
        moods = sentences

        let decodedPhrases: [LanguageLossy<LanguageSentence>]? =
            (try? c.decodeIfPresent([LanguageLossy<LanguageSentence>].self, forKey: LanguageKey("phrases")))
        phrases = (decodedPhrases ?? []).compactMap { $0.value }.filter { !$0.t.isEmpty }
    }

    /// True when the pack has nothing to show.
    var isEmpty: Bool {
        animals.isEmpty && words.isEmpty && moods.isEmpty
    }

    /// Reads one language file. `code` is the code in the file's name, used when the file does not say its own.
    /// Gives nil for anything that is not a language file, or one with nothing in it.
    static func decode(_ data: Data, code: String? = nil) -> LanguagePack? {
        let decoded: LanguagePack? = try? JSONDecoder().decode(LanguagePack.self, from: data)
        guard var pack = decoded else { return nil }
        if pack.language.code.isEmpty { pack.language.code = code ?? "" }
        guard !pack.language.code.isEmpty, !pack.isEmpty else { return nil }
        let known = LanguageInfo.builtIn(pack.language.code)
        if pack.language.en.isEmpty { pack.language.en = known.en }
        if pack.language.own.isEmpty { pack.language.own = known.own }
        if pack.language.dir.isEmpty { pack.language.dir = known.dir }
        return pack
    }

    // MARK: Writing direction and voices

    /// True for a language written from right to left, such as Hebrew.
    var isRightToLeft: Bool {
        LanguagePack.isRightToLeft(dir: language.dir, code: language.code)
    }

    static func isRightToLeft(dir: String, code: String) -> Bool {
        let direction = dir.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if direction == "rtl" { return true }
        if direction == "ltr" { return false }
        let base = code.lowercased().split(separator: "-").first.map(String.init) ?? ""
        return ["he", "ar", "fa", "ur", "yi"].contains(base)
    }

    /// The voice to speak with: the first of the file's `voices` that the device has, then any voice of the same
    /// language. A code with no region ("es") matches any region. Gives nil when the device has no such voice.
    static func voiceCode(preferred: [String], languageCode: String, available: [String]) -> String? {
        func normal(_ code: String) -> String {
            code.replacingOccurrences(of: "_", with: "-").lowercased()
        }
        func firstMatch(_ wanted: String) -> String? {
            let want = normal(wanted)
            guard !want.isEmpty else { return nil }
            if let exact = available.first(where: { normal($0) == want }) { return exact }
            // Only a bare language code may stand for any region.
            guard !want.contains("-") else { return nil }
            return available.first { normal($0).hasPrefix(want + "-") }
        }
        for wanted in preferred {
            if let found = firstMatch(wanted) { return found }
        }
        let base = normal(languageCode).split(separator: "-").first.map(String.init) ?? ""
        return firstMatch(base)
    }

    func voiceCode(available: [String]) -> String? {
        LanguagePack.voiceCode(preferred: language.voices, languageCode: language.code, available: available)
    }

    /// The text as a voice should get it: stress marks that are printed over Russian vowels to help a reader
    /// (a separate accent sign after the letter) are taken out, while letters such as "á" and "é" are kept whole.
    static func speakable(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars where scalar.value != 0x0301 {
            kept.append(scalar)
        }
        return String(kept)
    }

    /// Text marked with its language, so VoiceOver reads it with that language's voice.
    static func attributed(_ text: String, code: String) -> AttributedString {
        var result = AttributedString(text)
        if !code.isEmpty { result.languageIdentifier = code }
        return result
    }

    // MARK: Today's weather sentence

    /// The spellings a mood id may have in a file: "clearNight", "clearnight", "clear-night", "clear_night", and "night" for a clear night.
    static func moodKeys(_ mood: String) -> [String] {
        var kebab = ""
        for character in mood {
            if character.isUppercase {
                if !kebab.isEmpty { kebab.append("-") }
                kebab.append(character.lowercased())
            } else {
                kebab.append(character)
            }
        }
        var keys = [mood, mood.lowercased(), kebab, kebab.replacingOccurrences(of: "-", with: "_")]
        if mood == "clearNight" { keys.append("night") }
        var unique: [String] = []
        for key in keys where !unique.contains(key) { unique.append(key) }
        return unique
    }

    /// The weather sentence for a mood, or nil when the file has none. It never borrows another mood's
    /// sentence, because that would say something untrue about the weather.
    func moodSentence(_ mood: String) -> LanguageSentence? {
        for key in LanguagePack.moodKeys(mood) {
            if let found = moods[key] { return found }
        }
        return nil
    }

    /// A plain English weather sentence for a mood, used when a file has no sentence or no English.
    static func englishMood(_ mood: String) -> String {
        switch mood {
        case "sunny": return "It is sunny."
        case "clearNight": return "It is a clear night."
        case "cloudy": return "It is cloudy."
        case "foggy": return "It is foggy."
        case "rainy": return "It is raining."
        case "stormy": return "There is a storm."
        case "snowy": return "It is snowing."
        case "windy": return "It is windy."
        case "hot": return "It is hot."
        case "cold": return "It is cold."
        default: return "Here is today's weather."
        }
    }

    /// What "Today" shows for a mood: the sentence in the language when there is one, and always some English.
    func moodLine(_ mood: String) -> (sentence: LanguageSentence?, en: String) {
        let found = moodSentence(mood)
        let english = found?.en ?? ""
        return (found, english.isEmpty ? LanguagePack.englishMood(mood) : english)
    }

    // MARK: Phrases

    /// Puts words into a pattern such as "{animal} is wearing {clothes}." Gives nil when a gap is left unfilled.
    static func fill(_ template: String, values: [String: String]) -> String? {
        var text = template
        for (key, value) in values where !value.isEmpty {
            text = text.replacingOccurrences(of: "{\(key)}", with: value)
        }
        if text.contains("{") || text.contains("}") { return nil }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { return nil }
        return first.uppercased() + String(text.dropFirst())
    }

    func phrase(id: String) -> LanguageSentence? {
        phrases.first { $0.id == id }
    }

    /// A pattern to build sentences from: one the translators marked as not yet sure ("sure": false) is not used.
    func surePhrase(id: String) -> LanguageSentence? {
        guard let found = phrase(id: id), found.sure != false else { return nil }
        return found
    }

    func word(id: String) -> LanguageWord? {
        words.first { $0.id == id }
    }

    /// True when two words (ids, or keys such as "w:swims") must not be offered together as choices: one of
    /// them lists the other in "avoid". Anything that is not a word gives false.
    func mustNotMeet(_ a: String, _ b: String) -> Bool {
        let first = a.hasPrefix("w:") ? String(a.dropFirst(2)) : a
        let second = b.hasPrefix("w:") ? String(b.dropFirst(2)) : b
        guard let one = word(id: first), let two = word(id: second) else { return false }
        return LanguageWord.clash(one, two)
    }

    // MARK: Word cards

    /// The groups that have at least one word, in the file's order. Words whose group is not listed
    /// are gathered under "More words" (its id is the empty string).
    var wordGroups: [LanguageGroup] {
        var result = groups.filter { group in words.contains { $0.group == group.id } }
        let listed = Set(groups.map { $0.id })
        if words.contains(where: { !listed.contains($0.group) }) {
            result.append(LanguageGroup(id: "", en: "More words"))
        }
        return result
    }

    func words(in group: LanguageGroup) -> [LanguageWord] {
        if group.id.isEmpty {
            let listed = Set(groups.map { $0.id })
            return words.filter { !listed.contains($0.group) }
        }
        return words.filter { $0.group == group.id }
    }

    // MARK: Match it

    /// True when the word's icon names a real picture, not a letter tile (which would show the word's first letter).
    static func hasPicture(_ word: LanguageWord) -> Bool {
        LanguageIcon.parse(word.icon) != .letter
    }

    /// Builds one question. The same words and seed always give the same question. The three choices have
    /// different ids, different words, different meanings and different pictures, and the answer is always one of them.
    /// The choices are shown as pictures alone, so a word plays only when `hasPicture` says it has a real one.
    /// Gives nil when there are fewer than three usable words. `avoiding` keeps the same word from coming twice in a row.
    static func matchQuestion(from words: [LanguageWord], seed: UInt64, avoiding: String? = nil,
                              hasPicture: (LanguageWord) -> Bool = LanguagePack.hasPicture) -> LanguageMatchQuestion? {
        var pool: [LanguageWord] = []
        var pictures: [LanguageIcon] = []
        var ids = Set<String>()
        var meanings = Set<String>()
        var texts = Set<String>()
        for word in words {
            let meaning = word.en.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // Stress marks printed over Russian vowels do not make two words different.
            let text = speakable(word.t).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !word.id.isEmpty, !meaning.isEmpty, !text.isEmpty else { continue }
            guard !ids.contains(word.id), !meanings.contains(meaning), !texts.contains(text) else { continue }
            // Two words with the same picture could not be told apart, so the second one sits out.
            let picture = LanguageIcon.parse(word.icon)
            guard hasPicture(word), picture != .letter, !pictures.contains(picture) else { continue }
            pictures.append(picture)
            ids.insert(word.id)
            meanings.insert(meaning)
            texts.insert(text)
            pool.append(word)
        }
        guard pool.count >= 3 else { return nil }

        var random = LanguageSeed(state: seed)
        var candidates = pool.filter { $0.id != avoiding }
        if candidates.isEmpty { candidates = pool }
        let answer = candidates[random.index(candidates.count)]

        // Words marked "avoid" for each other never sit side by side.
        var others = pool.filter { $0.id != answer.id && !LanguageWord.clash($0, answer) }
        var choices = [answer]
        for _ in 0..<2 {
            guard !others.isEmpty else { return nil }
            let next = others.remove(at: random.index(others.count))
            choices.append(next)
            others.removeAll { LanguageWord.clash($0, next) }
        }
        // Mix the three, so the answer is not always first.
        var position = choices.count - 1
        while position > 0 {
            choices.swapAt(position, random.index(position + 1))
            position -= 1
        }
        return LanguageMatchQuestion(answer: answer, choices: choices)
    }

    /// False for greetings and action words (the "hello" and "actions" groups); true for everything else.
    static func isNamingWord(_ word: LanguageWord) -> Bool {
        !["hello", "actions"].contains(word.group)
    }

    /// What "Match it" says after a tap, in the language and in English, from the file's "yes" and "almost"
    /// phrases ("¡Muy bien!", "¡Casi! Es {word}."). The language part is nil when the file has no such phrase.
    /// The "almost" line says "It is {word}", which only reads well with a naming word, so for a greeting or an
    /// action word a near miss just shows the right word and its meaning.
    func matchReply(correct: Bool, answer: LanguageWord) -> (t: String?, en: String) {
        if !correct && !LanguagePack.isNamingWord(answer) {
            return (answer.t, "\(answer.t) means \(answer.en).")
        }
        let found = surePhrase(id: correct ? "yes" : "almost")
        let target = found.flatMap { LanguagePack.fill($0.t, values: ["word": answer.t]) }
        let english = found.flatMap { LanguagePack.fill($0.en, values: ["word": answer.en]) }
        let plain = correct ? "Well done! \(answer.t) means \(answer.en)." : "Almost! \(answer.t) means \(answer.en)."
        if target == nil { return (nil, plain) }
        return (target, english ?? plain)
    }
}

/// The languages in the app, read once from the bundle.
enum LanguageLibrary {
    /// The order used when lang-index.json is missing.
    static let defaultOrder = ["en", "es", "fr", "pt", "ru", "it", "he", "bzj"]

    /// Every language whose file is in the app and can be read, in display order.
    static let packs: [LanguagePack] = load()

    /// The codes listed in lang-index.json: { "languages": ["es", "pt", ...] }.
    static func decodeIndex(_ data: Data) -> [String] {
        struct Index: Decodable {
            var languages: [LanguageLossy<String>]?
        }
        let index: Index? = try? JSONDecoder().decode(Index.self, from: data)
        var result: [String] = []
        for entry in index?.languages ?? [] {
            guard let code = entry.value?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty,
                  code.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), !result.contains(code) else { continue }
            result.append(code)
        }
        return result
    }

    static func load(bundle: Bundle = .main) -> [LanguagePack] {
        var order = defaultOrder
        if let url = bundle.url(forResource: "lang-index", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            let listed = decodeIndex(data)
            if !listed.isEmpty { order = listed }
        }
        var result: [LanguagePack] = []
        for code in order {
            guard let url = bundle.url(forResource: "lang-\(code)", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let pack = LanguagePack.decode(data, code: code),
                  !result.contains(where: { $0.code == pack.code }) else { continue }
            result.append(pack)
        }
        return result
    }

    /// The pack for a saved choice; Spanish when nothing is saved or the saved one is gone; otherwise the first.
    static func pack(code: String?, in packs: [LanguagePack] = packs) -> LanguagePack? {
        if let code = code, let chosen = packs.first(where: { $0.code == code }) { return chosen }
        return packs.first { $0.code == "es" } ?? packs.first
    }
}

/// "My words": the words a child has heard or turned over, kept on this device only (UserDefaults), one list per language.
struct LanguageWordsStore {
    static let languageKey = "languageAnimalsLanguage"
    static let wordsPrefix = "languageWords."
    /// More than any pack holds; it only stops the list growing without end.
    static let limit = 1000

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved id for a word card.
    static func wordKey(_ id: String) -> String { "w:" + id }
    /// The saved id for an animal's name.
    static func animalKey(_ id: String) -> String { "a:" + id }

    var chosenLanguage: String? {
        defaults.string(forKey: LanguageWordsStore.languageKey)
    }

    func setChosenLanguage(_ code: String) {
        defaults.set(code, forKey: LanguageWordsStore.languageKey)
    }

    /// The saved ids for a language, oldest first.
    func words(for code: String) -> [String] {
        defaults.stringArray(forKey: LanguageWordsStore.wordsPrefix + code) ?? []
    }

    /// Remembers one id for a language (once), and gives back the new list.
    @discardableResult
    func add(_ id: String, for code: String) -> [String] {
        var list = words(for: code)
        guard !id.isEmpty, !code.isEmpty, !list.contains(id) else { return list }
        list.append(id)
        if list.count > LanguageWordsStore.limit { list.removeFirst(list.count - LanguageWordsStore.limit) }
        defaults.set(list, forKey: LanguageWordsStore.wordsPrefix + code)
        return list
    }

    func clear(_ code: String) {
        defaults.removeObject(forKey: LanguageWordsStore.wordsPrefix + code)
    }

    /// Forgets the words of every language. The chosen language stays.
    func clearAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(LanguageWordsStore.wordsPrefix) {
            defaults.removeObject(forKey: key)
        }
        for code in LanguageLibrary.defaultOrder {
            clear(code)
        }
    }
}
