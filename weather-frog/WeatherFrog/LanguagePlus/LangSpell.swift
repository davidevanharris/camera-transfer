import SwiftUI
import UIKit

// Language Animals "plus", feature 16: Spelling. The child builds a word they have met, one letter tile at
// a time. It grows with the word's box in the store:
//   box 0-1  copy      Look and copy: picture, the word shown, hear it; tap the tiles in order.
//   box 2-3  missing   Missing letter: the word with one gap (box 2) or two (box 3), three choices each.
//   box 4    scramble  Scrambled: the word's letters mixed up with up to two extra letters.
//   box 5    memory    From memory: picture and sound only; "Peek at the word" makes the answer "helped".
// A right tile locks in place. A wrong one wobbles and goes back: the first miss makes the round "helped",
// a second miss on the same letter makes the right tile pulse. There is no mark, no cross and no count of
// misses. Scored through the store with skill "b" (building) on the word's key.
//
// Letters are what a reader sees as one letter: a Hebrew letter keeps its vowel points, an accented letter
// is one tile, the stress marks printed over Russian vowels are left out. Spaces, hyphens and apostrophes
// stay where they are and are not tiles. A leading "the" / "la" / "un" is already filled in.

enum LangSpellMode: String, Equatable {
    case copy, missing, scramble, memory
}

/// One letter or sign of a word.
struct LangSpellPart: Equatable {
    /// False for a space, hyphen, apostrophe or other sign: it stays in place and is not a tile.
    var isLetter: Bool
    /// As it is shown.
    var t: String
    /// How it is compared: lower case; a Hebrew letter without its vowel points. Empty for a sign.
    var plain: String
    /// Part of a leading article: shown already filled in.
    var given = false
}

struct LangSpellTile: Equatable, Identifiable {
    let id: Int
    var t: String
    var plain: String
    var used = false
    /// Missing letter only: the gap this choice belongs to.
    var slot: Int?
}

/// What a tap did.
struct LangSpellTap: Equatable {
    var ok: Bool
    var done: Bool
    /// The tap did nothing: the round is over, or the tile cannot be tapped now.
    var ignored = false
    /// The index into `parts` of the letter that was asked for.
    var part: Int?
    /// The id of the right tile, to pulse, after a second miss on the same letter.
    var pulse: Int?
}

/// One spelling round without its screen.
struct LangSpellModel: Equatable {
    let key: String
    let mode: LangSpellMode
    let box: Int
    let parts: [LangSpellPart]
    /// Indexes into `parts` of the letters the child fills, in order.
    let slots: [Int]
    private(set) var tiles: [LangSpellTile]
    /// Indexes into `parts` of the spelling pattern to point out ("sh" in "shoes").
    let pattern: Set<Int>
    private(set) var next = 0
    private(set) var helped = false
    private var misses = 0

    init(key: String, mode: LangSpellMode, box: Int, parts: [LangSpellPart], slots: [Int], tiles: [LangSpellTile], pattern: Set<Int>) {
        self.key = key
        self.mode = mode
        self.box = box
        self.parts = parts
        self.slots = slots
        self.tiles = tiles
        self.pattern = pattern
    }

    var showsWord: Bool { mode == .copy }
    var done: Bool { next >= slots.count }
    var result: LangResult { helped ? .helped : .right }

    /// The tiles that can be tapped now.
    var tray: [LangSpellTile] {
        tiles.filter { !$0.used && (mode != .missing || $0.slot == next) }
    }

    /// The tiles to draw: every tile (used ones leave a hole), or the three choices for the gap in hand.
    var shown: [LangSpellTile] {
        mode == .missing ? tray : tiles
    }

    mutating func tap(_ id: Int) -> LangSpellTap {
        if done { return LangSpellTap(ok: false, done: true, ignored: true) }
        guard let tile = tray.first(where: { $0.id == id }), let index = tiles.firstIndex(where: { $0.id == id }) else {
            return LangSpellTap(ok: false, done: false, ignored: true)
        }
        let part = slots[next]
        let wanted = parts[part].plain
        if tile.plain == wanted {
            tiles[index].used = true
            next += 1
            misses = 0
            return LangSpellTap(ok: true, done: done, part: part)
        }
        helped = true
        misses += 1
        let right = misses >= 2 ? tray.first(where: { $0.plain == wanted }) : nil
        return LangSpellTap(ok: false, done: false, part: part, pulse: right?.id)
    }

