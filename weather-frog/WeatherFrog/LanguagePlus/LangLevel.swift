import SwiftUI
import AVFoundation

// Language Animals: "How much do you know?" One calm card the first time a language is opened, then a
// short game that finds out a little more, so nobody has to sit through words they already know.
//
//   1. The card     three big picture choices (a seed, a sprout, a flower), each with a speaker.
//   2. The game     6 to 14 quick rounds that get harder after two right answers and easier after two
//                   misses. It is never called a test, shows no score and cannot be failed.
//   3. The result   a kind line and a plant for the child; the plain result is kept for the grown-up area.
//
// What is kept, in the shared settings ("langSettings.v1", the same JSON as the web app):
//   level       { "<code>": "new" | "some" | "lots" }   what the game found (until it is played: what was chosen)
//   said        { "<code>": "new" | "some" | "lots" }   what the child chose on the card
//   levelCheck  { "<code>": { said, level, tier, knownGroups, knownNames, readsWell, listening, rounds, day } }
// Words answered right on the first try are placed in box 2 through `LangProgressStore.place`; nothing is
// ever lowered or erased. Everyone asks one pure function what a level means: `levelPlan(_:)`.

// MARK: - The level and what it changes (pure)

/// How much of a language a child knows. The raw values are the saved ones.
enum LangLevel: String, CaseIterable, Codable, Equatable, Identifiable {
    case starting = "new"
    case someWords = "some"
    case aLot = "lots"

    var id: String { rawValue }

    /// The garden plant that stands for it: 1 a seed, 2 a sprout, 4 a flower.
    var plantLevel: Int {
        switch self {
        case .starting: return 1
        case .someWords: return 2
        case .aLot: return 4
        }
    }

    var plantName: String {
        switch self {
        case .starting: return "a seed"
        case .someWords: return "a sprout"
        case .aLot: return "a flower"
        }
    }

    /// The tier the game starts at: 1, 2 or 3.
    var startTier: Int {
        switch self {
        case .starting: return 1
        case .someWords: return 2
        case .aLot: return 3
        }
    }
}

/// What a level changes. See `levelPlan(_:)`.
struct LangLevelPlan: Equatable {
    /// Nil before the card has been answered.
    var level: LangLevel?
    var startTier: Int
    /// Quick Peek: whether words are placed ahead, how many words it samples, and whether its
    /// "8 or more right" rule is applied to each group by itself.
    var placement: Bool
    var sampleSize: Int
    var perGroup: Bool
    /// New words in one sitting (the picker's `maxNew`).
    var maxNew: Int
    /// New words a day, or nil to leave the grown-up's setting alone.
    var newPerDay: Int?
    /// The word level (0 to 4) from which reading, building and spelling rounds may be offered for a word.
    var readFrom: Int
    var buildFrom: Int
    var spellFrom: Int
    /// "tap": English is hidden until it is asked for (a grown-up's "always" still wins).
    var english: String
    /// "always", or "setting" to follow the grown-up's choice.
    var soundGuide: String

    /// May a round of this kind ("listen", "picture", "read", "build", "spell") be offered for a word at
    /// this level (0 to 4)?
    func allows(_ kind: String, wordLevel: Int) -> Bool {
        let level = min(4, max(0, wordLevel))
        switch kind {
        case "read": return level >= readFrom
        case "build": return level >= buildFrom
        case "spell": return level >= spellFrom
        default: return true
        }
    }
}

/// What a level changes, for everyone who asks. Nil gives the plan for "just starting" with `level` nil,
/// which is how the app behaves before the card.
func levelPlan(_ level: LangLevel?) -> LangLevelPlan {
    switch level {
    case .someWords:
        // Knows some words: Quick Peek with 10 words; reading from the first level.
        return LangLevelPlan(level: .someWords, startTier: 2, placement: true, sampleSize: 10, perGroup: false, maxNew: 3,
                             newPerDay: nil, readFrom: 1, buildFrom: 2, spellFrom: 2, english: "tap", soundGuide: "setting")
    case .aLot:
        // Knows a lot: Quick Peek with 16 words, group by group; nine new words a day; reading, building
        // and spelling from the start.
        return LangLevelPlan(level: .aLot, startTier: 3, placement: true, sampleSize: 16, perGroup: true, maxNew: 3,
                             newPerDay: 9, readFrom: 0, buildFrom: 0, spellFrom: 0, english: "tap", soundGuide: "setting")
    case .starting, .none:
        // Just starting: nothing placed ahead, three new words a sitting, pictures and listening until a
        // word is a sprout.
        return LangLevelPlan(level: level, startTier: 1, placement: false, sampleSize: 0, perGroup: false, maxNew: 3,
                             newPerDay: nil, readFrom: 2, buildFrom: 2, spellFrom: 2, english: "tap", soundGuide: "always")
    }
}

// MARK: - The wording (the same words as the web app)

enum LangLevelWords {
    static let help = "Ask a grown-up if you are not sure"
    static let notSure = "Not sure"
    static let keep = "Keep it as it is"
    static let change = "Change level"
    static let game = "Let's see which words the animals already know with you"
    static let idk = "I don't know"
    static let next = "Next"
    static let stop = "Stop the game"
    static let go = "Let's go!"

    static func title(code: String, name: String) -> String {
        code == "en" ? "How much can you read and spell?" : "How much \(name.isEmpty ? "this language" : name) do you know?"
    }

    static func choice(_ level: LangLevel, code: String) -> String {
        if code == "en" {
            switch level {
            case .starting: return "I'm learning my letters"
            case .someWords: return "I can read some words"
            case .aLot: return "I can read a lot"
            }
        }
        switch level {
        case .starting: return "I'm just starting"
        case .someWords: return "I know some words"
        case .aLot: return "I know a lot"
        }
    }

    static func result(_ level: LangLevel) -> String {
        switch level {
        case .starting: return "Great! We'll start with some new words."
        case .someWords: return "You know some words already! Let's learn more."
        case .aLot: return "You know lots already! Let's go further."
        }
    }

    static func ask(_ kind: LangCheckKind) -> String {
        switch kind {
        case .hear: return "Listen. Which picture is it?"
        case .text, .read: return "Read the word. Which picture is it?"
        case .hearSentence: return "Listen. Which picture fits?"
        case .readSentence: return "Read it. Which picture fits?"
        case .gap: return "Which word is missing?"
        case .build: return "Put the words in order."
        case .spell: return "Spell the word."
        }
    }
}

// MARK: - The game's rules (pure)

/// The kinds of round. `text` is tier 1 without a voice: the word is shown instead of heard.
enum LangCheckKind: String, Equatable {
    case hear, text, read, hearSentence, readSentence, gap, build, spell