    /// The child looked at the word in "from memory".
    mutating func peek() {
        if !done { helped = true }
    }
}

/// A word of the language as the spelling game sees it.
struct LangSpellWord: Equatable {
    var key: String
    var index: Int
    /// The letters the child spells, as they are compared.
    var plains: [String]
    var count: Int { plains.count }
}

struct LangSpellLexicon {
    var words: [LangSpellWord] = []
    /// Every letter of the language's words: how it is compared, and how its tile is written.
    var alphabet: [(plain: String, t: String)] = []
    func word(_ key: String) -> LangSpellWord? { words.first { $0.key == key } }
}

enum LangSpell {
    static let title = "Spelling"
    static let minLetters = 2
    static let maxLetters = 12
    static let size = 6
    /// Words not met yet that may fill a short sitting.
    static let maxUnmet = 3

    /// Leading words that are filled in for the child, so they spell the noun. Russian has none; the
    /// Hebrew article is part of the word and is spelled with it.
    static let articles: [String: [String]] = [
        "en": ["the", "a", "an", "some"],
        "es": ["el", "la", "los", "las", "un", "una", "unos", "unas"],
        "pt": ["o", "a", "os", "as", "um", "uma", "uns", "umas"],
        "fr": ["le", "la", "les", "un", "une", "des"],
        "it": ["il", "lo", "la", "i", "gli", "le", "un", "uno", "una", "dei", "degli", "delle"],
        "bzj": ["di", "wahn", "wan"],
        "de": ["der", "die", "das", "den", "dem", "ein", "eine", "einen"],
        "pcm": ["di", "one"],
    ]
    /// Articles that lean on the word with an apostrophe ("l'étoile").
    static let elided: [String: [String]] = ["fr": ["l", "d"], "it": ["l", "un", "dell"]]
    static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{02BC}"]

    // MARK: Letters

    private static func isCyrillic(_ scalar: Unicode.Scalar) -> Bool {
        (0x0400...0x052F).contains(scalar.value)
    }

    private static func isHebrew(_ scalar: Unicode.Scalar) -> Bool {
        (0x0590...0x05FF).contains(scalar.value) || (0xFB1D...0xFB4F).contains(scalar.value)
    }

    private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    private static func baseCode(_ code: String) -> String {
        let lower = code.lowercased()
        return lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? lower
    }