    /// True for the rounds that cannot be done without reading.
    var needsReading: Bool {
        switch self {
        case .hear, .hearSentence: return false
        default: return true
        }
    }
}

struct LangCheckAnswer: Equatable {
    var key: String
    var group: String
    var kind: LangCheckKind
    /// The tier it was asked at, 1 to 3.
    var tier: Int
    var right: Bool
    /// True when "I don't know" was tapped.
    var idk: Bool = false
}

/// What the game found.
struct LangAssessment: Equatable {
    var level: LangLevel
    /// The tier the game ended at, 1 to 3.
    var tier: Int
    /// Group ids, in the order they were first asked.
    var knownGroups: [String]
    var readsWell: Bool
}

enum LangLevelCheck {
    static let minRounds = 6
    static let maxRounds = 14
    /// The opening rounds: two misses in a row at tier 1 do not end the game before this many.
    static let openingRounds = 4
    /// Answers at one tier with no move after which the game may stop.
    static let stableAnswers = 3

    private static func clampTier(_ tier: Int) -> Int { min(3, max(1, tier)) }

    /// The kinds of round for a tier, in turn. Without a voice for the language nothing is "heard".
    static func kinds(tier: Int, voice: Bool, code: String) -> [LangCheckKind] {
        if tier <= 1 { return [voice ? .hear : .text] }
        if tier == 2 { return [.read, voice ? .hearSentence : .readSentence] }
        return code == "en" ? [.spell, .gap, .build] : [.gap, .build]
    }

    /// The result, from the answers in the order they were given.
    ///   a lot        ended at tier 3 with two or more right there
    ///   some words   ended at tier 2 or 3 with two or more right at tier 2 or above, or at least three
    ///                right and half of all
    ///   starting     anything else (and when nothing was asked)
    /// A group is known when two or more of its sampled items were right at tier 2 or above and none
    /// was missed. Reads well: two or more right answers in rounds that need reading, and at least two
    /// in three of those right.
    static func assess(_ answers: [LangCheckAnswer]) -> LangAssessment {
        var tier = answers.first.map { clampTier($0.tier) } ?? 1
        var rightRun = 0
        var missRun = 0
        for answer in answers {
            if answer.right {
                rightRun += 1
                missRun = 0
            } else {
                missRun += 1
                rightRun = 0
            }
            if rightRun >= 2 && tier < 3 {
                tier += 1
                rightRun = 0
                missRun = 0
            } else if missRun >= 2 && tier > 1 {
                tier -= 1
                rightRun = 0
                missRun = 0
            }
        }
        let rights = answers.filter { $0.right }
        let rightAtTop = rights.filter { clampTier($0.tier) == 3 }.count
        let rightAbove = rights.filter { clampTier($0.tier) >= 2 }.count
        let level: LangLevel
        if tier == 3 && rightAtTop >= 2 {
            level = .aLot
        } else if (tier >= 2 && rightAbove >= 2) || (rights.count >= 3 && rights.count * 2 >= answers.count) {
            level = .someWords
        } else {
            level = .starting
        }

        var order: [String] = []
        var high: [String: Int] = [:]
        var missed = Set<String>()
        for answer in answers where !answer.group.isEmpty {
            if !order.contains(answer.group) { order.append(answer.group) }
            if !answer.right {
                missed.insert(answer.group)
            } else if clampTier(answer.tier) >= 2 {
                high[answer.group, default: 0] += 1
            }
        }
        let known = order.filter { !missed.contains($0) && (high[$0] ?? 0) >= 2 }

        let reading = answers.filter { $0.kind.needsReading }
        let readRight = reading.filter { $0.right }.count
        return LangAssessment(level: level, tier: tier, knownGroups: known,
                              readsWell: readRight >= 2 && readRight * 3 >= reading.count * 2)
    }
}

/// The game as it goes. Two right in a row: up a tier. Two misses in a row: down a tier. Two misses in a
/// row at tier 1 end the game (once the four opening rounds have been asked). It also ends after 14
/// rounds, or from 6 rounds on once three answers have been given at one tier with no move.
struct LangCheckState: Equatable {
    var start: LangLevel
    var tier: Int
    /// Rounds answered so far.
    var n = 0
    var rightRun = 0
    var missRun = 0
    /// Answers at this tier since the last move.
    var still = 0
    var done = false
    /// "floor", "max" or "stable" once it is done.
    var why = ""
    var answers: [LangCheckAnswer] = []

    init(said: LangLevel) {
        start = said
        tier = said.startTier
    }

    mutating func step(key: String, group: String, kind: LangCheckKind, right: Bool, idk: Bool = false) {
        guard !done else { return }
        answers.append(LangCheckAnswer(key: key, group: group, kind: kind, tier: tier, right: right, idk: idk))
        n += 1
        still += 1
        if right {
            rightRun += 1
            missRun = 0
        } else {
            missRun += 1
            rightRun = 0
        }
        var moved = false
        if rightRun >= 2 && tier < 3 {
            tier += 1
            moved = true
        } else if missRun >= 2 && tier > 1 {
            tier -= 1
            moved = true
        }
        if moved {
            rightRun = 0
            missRun = 0
            still = 0
        }
        if !moved && tier == 1 && missRun >= 2 && n >= LangLevelCheck.openingRounds {
            done = true
            why = "floor"
        } else if n >= LangLevelCheck.maxRounds {
            done = true
            why = "max"
        } else if still >= LangLevelCheck.stableAnswers && n >= LangLevelCheck.minRounds {
            done = true
            why = "stable"
        }
    }
}

// MARK: - Choosing what to ask (needs a context, no screen)

struct LangCheckChoice: Equatable, Identifiable {
    /// The item's key.
    var id: String
    /// True for a picture tile; false for a tile with words.
    var picture: Bool
    var text: String = ""
    var tr: String = ""
}

/// A sentence about an animal from the language file's own patterns.
struct LangCheckSentence: Equatable {
    var t: String
    var tr: String
    var en: String
    /// The sentence with the word left out ("La rana lleva ___.").
    var gap: String
    var gapTr: String
    /// The sentence in pieces, for building.
    var chunks: [String]
    /// The word as it stands in the sentence (an action beside a feminine animal takes its feminine form).
    var formT: String
    var formTr: String
}

/// One round. With `isTiles` false it is a choice between `choices`; with it true the `tiles` are
/// tapped in order (they are laid out in the order `shown`).
struct LangCheckRound: Equatable {
    var isTiles = false
    var kind: LangCheckKind
    var key: String
    var group: String
    /// A key or words to say aloud; empty when nothing is heard.
    var say = ""
    /// The key of a word to show as text; empty otherwise.
    var word = ""
    /// A sentence to show (with a gap for a gap round); empty otherwise.
    var text = ""
    var textTr = ""
    /// The key of a picture to show beside the prompt; empty otherwise.
    var picture = ""
    /// The English meaning, shown only when a sentence to build cannot be heard.
    var english = ""
    var choices: [LangCheckChoice] = []
    var answer = ""
    var tiles: [String] = []
    var shown: [Int] = []
    var letters = false
    var answerText = ""
}

/// Picks the rounds. Words come two from each group (the first two for "just starting", two from the
/// middle for "some words", the last two for "a lot"), groups taking turns so neighbours differ. No item
/// is asked twice.
final class LangCheckSampler {
    let voice: Bool
    private let ctx: LangPlusContext
    private let start: LangLevel
    private var random: LangRandom
    private var used = Set<String>()
    private var asked: [Int: Int] = [1: 0, 2: 0, 3: 0]
    private var queue: [String] = []

    init(_ ctx: LangPlusContext, said: LangLevel, seed: UInt64 = UInt64.random(in: 1..<UInt64.max)) {
        self.ctx = ctx
        self.start = said
        self.voice = ctx.hasVoice
        self.random = LangRandom(seed: seed)

        var pairs: [[String]] = []
        var rest: [[String]] = []
        for group in ctx.content.groups {
            let keys = ctx.keys("w", group: group.id).filter { hasPicture($0) }
            if keys.count < 2 {
                rest.append(keys)
                continue
            }
            let first: Int
            switch said {
            case .aLot: first = keys.count - 2
            case .someWords: first = max(0, keys.count / 2 - 1)
            case .starting: first = 0
            }
            pairs.append(Array(keys[first..<(first + 2)]))
            rest.append(keys.enumerated().filter { $0.offset < first || $0.offset > first + 1 }.map { $0.element })
        }
        var index = 0
        while index < pairs.count {
            let a = pairs[index]
            let b: [String]? = index + 1 < pairs.count ? pairs[index + 1] : nil
            queue.append(a[0])
            if let b = b { queue.append(b[0]) }
            queue.append(a[1])
            if let b = b { queue.append(b[1]) }
            index += 2
        }
        var position = 0
        var more = true
        while more {
            more = false
            for list in rest where position < list.count {
                queue.append(list[position])
                more = true
            }
            position += 1
        }
    }

    private func hasPicture(_ key: String) -> Bool {
        guard let entry = ctx.get(key) else { return false }
        return !entry.t.isEmpty && entry.hasPicture
    }

    private func shuffled<T>(_ list: [T]) -> [T] {
        list.shuffled(using: &random)
    }

    /// Tile positions 0..<count in an order that is never the right one.
    private func mixed(_ count: Int) -> [Int] {
        let base = Array(0..<count)
        guard count > 1 else { return base }
        for _ in 0..<6 {
            let tried = shuffled(base)
            if tried != base { return tried }
        }
        return Array(base.dropFirst()) + [0]
    }

    private func take(_ keys: [String], where allowed: (String) -> Bool = { _ in true }) -> String? {
        guard let key = keys.first(where: { !used.contains($0) && allowed($0) }) else { return nil }
        used.insert(key)
        return key
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).lowercased() == b.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Other items to stand beside the right one: different words, different English, different pictures.
    private func others(_ key: String, count: Int, pool: [String], icons: Bool = true, near: Bool = false) -> [String] {
        guard let target = ctx.get(key), count > 0 else { return [] }
        let candidates = pool.filter { $0 != key }.compactMap { ctx.get($0) }.filter { entry in
            !entry.t.isEmpty && !LangCheckSampler.same(entry.t, target.t) && !LangCheckSampler.same(entry.en, target.en)
                && (!icons || entry.hasPicture) && !clash(entry.key, key)
        }
        let inGroup = shuffled(candidates.filter { $0.group == target.group })
        let outGroup = shuffled(candidates.filter { $0.group != target.group })
        var result: [String] = []
        var texts = Set<String>()
        var pictures = Set<String>([target.icon])
        for entry in near ? inGroup + outGroup : outGroup + inGroup {
            let text = entry.t.trimmingCharacters(in: .whitespaces).lowercased()
            if texts.contains(text) || (icons && pictures.contains(entry.icon)) || result.contains(where: { clash($0, entry.key) }) { continue }
            texts.insert(text)
            pictures.insert(entry.icon)
            result.append(entry.key)
            if result.count >= count { break }
        }
        return result
    }

    /// True when either word lists the other in "avoid" (Spanish "nada" and "de nada"), as on the web.
    private func clash(_ a: String, _ b: String) -> Bool {
        guard a.hasPrefix("w:"), b.hasPrefix("w:"),
              let x = ctx.content.word(id: LangPlusContext.itemID(of: a)),
              let y = ctx.content.word(id: LangPlusContext.itemID(of: b)) else { return false }
        return LanguageWord.clash(x, y)
    }

    private func pictureChoices(_ keys: [String]) -> [LangCheckChoice] {
        shuffled(keys).map { LangCheckChoice(id: $0, picture: true) }
    }

    /// The animal in an item's picture ("animal:golden:6" gives "golden"), or nil.
    static func iconAnimal(_ icon: String) -> String? {
        if case .animal(let id, _) = LanguageIcon.parse(icon) { return id }
        return nil
    }

    private func fallbackAnimal() -> String? {
        if let today = ctx.animalsToday.first(where: { ctx.content.animals[$0] != nil }) { return today }
        return ctx.keys("a").first.map { LangPlusContext.itemID(of: $0) }
    }

    private func wordRound(_ kind: LangCheckKind, tier: Int, n: Int) -> LangCheckRound? {
        guard let key = take(queue), let entry = ctx.get(key) else { return nil }
        let count = tier == 1 && start == .starting && n < LangLevelCheck.openingRounds ? 2 : 3
        let more = others(key, count: count - 1, pool: ctx.keys("w"), near: tier >= 2)
        guard !more.isEmpty else { return nil }
        var round = LangCheckRound(kind: kind, key: key, group: entry.group)
        if kind == .hear { round.say = key } else { round.word = key }
        round.choices = pictureChoices([key] + more)
        round.answer = key
        return round
    }