    /// The text ready to be cut into letters: composed (á is one character), single spaces, the stress
    /// marks over Russian vowels gone.
    static func tidy(_ text: String) -> String {
        let joined = text.precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var result = ""
        for character in joined {
            let scalars = Array(character.unicodeScalars)
            if let first = scalars.first, isCyrillic(first), scalars.count > 1 {
                var kept = String.UnicodeScalarView()
                for scalar in scalars where scalar.value != 0x0301 && scalar.value != 0x0300 { kept.append(scalar) }
                result += String(kept)
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// How a tile is compared: lower case; a Hebrew or Arabic letter by the letter alone, without its vowel
    /// marks. Devanagari, Bengali and Telugu letters keep their vowel signs (कि and का are different letters).
    static func plain(_ tile: String) -> String {
        LangScript.plainLetter(tile)
    }

    /// One part for each letter as a reader sees it (a letter and the marks on it are one part) and one
    /// for each space, hyphen, apostrophe or other sign. In reading order, also for Hebrew.
    static func splitLetters(_ text: String) -> [LangSpellPart] {
        // Grapheme clusters (LangScript): a letter with its vowel signs, a consonant joined by a virama (क्ष),
        // one Chinese character or kana.
        LangScript.graphemes(tidy(text)).map { shown -> LangSpellPart in
            let letter = shown.first.map { $0.isLetter || $0.isNumber } ?? false
            return LangSpellPart(isLetter: letter, t: shown, plain: letter ? plain(shown) : "")
        }
    }

    /// How many characters at the start of the tidied text are a leading article, with its space or
    /// apostrophe; 0 for none.
    static func articleLength(_ text: String, code: String) -> Int {
        let characters = Array(tidy(text))
        let lower = characters.map { String($0).lowercased() }
        let language = baseCode(code)
        var length = 0
        func starts(_ word: String) -> Bool {
            let wanted = Array(word).map { String($0) }
            return lower.count > wanted.count && Array(lower.prefix(wanted.count)) == wanted
        }
        if let leaning = elided[language]?.first(where: { starts($0) && apostrophes.contains(characters[$0.count]) }) {
            length = leaning.count + 1
        } else {
            let list = (articles[language] ?? []).sorted { $0.count > $1.count }
            if let article = list.first(where: { starts($0) && characters[$0.count] == " " }) {
                length = article.count + 1
            }
        }
        // An article with nothing after it is the word itself.
        guard length > 0, characters.dropFirst(length).contains(where: { $0.isLetter || $0.isNumber }) else { return 0 }
        return length
    }

    /// The letters and signs of the whole text; those of a leading article are `given`.
    static func spellWord(_ text: String, code: String) -> [LangSpellPart] {
        let length = articleLength(text, code: code)
        var parts = splitLetters(text)
        for index in parts.indices where index < length { parts[index].given = true }
        return parts
    }

    /// How many letters the child spells.
    static func letterCount(_ parts: [LangSpellPart]) -> Int {
        parts.filter { $0.isLetter && !$0.given }.count
    }

    static func eligible(count: Int) -> Bool {
        count >= minLetters && count <= maxLetters
    }

    /// The way of playing for a box: 0-1 copy, 2-3 missing letter, 4 scrambled, 5 from memory.
    static func mode(box: Int) -> LangSpellMode {
        let b = min(5, max(0, box))
        if b <= 1 { return .copy }
        if b <= 3 { return .missing }
        return b == 4 ? .scramble : .memory
    }

    /// Gaps in the missing-letter game: one at box 2 and below, two from box 3.
    static func gaps(box: Int) -> Int {
        box >= 3 ? 2 : 1
    }

    // MARK: The language's words

    static func lexicon(_ ctx: LangPlusContext) -> LangSpellLexicon {
        var result = LangSpellLexicon()
        var seen = Set<String>()
        for (index, key) in ctx.keys("w").enumerated() {
            guard let entry = ctx.get(key), !entry.t.isEmpty else { continue }
            let letters = spellWord(entry.t, code: ctx.code).filter { $0.isLetter && !$0.given }
            for letter in letters where !seen.contains(letter.plain) {
                seen.insert(letter.plain)
                result.alphabet.append((plain: letter.plain, t: letter.t.lowercased()))
            }
            result.words.append(LangSpellWord(key: key, index: index, plains: letters.map { $0.plain }))
        }
        return result
    }

    private static func counts(_ list: [String]) -> [String: Int] {
        var result: [String: Int] = [:]
        for item in list { result[item, default: 0] += 1 }
        return result
    }

    private static func fits(_ word: [String: Int], in tiles: [String: Int]) -> Bool {
        word.allSatisfy { (tiles[$0.key] ?? 0) >= $0.value }
    }

    /// Up to `count` letters of the language that are not in the word. A letter is left out when, with it
    /// on the tray, the tiles could build another word of the language that the word's own letters could
    /// not: the extra letters never make a second word possible.
    static func pickExtras<G: RandomNumberGenerator>(_ lexicon: LangSpellLexicon, key: String, count: Int,
                                                     using generator: inout G) -> [LangSpellTile] {
        guard let mine = lexicon.word(key), count > 0 else { return [] }
        let others = lexicon.words.filter { $0.plains != mine.plains && $0.count > 0 }.map { counts($0.plains) }
        var tiles = counts(mine.plains)
        var result: [LangSpellTile] = []
        for letter in lexicon.alphabet.shuffled(using: &generator) {
            if result.count >= count { break }
            if tiles[letter.plain] != nil { continue }
            var tried = tiles
            tried[letter.plain] = 1
            if others.contains(where: { fits($0, in: tried) && !fits($0, in: tiles) }) { continue }
            tiles = tried
            result.append(LangSpellTile(id: 0, t: letter.t, plain: letter.plain))
        }
        return result
    }

    /// Wrong letters for a gap. None is the right letter, and none would turn the word into another word
    /// of the language when put in the gap.
    static func gapChoices<G: RandomNumberGenerator>(_ lexicon: LangSpellLexicon, key: String, letter index: Int,
                                                     count: Int = 2, using generator: inout G) -> [LangSpellTile] {
        guard let mine = lexicon.word(key), mine.plains.indices.contains(index) else { return [] }
        let taken = Set(lexicon.words.map { $0.plains })
        var result: [LangSpellTile] = []
        for letter in lexicon.alphabet.shuffled(using: &generator) {
            if result.count >= count { break }
            if letter.plain == mine.plains[index] { continue }
            var tried = mine.plains
            tried[index] = letter.plain
            if taken.contains(tried) { continue }
            result.append(LangSpellTile(id: 0, t: letter.t, plain: letter.plain))
        }
        return result
    }

    /// The places (among the letters the child spells, from 0) of the spelling pattern the plus file lists
    /// this word under, or none. The first sound that lists the word is used, at the first place its
    /// letters appear.
    static func pattern(_ ctx: LangPlusContext, _ key: String, plains: [String]) -> [Int] {
        for sound in ctx.plus?.sounds ?? [] where sound.words.contains(key) {
            let wanted = splitLetters(sound.letters).filter { $0.isLetter }.map { $0.plain }
            guard !wanted.isEmpty, wanted.count <= plains.count else { continue }
            for start in 0...(plains.count - wanted.count) where Array(plains[start..<(start + wanted.count)]) == wanted {
                return Array(start..<(start + wanted.count))
            }
        }
        return []
    }

    static func box(_ ctx: LangPlusContext, _ key: String) -> Int {
        min(5, max(0, ctx.store.item(ctx.code, key).b))
    }

    /// True when the word can be offered: a word card with 2 to 12 letters after its article.
    static func eligible(_ ctx: LangPlusContext, _ key: String) -> Bool {
        guard key.hasPrefix("w:"), let entry = ctx.get(key), !entry.t.isEmpty else { return false }
        return eligible(count: letterCount(spellWord(entry.t, code: ctx.code)))
    }

    // MARK: A round

    /// The round without its screen, or nil for a word that cannot be spelled here.
    static func model<G: RandomNumberGenerator>(_ ctx: LangPlusContext, _ key: String, mode wanted: LangSpellMode? = nil,
                                                box given: Int? = nil, gaps wantedGaps: Int? = nil,
                                                lexicon known: LangSpellLexicon? = nil,
                                                using generator: inout G) -> LangSpellModel? {
        guard eligible(ctx, key), let entry = ctx.get(key) else { return nil }
        let words = known ?? lexicon(ctx)
        let box = min(5, max(0, given ?? LangSpell.box(ctx, key)))
        var mode = wanted ?? LangSpell.mode(box: box)
        // From memory needs something to remember the word by: its sound or its picture.
        if mode == .memory && !ctx.hasVoice && !entry.hasPicture { mode = .scramble }
        let parts = spellWord(entry.t, code: ctx.code)
        let letterParts = parts.indices.filter { parts[$0].isLetter && !parts[$0].given }
        let plains = letterParts.map { parts[$0].plain }
        let found = pattern(ctx, key, plains: plains)
        let marked = Set(found.map { letterParts[$0] })

        var slots: [Int] = []
        var tiles: [LangSpellTile] = []
        var id = 0
        func tile(_ t: String, _ plain: String, slot: Int?) -> LangSpellTile {
            id += 1
            return LangSpellTile(id: id, t: t, plain: plain, slot: slot)
        }
        if mode == .missing {
            let count = max(1, min(wantedGaps ?? gaps(box: box), letterParts.count - 1))
            // The spelling pattern is the part worth looking at, so the gaps fall there first.
            let rest = Array(letterParts.indices).filter { !found.contains($0) }
            let order = found.shuffled(using: &generator) + rest.shuffled(using: &generator)
            let chosen = order.prefix(count).sorted()
            slots = chosen.map { letterParts[$0] }
            for (number, letter) in chosen.enumerated() {
                let right = parts[letterParts[letter]]
                var three = [LangSpellTile(id: 0, t: right.t.lowercased(), plain: right.plain)]
                three += gapChoices(words, key: key, letter: letter, count: 2, using: &generator)
                for choice in three.shuffled(using: &generator) {
                    tiles.append(tile(choice.t, choice.plain, slot: number))
                }
            }
        } else {
            slots = letterParts
            let own = slots.map { LangSpellTile(id: 0, t: parts[$0].t.lowercased(), plain: parts[$0].plain) }
            var extra: [LangSpellTile] = []
            if mode != .copy {
                extra = pickExtras(words, key: key, count: mode == .memory ? 4 : (own.count >= 4 ? 2 : 1), using: &generator)
            }
            var mixed = (own + extra).shuffled(using: &generator)
            // A tray that already reads as the word is no puzzle: mix again a few times when that happens.
            var tries = 0
            while tries < 6, own.count > 1, Array(mixed.prefix(own.count)).map({ $0.plain }) == plains {
                mixed = (own + extra).shuffled(using: &generator)
                tries += 1
            }
            tiles = mixed.map { tile($0.t, $0.plain, slot: nil) }
        }
        return LangSpellModel(key: key, mode: mode, box: box, parts: parts, slots: slots, tiles: tiles, pattern: marked)
    }

    static func model(_ ctx: LangPlusContext, _ key: String, mode: LangSpellMode? = nil, box: Int? = nil) -> LangSpellModel? {
        var generator = SystemRandomNumberGenerator()
        return model(ctx, key, mode: mode, box: box, using: &generator)
    }

    /// A round for the runner, or nil for a word that cannot be spelled here.
    static func spellRound(_ ctx: LangPlusContext, _ key: String, mode: LangSpellMode? = nil) -> LangSpellRound? {
        guard let first = model(ctx, key, mode: mode) else { return nil }
        return LangSpellRound(key: key, start: first)
    }

    static func round(_ ctx: LangPlusContext, _ key: String) -> (any LangRound)? {
        spellRound(ctx, key)
    }

    // MARK: Which words

    /// Every word of the language that can be spelled, in the file's order.
    static func candidates(_ ctx: LangPlusContext) -> [LangSpellWord] {
        lexicon(ctx).words.filter { eligible(count: $0.count) }
    }

    /// The words for one sitting. Words the child has met: those ready for review first, then the lowest
    /// boxes; shortest first within each. When fewer than `size` have been met, up to three words not met
    /// yet are added, shortest first (they are played as "Look and copy").
    static func sessionKeys(_ ctx: LangPlusContext, size: Int = LangSpell.size) -> [String] {
        let all = candidates(ctx)
        func shorter(_ a: LangSpellWord, _ b: LangSpellWord) -> Bool {
            a.count != b.count ? a.count < b.count : a.index < b.index
        }
        let met = all.filter { box(ctx, $0.key) >= 1 }
        let unmet = all.filter { box(ctx, $0.key) < 1 }
        let due = Set(ctx.store.due(ctx.code, keys: met.map { $0.key }))
        let ready = met.filter { due.contains($0.key) }.sorted(by: shorter)
        let later = met.filter { !due.contains($0.key) }.sorted { a, b in
            let boxA = box(ctx, a.key), boxB = box(ctx, b.key)
            return boxA != boxB ? boxA < boxB : shorter(a, b)
        }
        var result = Array((ready + later).prefix(max(0, size)))
        if result.count < size {
            result += unmet.sorted(by: shorter).prefix(min(maxUnmet, size - result.count))
        }
        return result.map { $0.key }
    }

    static func rounds(_ ctx: LangPlusContext) -> [any LangRound] {
        sessionKeys(ctx).compactMap { spellRound(ctx, $0) }.map { $0 as any LangRound }
    }

    // MARK: The feature

    static let feature = LangFeature(
        id: "spell",
        title: LangSpell.title,
        icon: "w:hi",
        order: 16,
        available: { ctx in !LangSpell.candidates(ctx).isEmpty },
        makeView: { ctx in AnyView(LangSpellView(ctx: ctx)) },
        makeRound: { ctx, key in LangSpell.round(ctx, key) }
    )
}

/// One spelling round. Skill "b". It sends "right" (no miss, no peek) or "helped"; never "wrong".
struct LangSpellRound: LangRound {
    let key: String
    /// The round as it starts: its way of playing, its gaps and its tiles.
    let start: LangSpellModel

    var skill: LangSkill { .b }
    var mode: LangSpellMode { start.mode }

    func body(api: LangRoundAPI) -> AnyView {
        AnyView(LangSpellRoundView(api: api, start: start))
    }
}

// MARK: - The round's screen

struct LangSpellRoundView: View {
    @ObservedObject var api: LangRoundAPI
    let start: LangSpellModel
    @Environment(\.palette) private var palette
    @State private var model: LangSpellModel
    @State private var wordShown: Bool
    /// The tile that was just tapped wrongly, and how many times: it wobbles each time.
    @State private var wobbling: Int?
    @State private var wobbles = 0
    /// Where movement is turned down, the tile fades for a moment instead of wobbling.
    @State private var dimmed: Int?
    @State private var pulsing: Int?
    @State private var pulseOn = false
    @State private var sent = false

    init(api: LangRoundAPI, start: LangSpellModel) {
        self.api = api
        self.start = start
        _model = State(initialValue: start)
        _wordShown = State(initialValue: start.showsWord)
    }

    private var ctx: LangPlusContext { api.ctx }
    private var entry: LangEntry? { ctx.get(start.key) }
    private var direction: LayoutDirection { ctx.isRightToLeft ? .rightToLeft : .leftToRight }

    private var ask: String {
        switch model.mode {
        case .copy: return "Look and copy the word"
        case .missing: return "Which letter is missing?"
        case .scramble: return "Build the word"
        case .memory: return "Spell it from memory"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text(ask)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            ctx.picture(start.key, size: 110)
                .accessibilityHidden(true)
            if wordShown { wholeWord }
            if !ctx.hasVoice, let say = entry?.say, !say.isEmpty {
                LanguageSayGuide(say: say, centered: true)
            }
            line
            tray
            if model.mode == .memory && !wordShown && !model.done {
                Button {
                    model.peek()
                    wordShown = true
                } label: {
                    Text("Peek at the word")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .overlay(Capsule().stroke(Color.white, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .onAppear {
            if api.result == nil { api.say(start.key) }
        }
    }

    /// The whole word to look at, with its spelling pattern underlined.
    private var wholeWord: some View {
        var text = AttributedString()
        for (index, part) in model.parts.enumerated() {
            var piece = LanguagePack.attributed(part.t, code: ctx.code)
            if model.pattern.contains(index) { piece.underlineStyle = .single }
            text += piece
        }
        return Text(text)
            .font(.title.bold())
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(LanguagePack.attributed(entry?.t ?? "", code: ctx.code)))
    }

    /// The word being built: the article and the signs in place, a line under each letter still to come.
    private var line: some View {
        ViewThatFits(in: .horizontal) {
            cells(size: 34)
            cells(size: 26)
            cells(size: 20)
            ScrollView(.horizontal, showsIndicators: false) { cells(size: 20) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Your word so far: ") + Text(LanguagePack.attributed(soFar, code: ctx.code)))
    }

    private var soFar: String {
        model.parts.enumerated().map { index, part -> String in
            if let at = model.slots.firstIndex(of: index), at >= model.next { return "_" }
            return part.t
        }.joined()
    }

    private func cells(size: CGFloat) -> some View {
        let now = model.done ? -1 : model.slots[model.next]
        return HStack(spacing: size / 8) {
            ForEach(Array(model.parts.enumerated()), id: \.offset) { index, part in
                cell(index, part, size: size, now: now)
            }
        }
        .environment(\.layoutDirection, direction)
    }

    @ViewBuilder
    private func cell(_ index: Int, _ part: LangSpellPart, size: CGFloat, now: Int) -> some View {
        let at = model.slots.firstIndex(of: index)
        let open = at.map { $0 >= model.next } ?? false
        let marked = model.pattern.contains(index) && (model.mode == .copy || model.mode == .missing)
        if !part.isLetter {
            Text(part.t)
                .font(.system(size: size, weight: .bold, design: .rounded))
                .frame(minWidth: size * 0.4)
        } else {
            VStack(spacing: 2) {
                Text(LanguagePack.attributed(open ? " " : part.t, code: ctx.code))
                    .font(.system(size: size, weight: .bold, design: .rounded))
                    .frame(minWidth: size * 0.8, minHeight: size * 1.5)
                    .background(open ? Color.white.opacity(index == now ? 0.34 : 0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                // A double line marks the spelling pattern: a shape, not only a colour.
                Rectangle()
                    .frame(height: at == nil ? 0 : 3)
                    .opacity(at == nil ? 0 : 1)
                if marked {
                    Rectangle().frame(height: 3)
                }
            }
            .fixedSize()
        }
    }

    /// The letter tiles. Used ones leave a hole, so the others do not jump about.
    private var tray: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
            ForEach(model.shown) { tile in
                tileButton(tile)
            }
        }
        .environment(\.layoutDirection, direction)
        .frame(maxWidth: 420)
    }

    private func tileButton(_ tile: LangSpellTile) -> some View {
        let glow = pulsing == tile.id
        let shake = wobbling == tile.id && !ctx.reduceMotion
        return Button {
            tap(tile)
        } label: {
            Text(LanguagePack.attributed(tile.t, code: ctx.code))
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .frame(minWidth: 52, minHeight: 52)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(palette.card)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white, lineWidth: glow ? 3 : 0)
                    .padding(-6))
        }
        .buttonStyle(.plain)
        .scaleEffect(glow && pulseOn && !ctx.reduceMotion ? 1.14 : 1)
        .modifier(LangSpellWobble(amount: shake ? CGFloat(wobbles) : 0))
        .opacity(tile.used ? 0 : (dimmed == tile.id ? 0.45 : 1))
        .disabled(tile.used || model.done)
        .accessibilityHidden(tile.used)
        .accessibilityHint(glow ? Text("This is the letter to tap.") : Text(""))
    }

    private func tap(_ tile: LangSpellTile) {
        guard !model.done else { return }
        let outcome = model.tap(tile.id)
        guard !outcome.ignored else { return }
        if outcome.ok {
            pulsing = nil
            pulseOn = false
            wobbling = nil
            if outcome.done {
                finish()
            } else {
                letterSound(tile.t)
            }
            return
        }
        letterSound(tile.t)
        if ctx.reduceMotion {
            let id = tile.id
            withAnimation(.easeInOut(duration: 0.2)) { dimmed = id }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if dimmed == id { withAnimation(.easeInOut(duration: 0.2)) { dimmed = nil } }
            }
        } else {
            wobbling = tile.id
            withAnimation(.easeInOut(duration: 0.35)) { wobbles += 1 }
        }
        // Said politely to VoiceOver, as the web version does: a nudge, never a mark.
        UIAccessibility.post(notification: .announcement,
                             argument: outcome.pulse != nil ? "Look for the letter that is glowing." : "Try another letter.")
        if let right = outcome.pulse {
            pulsing = right
            if !ctx.reduceMotion {
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { pulseOn = true }
            }
        }
    }

    /// Names the letter with the language's own voice (in English: "ess", "aitch"); a soft tap that can be
    /// felt where there is no voice. No sound file.
    private func letterSound(_ letter: String) {
        if ctx.hasVoice {
            api.say(letter.lowercased(), slow: false)
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// The whole word is shown and said once more, then the answer is sent.
    private func finish() {
        wordShown = true
        let result = model.result
        let send = {
            guard !sent else { return }
            sent = true
            api.answer(result)
        }
        guard ctx.hasVoice else {
            send()
            return
        }
        api.say(start.key) { send() }
        // A voice that never says it has finished must not hold the child up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { send() }
    }
}

/// A small side-to-side wobble: one full wobble for each step of `amount`.
struct LangSpellWobble: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(amount * .pi * 2), y: 0))
    }
}

// MARK: - The screen

struct LangSpellView: View {
    @ObservedObject var ctx: LangPlusContext
    @Environment(\.palette) private var palette
    @State private var rounds: [any LangRound]

    init(ctx: LangPlusContext) {
        self.ctx = ctx
        _rounds = State(initialValue: LangSpell.rounds(ctx))
    }

    var body: some View {
        if rounds.isEmpty {
            VStack(spacing: 14) {
                Text(LangSpell.title)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("There are no words to spell here yet.")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(palette.sheet.ignoresSafeArea())
        } else {
            LangRoundRunner(ctx: ctx, rounds: rounds, title: LangSpell.title,
                            again: {
                                let fresh = LangSpell.rounds(ctx)
                                return fresh.isEmpty ? rounds : fresh
                            },
                            onDone: { ctx.close() })
        }
    }
}