    /// The clothes or action word for a sentence: one whose picture is an animal the language has a name for.
    private func sentenceWord(_ group: String, needsAnimalPicture: Bool) -> String? {
        let noAction = Set(ctx.plus?.noAction ?? [])
        let anyAnimal = fallbackAnimal() != nil
        return take(ctx.keys("w", group: group)) { key in
            guard let entry = self.ctx.get(key), !entry.t.isEmpty else { return false }
            guard let animal = LangCheckSampler.iconAnimal(entry.icon) else {
                return !needsAnimalPicture && group == "clothes" && anyAnimal
            }
            return self.ctx.content.animals[animal] != nil && !(group == "actions" && noAction.contains(animal))
        }
    }

    private func sentenceRound(_ kind: LangCheckKind) -> LangCheckRound? {
        let turn = (asked[2] ?? 0) / 2   // every second tier-2 round is a sentence
        let types = ["mood", "wears", "does"]
        for offset in 0..<3 {
            let type = types[(turn + offset) % 3]
            if type == "mood" {
                guard let key = take(ctx.keys("m"), where: { self.hasPicture($0) }), let entry = ctx.get(key) else { continue }
                let more = others(key, count: 2, pool: ctx.keys("m"))
                guard !more.isEmpty else { continue }
                var round = LangCheckRound(kind: kind, key: key, group: entry.group)
                if kind == .hearSentence { round.say = entry.t } else { round.text = entry.t; round.textTr = entry.tr }
                round.choices = pictureChoices([key] + more)
                round.answer = key
                return round
            }
            let group = type == "wears" ? "clothes" : "actions"
            guard let key = sentenceWord(group, needsAnimalPicture: true), let entry = ctx.get(key),
                  let animal = LangCheckSampler.iconAnimal(entry.icon),
                  let sentence = LangCheckSampler.sentence(ctx, phrase: type, animal: animal, wordKey: key) else { continue }
            let more = others(key, count: 2, pool: ctx.keys("w", group: group), near: true)
            guard !more.isEmpty else { continue }
            var round = LangCheckRound(kind: kind, key: key, group: group)
            if kind == .hearSentence { round.say = sentence.t } else { round.text = sentence.t; round.textTr = sentence.tr }
            round.choices = pictureChoices([key] + more)
            round.answer = key
            return round
        }
        return nil
    }

    private func gapRound() -> LangCheckRound? {
        let types = ["wears", "does"]
        for offset in 0..<2 {
            let type = types[((asked[3] ?? 0) + offset) % 2]
            let group = type == "wears" ? "clothes" : "actions"
            guard let key = sentenceWord(group, needsAnimalPicture: false), let entry = ctx.get(key),
                  let animal = LangCheckSampler.iconAnimal(entry.icon) ?? fallbackAnimal(),
                  let sentence = LangCheckSampler.sentence(ctx, phrase: type, animal: animal, wordKey: key) else { continue }
            let more = others(key, count: 2, pool: ctx.keys("w", group: group), icons: false, near: true)
            guard !more.isEmpty else { continue }
            var round = LangCheckRound(kind: .gap, key: key, group: group)
            round.text = sentence.gap
            round.textTr = sentence.gapTr
            round.picture = entry.hasPicture ? key : ""
            round.english = sentence.en
            round.choices = shuffled([key] + more).map { option -> LangCheckChoice in
                if option == key { return LangCheckChoice(id: option, picture: false, text: sentence.formT, tr: sentence.formTr) }
                if let other = LangCheckSampler.sentence(ctx, phrase: type, animal: animal, wordKey: option) {
                    return LangCheckChoice(id: option, picture: false, text: other.formT, tr: other.formTr)
                }
                let plain = ctx.get(option)
                return LangCheckChoice(id: option, picture: false, text: plain?.t ?? "", tr: plain?.tr ?? "")
            }
            round.answer = key
            return round
        }
        return nil
    }

    private func buildRound() -> LangCheckRound? {
        guard let key = sentenceWord("clothes", needsAnimalPicture: false), let entry = ctx.get(key),
              let animal = LangCheckSampler.iconAnimal(entry.icon) ?? fallbackAnimal(),
              let sentence = LangCheckSampler.sentence(ctx, phrase: "wears", animal: animal, wordKey: key),
              sentence.chunks.count == 3, Set(sentence.chunks).count == 3 else { return nil }
        var round = LangCheckRound(isTiles: true, kind: .build, key: key, group: "clothes")
        round.say = voice ? sentence.t : ""
        round.english = sentence.en
        round.picture = entry.hasPicture ? key : ""
        round.tiles = sentence.chunks
        round.shown = mixed(3)
        round.answerText = sentence.t
        return round
    }

    /// A word without its article ("the sun" gives "sun"). English only.
    static func bareEnglish(_ text: String) -> String {
        var word = text.trimmingCharacters(in: .whitespaces).lowercased()
        for article in ["the ", "an ", "a "] where word.hasPrefix(article) {
            word = String(word.dropFirst(article.count))
            break
        }
        return word
    }

    /// English only: a short word (three to five letters, its article left off) from letter tiles.
    private func spellRound() -> LangCheckRound? {
        func short(_ key: String) -> Bool {
            guard let entry = ctx.get(key) else { return false }
            let word = LangCheckSampler.bareEnglish(entry.t)
            return (3...5).contains(word.count) && word.allSatisfy { $0 >= "a" && $0 <= "z" }
        }
        guard let key = take(queue, where: short), let entry = ctx.get(key) else { return nil }
        let word = LangCheckSampler.bareEnglish(entry.t)
        var round = LangCheckRound(isTiles: true, kind: .spell, key: key, group: entry.group)
        round.say = voice ? word : ""
        round.picture = key
        round.tiles = word.map { String($0) }
        round.shown = mixed(round.tiles.count)
        round.letters = true
        round.answerText = word
        return round
    }

    private func make(_ kind: LangCheckKind, tier: Int, n: Int) -> LangCheckRound? {
        switch kind {
        case .hear, .text, .read: return wordRound(kind, tier: tier, n: n)
        case .hearSentence, .readSentence: return sentenceRound(kind)
        case .gap: return gapRound()
        case .build: return buildRound()
        case .spell: return spellRound()
        }
    }

    /// The next round for a tier (`n` rounds have been answered), or nil when nothing is left to ask.
    func next(tier: Int, n: Int) -> LangCheckRound? {
        let level = min(3, max(1, tier))
        let kinds = LangLevelCheck.kinds(tier: level, voice: voice, code: ctx.code)
        let turn = asked[level] ?? 0
        var round: LangCheckRound?
        for offset in 0..<kinds.count where round == nil {
            round = make(kinds[(turn + offset) % kinds.count], tier: level, n: n)
        }
        if round == nil && level > 1 { round = wordRound(.read, tier: level, n: n) }   // nothing harder is left
        if round == nil { round = wordRound(voice ? .hear : .text, tier: level, n: n) }
        asked[level] = turn + 1
        return round
    }

    // MARK: Sentences

    /// "{animal} lleva {clothes}." as [("animal" slot), (" lleva " text), ("clothes" slot), ("." text)].
    static func parts(_ template: String) -> [(slot: Bool, text: String)] {
        var result: [(slot: Bool, text: String)] = []
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            if open > rest.startIndex { result.append((slot: false, text: String(rest[rest.startIndex..<open]))) }
            result.append((slot: true, text: String(rest[rest.index(after: open)..<close])))
            rest = rest[rest.index(after: close)...]
        }
        if !rest.isEmpty { result.append((slot: false, text: String(rest))) }
        return result
    }

    private static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0.isNewline }).joined(separator: " ")
    }

    /// A sentence from the "wears" pattern (with a clothes word) or the "does" pattern (with an action word).
    static func sentence(_ ctx: LangPlusContext, phrase id: String, animal animalID: String, wordKey: String) -> LangCheckSentence? {
        guard let pattern = ctx.content.surePhrase(id: id), !pattern.t.isEmpty,
              let name = ctx.content.animals[animalID], !name.t.isEmpty,
              let word = ctx.content.word(id: LangPlusContext.itemID(of: wordKey)), !word.t.isEmpty else { return nil }
        let slot = id == "wears" ? "clothes" : "action"
        let form = word.form(gender: slot == "action" ? name.g : "")
        func line(_ template: String, animal: String, word: String) -> String {
            var text = ""
            for part in parts(template) {
                if !part.slot { text += part.text } else if part.text == "animal" { text += animal } else if part.text == slot { text += word }
            }
            return LangPicker.capitalised(tidy(text))
        }
        var chunks: [String] = []
        for part in parts(pattern.t) {
            let raw = !part.slot ? part.text : (part.text == "animal" ? name.t : (part.text == slot ? form.t : ""))
            let text = tidy(raw)
            if text.isEmpty { continue }
            if !text.contains(where: { $0.isLetter }), !chunks.isEmpty {
                chunks[chunks.count - 1] += text
            } else {
                chunks.append(text)
            }
        }
        if !chunks.isEmpty { chunks[0] = LangPicker.capitalised(chunks[0]) }
        let hasLatin = !pattern.tr.isEmpty && !name.tr.isEmpty && !form.tr.isEmpty
        return LangCheckSentence(t: line(pattern.t, animal: name.t, word: form.t),
                                 tr: hasLatin ? line(pattern.tr, animal: name.tr, word: form.tr) : "",
                                 en: line(pattern.en, animal: name.en, word: word.en),
                                 gap: line(pattern.t, animal: name.t, word: "___"),
                                 gapTr: hasLatin ? line(pattern.tr, animal: name.tr, word: "___") : "",
                                 chunks: chunks, formT: form.t, formTr: form.tr)
    }
}

// MARK: - What is kept

/// The last game's plain result, for the grown-up area.
struct LangLevelResult: Equatable {
    var said: LangLevel
    var level: LangLevel
    var tier: Int
    var knownGroups: [String]
    /// The groups' names in English, for showing.
    var knownNames: [String]
    var readsWell: Bool
    /// False when the language has no voice on this device, so listening could not be checked.
    var listening: Bool
    var rounds: Int
    /// The local date it was played ("2026-12-24").
    var day: String

    var json: LangJSON {
        .object([
            "said": .string(said.rawValue), "level": .string(level.rawValue), "tier": .int(Int64(tier)),
            "knownGroups": .array(knownGroups.map { LangJSON.string($0) }),
            "knownNames": .array(knownNames.map { LangJSON.string($0) }),
            "readsWell": .bool(readsWell), "listening": .bool(listening), "rounds": .int(Int64(rounds)), "day": .string(day),
        ])
    }

    init(said: LangLevel, level: LangLevel, tier: Int, knownGroups: [String], knownNames: [String], readsWell: Bool,
         listening: Bool, rounds: Int, day: String) {
        self.said = said
        self.level = level
        self.tier = tier
        self.knownGroups = knownGroups
        self.knownNames = knownNames
        self.readsWell = readsWell
        self.listening = listening
        self.rounds = rounds
        self.day = day
    }

    init?(json: LangJSON?) {
        guard case .object(let fields)? = json,
              let level = fields["level"]?.stringValue.flatMap(LangLevel.init(rawValue:)) else { return nil }
        func strings(_ name: String) -> [String] {
            guard case .array(let list)? = fields[name] else { return [] }
            return list.compactMap { $0.stringValue }
        }
        self.level = level
        said = fields["said"]?.stringValue.flatMap(LangLevel.init(rawValue:)) ?? level
        tier = min(3, max(1, fields["tier"]?.intValue ?? 1))
        knownGroups = strings("knownGroups")
        knownNames = strings("knownNames")
        readsWell = fields["readsWell"]?.boolValue ?? false
        listening = fields["listening"]?.boolValue ?? true
        rounds = max(0, fields["rounds"]?.intValue ?? 0)
        day = fields["day"]?.stringValue ?? ""
    }
}

extension LangProgressStore {
    /// The level for a language, or nil when the card has not been answered yet.
    func learnerLevel(_ code: String) -> LangLevel? {
        settings.level?[code].flatMap(LangLevel.init(rawValue:))
    }

    /// What the child chose on the card, or nil.
    func saidLevel(_ code: String) -> LangLevel? {
        settings.said?[code].flatMap(LangLevel.init(rawValue:))
    }

    /// True when the card must be shown: no level is kept for this language yet.
    func needsLevelCard(_ code: String) -> Bool {
        !code.isEmpty && learnerLevel(code) == nil
    }

    func plan(for code: String) -> LangLevelPlan {
        levelPlan(learnerLevel(code))
    }

    /// Stores the level (and, when given, what the child chose). Only settings are written: no word's
    /// progress is touched. A level whose plan asks for more new words a day raises that setting (never
    /// lowers it; a grown-up's later choice stands) unless `raise` is false.
    func setLearnerLevel(_ level: LangLevel, for code: String, said: LangLevel? = nil, raise: Bool = true) {
        guard !code.isEmpty else { return }
        var changed = settings
        var levels = changed.level ?? [:]
        levels[code] = level.rawValue
        changed.level = levels
        if let said = said {
            var chosen = changed.said ?? [:]
            chosen[code] = said.rawValue
            changed.said = chosen
        }
        if raise, let wanted = levelPlan(level).newPerDay, changed.newPerDay < wanted {
            changed.newPerDay = wanted
        }
        settings = changed
    }

    /// Forgets the level of one language, so the card is shown again (the grown-up's "reset this language").
    func clearLearnerLevel(_ code: String) {
        var changed = settings
        changed.level?[code] = nil
        changed.said?[code] = nil
        if case .object(var all)? = changed.extra["levelCheck"] {
            all[code] = nil
            changed.extra["levelCheck"] = .object(all)
        }
        settings = changed
    }

    /// The last game's result for a language, or nil when it has not been finished.
    func levelCheckResult(_ code: String) -> LangLevelResult? {
        guard case .object(let all)? = settings.extra["levelCheck"] else { return nil }
        return LangLevelResult(json: all[code])
    }

    /// The end of the game: places the rest of every known group in box 2 (never lowering a box), stores
    /// the measured level beside what the child chose, and keeps the plain result for the grown-up area.
    @discardableResult
    func finishLevelCheck(_ ctx: LangPlusContext, said: LangLevel, answers: [LangCheckAnswer]) -> LangLevelResult {
        let code = ctx.code
        let found = LangLevelCheck.assess(answers)
        for group in found.knownGroups {
            for key in group == "moods" ? ctx.keys("m") : ctx.keys("w", group: group) {
                place(code, key, box: 2)
            }
        }
        let names = found.knownGroups.map { id -> String in
            if let group = ctx.content.groups.first(where: { $0.id == id }), !group.en.isEmpty { return group.en }
            return id == "moods" ? "Weather sentences" : id
        }
        let result = LangLevelResult(said: said, level: found.level, tier: found.tier, knownGroups: found.knownGroups,
                                     knownNames: names, readsWell: found.readsWell, listening: ctx.hasVoice,
                                     rounds: answers.count, day: today)
        setLearnerLevel(found.level, for: code, said: said)
        var changed = settings
        var all: [String: LangJSON] = [:]
        if case .object(let old)? = changed.extra["levelCheck"] { all = old }
        all[code] = result.json
        changed.extra["levelCheck"] = .object(all)
        changed.placed[code] = true   // Quick Peek's own first question is not needed now
        settings = changed
        return result
    }
}

/// What Today's Hop and the other games ask before choosing a round.
enum LangLevelRules {
    /// May a word in this box be asked with reading rounds earlier than the app's own rule (box 3)?
    /// Only once a level is kept.
    static func earlyReading(_ store: LangProgressStore, _ code: String, box: Int) -> Bool {
        guard let level = store.learnerLevel(code) else { return false }
        return levelPlan(level).allows("read", wordLevel: LangProgressStore.level(box: box))
    }

    /// May a round be borrowed from this game ("gap" reads, "build" builds, "spell" spells) for a word in
    /// this box? Always yes before the card.
    static func lendAllowed(_ store: LangProgressStore, _ code: String, feature: String, box: Int) -> Bool {
        guard let level = store.learnerLevel(code) else { return true }
        let kind: String
        switch feature {
        case "gap": kind = "read"
        case "build": kind = "build"
        case "spell": kind = "spell"
        default: return true
        }
        return levelPlan(level).allows(kind, wordLevel: LangProgressStore.level(box: box))
    }

    /// New words in one sitting for this language.
    static func maxNew(_ store: LangProgressStore, _ code: String) -> Int {
        store.plan(for: code).maxNew
    }
}

// MARK: - The screens

/// Reads the card's own (English) words aloud with an English voice that lives on the device.
final class LangLevelVoice {
    private let synthesizer = AVSpeechSynthesizer()
    private static let english: AVSpeechSynthesisVoice? =
        AVSpeechSynthesisVoice(language: "en-US") ?? AVSpeechSynthesisVoice(language: "en-GB")

    static var canSpeak: Bool { english != nil }

    func say(_ text: String) {
        guard let voice = LangLevelVoice.english, !text.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }
}

/// A round speaker button for a line of English. Nothing is shown when the device has no English voice.
struct LangLevelSpeaker: View {
    var text: String
    var voice: LangLevelVoice

    var body: some View {
        if LangLevelVoice.canSpeak {
            Button {
                voice.say(text)
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.title3)
                    .frame(minWidth: 48, minHeight: 48)
                    .background(Color.white.opacity(0.18), in: Circle())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hear it: \(text)")
        }
    }
}

/// The card: "How much <language> do you know?" Three big picture choices; no wrong one.
struct LangLevelCard: View {
    var code: String
    var languageName: String
    /// The choice to mark as the present one, when the level is being changed.
    var current: LangLevel?
    /// True the first time: then there is no "Keep it as it is".
    var first: Bool
    var voice: LangLevelVoice
    var choose: (LangLevel) -> Void
    var keep: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        let title = LangLevelWords.title(code: code, name: languageName)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                LangLevelSpeaker(text: title, voice: voice)
            }
            ForEach(LangLevel.allCases) { level in
                let words = LangLevelWords.choice(level, code: code)
                let isNow = !first && level == current
                HStack(alignment: .center, spacing: 10) {
                    Button {
                        choose(level)
                    } label: {
                        HStack(spacing: 14) {
                            LangPlant(level: level.plantLevel, size: 64)
                            Text(words)
                                .font(.title3.bold())
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if isNow {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title2)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                        .background(Color.white.opacity(isNow ? 0.3 : 0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.white.opacity(isNow ? 1 : 0.35), lineWidth: isNow ? 3 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(words)
                    .accessibilityAddTraits(isNow ? .isSelected : [])
                    LangLevelSpeaker(text: words, voice: voice)
                }
            }
            HStack(alignment: .center, spacing: 10) {
                Text(LangLevelWords.help)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LangLevelSpeaker(text: LangLevelWords.help, voice: voice)
            }
            HStack(spacing: 10) {
                softButton(LangLevelWords.notSure) { choose(.starting) }
                if !first {
                    softButton(LangLevelWords.keep, action: keep)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
    }

    private func softButton(_ words: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(words)
                .font(.headline)
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background(Color.white.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// The game. Every answer is kept as it is given, so leaving at any moment loses nothing.
struct LangLevelCheckView: View {
    @ObservedObject var context: LangPlusContext
    var said: LangLevel
    var voice: LangLevelVoice
    /// Called with the answers when the game ends by itself; with nil when there was nothing to ask.
    var finished: ([LangCheckAnswer]?) -> Void
    var stop: () -> Void
    @Environment(\.palette) private var palette
    @State private var sampler: LangCheckSampler?
    @State private var state: LangCheckState
    @State private var round: LangCheckRound?
    @State private var answered = false
    @State private var wasRight = false
    /// Tile positions tapped so far, in order (tile rounds).
    @State private var built: [Int] = []
    /// Counts the rounds shown, so a late timer never moves a newer round on.
    @State private var turn = 0

    init(context: LangPlusContext, said: LangLevel, voice: LangLevelVoice,
         finished: @escaping ([LangCheckAnswer]?) -> Void, stop: @escaping () -> Void) {
        self.context = context
        self.said = said
        self.voice = voice
        self.finished = finished
        self.stop = stop
        _state = State(initialValue: LangCheckState(said: said))
    }

    var body: some View {
        VStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text(LangLevelWords.game)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                LangLevelSpeaker(text: LangLevelWords.game, voice: voice)
                Button {
                    context.stopSaying()
                    stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(minWidth: 48, minHeight: 48)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LangLevelWords.stop)
            }
            if let round = round {
                roundView(round)
                if !answered {
                    Button {
                        settle(round, right: false, idk: true)
                    } label: {
                        Text(LangLevelWords.idk)
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if !wasRight {
                    Button {
                        advance()
                    } label: {
                        Text(LangLevelWords.next)
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Color.white, in: Capsule())
                            .foregroundStyle(palette.card)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
        .onAppear(perform: begin)
        .onDisappear { context.stopSaying() }
    }

    @ViewBuilder
    private func roundView(_ round: LangCheckRound) -> some View {
        let ask = LangLevelWords.ask(round.kind)
        HStack(alignment: .center, spacing: 10) {
            Text(ask)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            LangLevelSpeaker(text: ask, voice: voice)
        }
        HStack(alignment: .center, spacing: 14) {
            if !round.say.isEmpty {
                Button {
                    context.say(round.say)
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.title)
                        .frame(minWidth: 64, minHeight: 64)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hear it again")
            }
            if !round.picture.isEmpty {
                context.picture(round.picture, size: 112)
            }
            if !round.word.isEmpty, let entry = context.get(round.word) {
                targetText(entry.t, latin: entry.tr, guide: context.hasVoice ? "" : entry.say, font: .largeTitle.bold())
            }
            if !round.text.isEmpty {
                targetText(round.text, latin: round.textTr, guide: "", font: .title2.bold())
            }
        }
        if round.isTiles && round.say.isEmpty && !round.english.isEmpty {
            Text(round.english)
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        if round.isTiles {
            tilesView(round)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                ForEach(round.choices) { choice in
                    choiceButton(choice, round: round)
                }
            }
        }
    }

    private func targetText(_ text: String, latin: String, guide: String, font: Font) -> some View {
        VStack(spacing: 2) {
            Text(LanguagePack.attributed(text, code: context.code))
                .font(font)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !latin.isEmpty {
                Text(latin)
                    .font(.subheadline)
                    .italic()
            }
            if !guide.isEmpty {
                Text("Say: \(guide)")
                    .font(.footnote)
            }
        }
    }

    private func choiceButton(_ choice: LangCheckChoice, round: LangCheckRound) -> some View {
        let isAnswer = choice.id == round.answer
        let showRight = answered && isAnswer
        let spoken: String = choice.picture ? (context.get(choice.id)?.en ?? "Picture") : choice.text
        let mark: String = showRight ? "This is the one" : ""
        return Button {
            guard !answered else { return }
            settle(round, right: isAnswer, idk: false)
        } label: {
            VStack(spacing: 4) {
                if choice.picture {
                    context.picture(choice.id, size: 88)
                } else {
                    Text(LanguagePack.attributed(choice.text, code: context.code))
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if !choice.tr.isEmpty {
                        Text(choice.tr)
                            .font(.subheadline)
                            .italic()
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 104)
            .background(Color.white.opacity(showRight ? 0.34 : 0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(showRight ? 1 : 0.35), style: StrokeStyle(lineWidth: showRight ? 4 : 1, dash: showRight && !wasRight ? [8, 6] : [])))
            .opacity(answered && !isAnswer ? 0.35 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityValue(mark)
    }

    @ViewBuilder
    private func tilesView(_ round: LangCheckRound) -> some View {
        let placed = answered ? Array(round.tiles.indices) : built
        let rightToLeft = !round.letters && context.isRightToLeft
        // The answer so far.
        HStack(spacing: 8) {
            ForEach(placed, id: \.self) { index in
                tileLabel(round.tiles[index])
                    .background(Color.white.opacity(0.3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if placed.isEmpty {
                Text(" ").frame(minHeight: 48)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Your answer: " + placed.map { round.tiles[$0] }.joined(separator: round.letters ? "" : " ")))
        if !answered {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: round.letters ? 56 : 120), spacing: 8)], spacing: 8) {
                ForEach(round.shown.filter { !built.contains($0) }, id: \.self) { index in
                    Button {
                        tapTile(index, round: round)
                    } label: {
                        tileLabel(round.tiles[index])
                            .frame(maxWidth: .infinity)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        }
    }

    private func tileLabel(_ text: String) -> some View {
        Text(LanguagePack.attributed(text, code: context.code))
            .font(.title3.bold())
            .padding(.horizontal, 12)
            .frame(minWidth: 48, minHeight: 48)
    }

    // Tiles are tapped in order. The first tile out of place ends the round, kindly: the answer is shown.
    private func tapTile(_ index: Int, round: LangCheckRound) {
        guard !answered, built.count < round.tiles.count else { return }
        if round.tiles[index] != round.tiles[built.count] {
            settle(round, right: false, idk: false)
            return
        }
        built.append(index)
        if built.count >= round.tiles.count { settle(round, right: true, idk: false) }
    }

    private func begin() {
        guard sampler == nil else { return }
        let made = LangCheckSampler(context, said: said)
        sampler = made
        guard let first = made.next(tier: state.tier, n: 0) else {
            finished(nil)
            return
        }
        show(first)
    }

    private func show(_ next: LangCheckRound) {
        context.stopSaying()
        turn += 1
        answered = false
        wasRight = false
        built = []
        round = next
        if !next.say.isEmpty { context.say(next.say) }
    }

    /// The answer is in: keep it, show the right one, and nothing else. A right answer moves on by itself.
    private func settle(_ round: LangCheckRound, right: Bool, idk: Bool) {
        guard !answered else { return }
        answered = true
        wasRight = right
        if right { context.store.place(context.code, round.key, box: 2) }
        state.step(key: round.key, group: round.group, kind: round.kind, right: right, idk: idk)
        if right {
            let mine = turn
            DispatchQueue.main.asyncAfter(deadline: .now() + (context.reduceMotion ? 0.4 : 0.8)) {
                if mine == turn { advance() }
            }
        }
    }

    private func advance() {
        guard let sampler = sampler else { return }
        if !state.done, let next = sampler.next(tier: state.tier, n: state.n) {
            show(next)
        } else {
            context.stopSaying()
            finished(state.answers)
        }
    }
}

/// The child's result: a kind line and their plant. No numbers.
struct LangLevelResultCard: View {
    var level: LangLevel
    var voice: LangLevelVoice
    var go: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        let line = LangLevelWords.result(level)
        VStack(spacing: 14) {
            LangPlant(level: level.plantLevel, size: 120)
            HStack(alignment: .center, spacing: 10) {
                Text(line)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                LangLevelSpeaker(text: line, voice: voice)
            }
            Button(action: go) {
                Text(LangLevelWords.go)
                    .font(.title3.bold())
                    .padding(.horizontal, 28)
                    .frame(minHeight: 56)
                    .background(Color.white, in: Capsule())
                    .foregroundStyle(palette.card)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
    }
}

/// Wraps the parts of Language Animals that come after the language chooser. A language with no level
/// gets the card before anything else; after it comes the game, then the result, then the parts
/// themselves with a small "Change level" button above them.
/// True while the "which words do you know" game is on screen.
struct LangLevelGameOnScreenKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct LangLevelGate<Content: View>: View {
    var pack: LanguagePack
    @ObservedObject private var store: LangProgressStore
    private let content: () -> Content
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changing = false
    /// What the child chose, while the game is on screen.
    @State private var checking: LangLevel?
    @State private var result: LangLevel?
    @State private var context: LangPlusContext?
    @State private var voice = LangLevelVoice()

    init(pack: LanguagePack, store: LangProgressStore = .shared, @ViewBuilder content: @escaping () -> Content) {
        self.pack = pack
        self.content = content
        _store = ObservedObject(wrappedValue: store)
    }

    var body: some View {
        let code = pack.code
        VStack(alignment: .leading, spacing: 14) {
            if let said = checking, let context = context, context.code == code {
                LangLevelCheckView(context: context, said: said, voice: voice,
                                   finished: { answers in finish(said, answers) },
                                   stop: { checking = nil })
                    .id(code + said.rawValue)
            } else if let level = result {
                LangLevelResultCard(level: level, voice: voice) { result = nil }
            } else if changing || store.needsLevelCard(code) {
                LangLevelCard(code: code, languageName: pack.language.en,
                              current: store.saidLevel(code) ?? store.learnerLevel(code),
                              first: store.needsLevelCard(code), voice: voice,
                              choose: { level in choose(level) },
                              keep: { changing = false })
                // Older learners only (LangAdvancedViews.swift): plain text, no picture or speaker.
                LangAdvOlderLine(code: code, languageName: pack.language.en, store: store)
            } else {
                changeButton(code)
                content()
            }
        }
        // The screen hides its title and the language chooser while the game is up, so the game fits one screen.
        .preference(key: LangLevelGameOnScreenKey.self, value: checking != nil && context?.code == code)
        .onChange(of: pack.code) { _, _ in
            voice.stop()
            context?.stopSaying()
            changing = false
            checking = nil
            result = nil
            context = nil
        }
        .onDisappear { voice.stop() }
    }

    @ViewBuilder
    private func changeButton(_ code: String) -> some View {
        if let level = store.learnerLevel(code) {
            HStack {
                Spacer(minLength: 0)
                Button {
                    changing = true
                } label: {
                    HStack(spacing: 8) {
                        LangPlant(level: level.plantLevel, size: 32)
                        Text(LangLevelWords.change)
                            .font(.headline)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(palette.card.opacity(0.94), in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(LangLevelWords.change). Now: \(LangLevelWords.choice(level, code: code)) (\(level.plantName))")
            }
        }
    }

    // A choice on the card: kept at once (so the card is not shown again), then the game.
    private func choose(_ level: LangLevel) {
        voice.stop()
        store.setLearnerLevel(level, for: pack.code, said: level, raise: false)
        changing = false
        result = nil
        // Made here and now (not in a later task) so the words never flash up between the card and the game.
        let animals = DailyScene.animals(day: DailyScene.dayNumber(for: Date())).map { $0.id }
        context = LangPlusContext.make(pack: pack, store: store, animalsToday: animals, reduceMotion: reduceMotion)
        checking = level
    }

    private func finish(_ said: LangLevel, _ answers: [LangCheckAnswer]?) {
        if let answers = answers, let context = context {
            result = store.finishLevelCheck(context, said: said, answers: answers).level
        } else {
            // No game on this device: what the child chose stands.
            store.setLearnerLevel(said, for: pack.code, said: said)
            result = said
        }
        checking = nil
    }
}

/// A row for the grown-up area: what the child chose, what the game found, the word groups that seem
/// known, and a way to play the game again. Plain words; it is a rough guide.
struct LangLevelGrownUpRow: View {
    var code: String
    var languageName: String
    @ObservedObject var store: LangProgressStore
    /// Opens the card again (for example by leaving the grown-up area and calling the gate).
    var playAgain: (() -> Void)?

    static func lines(code: String, languageName: String, level: LangLevel?, said: LangLevel?, result: LangLevelResult?) -> [String] {
        guard let level = level else {
            return ["Not chosen yet. The question is asked the first time this language is opened."]
        }
        var lines = ["Your child chose: “\(LangLevelWords.choice(said ?? level, code: code))”."]
        guard let result = result else {
            lines.append("The level game has not been finished yet, so the level is what was chosen.")
            return lines
        }
        lines.append("The level game found: “\(LangLevelWords.choice(result.level, code: code))”.")
        lines.append(result.knownNames.isEmpty ? "No word group stood out as known yet."
                                               : "Word groups that seem known: \(result.knownNames.joined(separator: ", ")).")
        lines.append(result.readsWell ? "Reading the words went well." : "Reading the words is still new.")
        if !result.listening {
            lines.append("Listening could not be checked: this device has no \(languageName) voice.")
        }
        lines.append("This is a rough guide from a few questions, not a test result.")
        return lines
    }

    var body: some View {
        let level = store.learnerLevel(code)
        let again: String = level == nil ? "Choose a level" : "Play the level game again"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let level = level { LangPlant(level: level.plantLevel, size: 32) }
                Text("Level for \(languageName)")
                    .font(.headline)
            }
            ForEach(LangLevelGrownUpRow.lines(code: code, languageName: languageName, level: level,
                                              said: store.saidLevel(code), result: store.levelCheckResult(code)), id: \.self) { line in
                Text(line)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let playAgain = playAgain {
                Button(again, action: playAgain)
                    .font(.headline)
                    .frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
